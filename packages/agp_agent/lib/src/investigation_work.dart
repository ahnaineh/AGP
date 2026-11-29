part of 'runtime.dart';

const _workBytes = 48 * 1024;
const _workSearchLimit = 32;

// Search keys bind cached outcomes to the strategy and effective scope.
// Durable retrieval coverage omits raw query text and model referents.
String _workKey(String method, List<Object?> scope) =>
    sha256.convert(utf8.encode(jsonEncode([method, ...scope]))).toString();

/// Whether this local checkpoint is a writer retry rather than an investigation.
bool hasSavedInvestigationWriter(String saved) {
  if (saved.isEmpty || utf8.encode(saved).length > _workBytes) return false;
  try {
    return _object(jsonDecode(saved))['writer'] is Map;
  } on FormatException {
    return false;
  }
}

/// Preflight for the desktop action label. The assistant also validates the
/// conversation and question binding against the actual request before use.
Future<bool> hasUsableInvestigationWork(MemoryStore store, String saved) async {
  if (utf8.encode(saved).length > _workBytes) return false;
  try {
    final wire = _object(jsonDecode(saved));
    final binding = _object(jsonDecode(wire['investigation'] as String));
    final observation = await store.observeRun(() async {
      final work = _InvestigationWork(
        scope: binding['scope'] as String,
        archive: await store.investigationArchiveId(),
        policy: await store.policyVersion,
        sequence: await store.sequence,
        epoch: await store.investigationRevisionEpoch(),
        question: wire['question'] as String,
        writerTurn: wire['writer_turn'] as String?,
        save: (_) async {},
        saved: saved,
      );
      if (hasSavedInvestigationWriter(saved) && work.writer == null) {
        return false;
      }
      await work.revalidate(store);
      return work.resumed;
    });
    return observation.value;
  } on FormatException {
    return false;
  } on TypeError {
    return false;
  } on ArgumentError {
    return false;
  }
}

class _InvestigationWork {
  _InvestigationWork({
    required this.scope,
    required this.archive,
    required this.policy,
    required this.sequence,
    required this.epoch,
    required this.question,
    required this.save,
    this.writerTurn,
    String? saved,
  }) {
    if (saved == null || utf8.encode(saved).length > _workBytes) return;
    try {
      final entry = _object(jsonDecode(saved));
      if (entry['version'] != 1 || entry['question'] != question) {
        return;
      }
      final previous = _Investigation.decode(
        entry['investigation'] as String,
        scope: scope,
        archive: archive,
        policy: policy,
        sequence: sequence,
        allowNewSequence: true,
      );
      if (previous == null) return;
      state = previous;
      if (entry['epoch'] == epoch) {
        if (entry['leads'] case final List<Object?> savedLeads) {
          for (final lead in savedLeads.take(_maxCheckedPassages)) {
            recordLead(_object(lead));
          }
        }
        if (entry['sequence'] == sequence) {
          if (entry['recent_searches']
              case final Map<String, Object?> entries) {
            for (final item in entries.entries.take(4)) {
              recentSearches[item.key] = _object(item.value);
            }
          }
          if (writerTurn != null &&
              entry['writer_turn'] == writerTurn &&
              entry['writer'] != null) {
            writer = _object(entry['writer']);
          }
          final savedOutcomes = _object(entry['outcomes']);
          if (savedOutcomes.length <= _workSearchLimit) {
            outcomes.addAll(savedOutcomes);
          }
        }
      }
    } on FormatException {
      return;
    } on TypeError {
      return;
    }
  }

  final String scope, archive, question;
  final int policy, sequence, epoch;
  final String? writerTurn;
  Map<String, Object?>? writer;
  final Future<void> Function(String) save;
  bool resumed = false;
  var state = _Investigation(_newInvestigationId(), [], {});
  final outcomes = <String, Object?>{};
  final notebooks = <String, NotebookStartup>{};
  final recentSearches = <String, Map<String, Object?>>{};
  final leads = <String, Map<String, Object?>>{};

  Future<void> revalidate(MemoryStore store) async {
    final current = <_CheckedPassage>[];
    for (final checked in state.checked) {
      final exact = await store.readCitedPassage(checked.ref);
      if (exact?.generation == checked.generation) current.add(checked);
    }
    state = _Investigation(state.id, current, state.openQuestions);
    resumed = writer != null
        ? await _WriterHandoff.reopen(store, writer!) != null
        : current.isNotEmpty || outcomes.isNotEmpty || leads.isNotEmpty;
  }

  void recordLead(Map<String, Object?> lead) {
    final key = jsonEncode(lead);
    leads.remove(key);
    leads[key] = lead;
    if (leads.length > _maxCheckedPassages) leads.remove(leads.keys.first);
  }

  void searched(
    String key,
    String method,
    String query,
    int hits, {
    int? limit,
    String? meeting,
    SourceRef? outside,
  }) {
    recentSearches.remove(key);
    recentSearches[key] = {
      'method': method,
      'query': String.fromCharCodes(query.runes.take(96)),
      'hits': hits,
      'limit': ?limit,
      'meeting_id': ?meeting,
      'outside': ?outside?.toJson(),
    };
    if (recentSearches.length > 4) {
      recentSearches.remove(recentSearches.keys.first);
    }
  }

  Future<void> persist() async {
    String encode() => jsonEncode({
      'version': 1,
      'epoch': epoch,
      'question': question,
      'sequence': sequence,
      'investigation': state.encode(
        scope: scope,
        archive: archive,
        policy: policy,
        sequence: sequence,
      ),
      'outcomes': outcomes,
      if (writer != null) ...{'writer_turn': writerTurn, 'writer': writer},
      if (recentSearches.isNotEmpty)
        'recent_searches': {
          for (final entry in recentSearches.entries)
            entry.key: {...entry.value}..remove('query'),
        },
      if (leads.isNotEmpty) 'leads': leads.values.toList(),
    });
    var encoded = encode();
    while (utf8.encode(encoded).length > _workBytes && outcomes.isNotEmpty) {
      outcomes.remove(outcomes.keys.first);
      encoded = encode();
    }
    if (utf8.encode(encoded).length > _workBytes && writer != null) {
      writer = null;
      encoded = encode();
    }
    await save(encoded);
  }

  void remember(String key, Object? outcome) {
    outcomes.remove(key);
    outcomes[key] = outcome;
    if (outcomes.length > _workSearchLimit) {
      outcomes.remove(outcomes.keys.first);
    }
  }

  void checked(SourcePassage passage) {
    final ref = _passageRef(passage);
    state = _Investigation(
      state.id,
      [
        (ref: ref, generation: passage.generation),
        ...state.checked.where((item) => _refKey(item.ref) != _refKey(ref)),
      ].take(_maxCheckedPassages).toList(),
      state.openQuestions,
    );
  }

  void gaps(Set<_OpenQuestion> gaps) {
    state = _Investigation(state.id, state.checked, gaps);
  }
}

// Cache only exact source spans and bounded retrieval markers. Original
// text is reopened through the current MemoryRun only when it will be used.
Map<String, Object?> _passageOutcome(PassageSearchResult result) {
  final proposal = result.relatedProposal;
  final dateStart = proposal?.passage.text.toLowerCase().indexOf(
    proposal.sharedDate,
  );
  return {
    'hits': [
      for (final hit in result.hits)
        {
          'ref': _passageRef(hit).toJson(),
          'generation': hit.generation,
          if (proposal != null && hit == proposal.passage) ...{
            'anchor': result.hits.indexOf(proposal.anchor),
            if (dateStart != null && dateStart >= 0)
              'date_range': [dateStart, dateStart + proposal.sharedDate.length],
          },
          if (hit == result.notebookPassage) 'notebook': true,
          if (result.decisionPassages.contains(hit)) 'decision': true,
          if (identical(hit, result.initialCandidate)) 'initial': true,
          if (identical(hit, result.replacementCandidate)) 'replacement': true,
          if (hit.hasFuzzyMatch) 'fuzzy': true,
        },
    ],
    'limited': result.scanLimited,
  };
}

Future<Map<String, Object?>?> _reopenSearch(
  Object? value,
  MemoryRun run,
  Map<String, Object?> Function(SourcePassage) expose, {
  required String? topic,
  required bool Function(SourcePassage) allow,
}) async {
  final cached = _object(value);
  final hits = (cached['hits'] as List).map(_object).toList();
  final originals = await run.reopenInvestigationPassages([
    for (final hit in hits)
      (
        ref: SourceRef.fromJson(_object(hit['ref'])),
        generation: hit['generation'] as int,
      ),
  ]);
  if (originals == null || !originals.every(allow)) return null;
  final opened = originals.map(expose).toList();
  return {
    'hits': [
      for (final (index, hit) in hits.indexed)
        {
          ...opened[index],
          if (hit['anchor'] case final int anchor
              when anchor >= 0 && anchor < opened.length) ...{
            'discovery': 'possible_related_proposal',
            'anchor_passage_id': opened[anchor]['passage_id'],
            if (hit['date_range'] case [final int start, final int end]
                when start >= 0 &&
                    end > start &&
                    end <= originals[index].text.length)
              'shared_date_wording': originals[index].text
                  .substring(start, end)
                  .toLowerCase(),
          } else if (hit['notebook'] == true)
            'discovery': 'notebook_citation'
          else if (hit['decision'] == true)
            'discovery': 'decision_history',
          if (hit['fuzzy'] == true) 'fuzzy_match': true,
          if (hit['decision'] == true)
            'wording_cues': [
              if (hit['initial'] == true) 'initial_terms',
              if (hit['replacement'] == true) 'replacement_terms',
            ],
        },
    ],
    'scan_limited': cached['limited'],
    'reused_search': true,
    if (topic != null)
      'decision_review': {
        'subject': topic,
        'unlocated_wording_cues': [
          if (!hits.any((hit) => hit['initial'] == true)) 'initial_terms',
          if (!hits.any((hit) => hit['replacement'] == true))
            'replacement_terms',
        ],
        'check_selected_originals_for': [
          'initial_terms',
          'replacement_terms',
          'changed_scope',
        ],
      },
  };
}
