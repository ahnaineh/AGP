part of 'runtime.dart';

const _archiveComponentInstructions = """
After memory_search, return {"components":[{"question":"exact request fragment",
"anchors":["exact subject or site from the request"],"status":"stated",
"evidence":["statement ID"]}]}. For conversation without an archive read use
{"text":"reply","evidence":[]}.
Select originals for each part of the request. Preserve the subject, field,
effective context and any limitations in the original wording. Use "limited"
for a partial account, "gap" with no IDs for an unsupported part, and "note"
with one user note ID for an attributed note. Use "stated" for original excerpts.
For an open-ended list add "instance" copied from the original. Do not assert
conflict or replacement from different quotes, different dates, or a shared
subject. Include material accounts when the relationship is uncertain.
Use at most six offered IDs across twelve components. Return no draft prose.
""";

const _componentAssessment =
    'Use the required reply format. Include each independent requested part.';

const _fieldCheckInstructions = """
In your final JSON include field_checks alongside evidence and open_questions.
Use one entry per independently requested field of originalQuestion. Copy the
exact question fragment to "question" and exact request or antecedent subject
words to "anchors". For a list of instances, copy the full subject from the
original to "instance". Give "evidence" as exact complete sentences from the
passages you hand off, including any speaker prefix on the same line. Include
qualifications. Return an empty evidence list for a missing field. For relevant
but inconclusive evidence set "limited":true. Check the requested relationship
independently for each field. A shared subject or passage is insufficient.
Distinguish the field from its value, the subject from the speaker, and the
effective event or period from the date the record was made. Keep competing
accounts attributed. Preserve direct replacement wording where it explains a
change, and keep material earlier accounts when that link is unclear. A plan
and an occurrence are different. Do not convert indirect evidence into a
confirmed answer. Use up to twelve fields and six distinct sentences.
""";

const _maxArchiveComponents = 12;
const _maxQuestionFragment = 320;

String _componentText(Object? value) {
  final text = _string(value);
  if (text.length > _maxQuestionFragment ||
      text.trim() != text ||
      _referentControlCharacters.hasMatch(text) ||
      _scopeTokens(text).isEmpty) {
    throw const FormatException('Invalid archive component wording');
  }
  return text;
}

// These checks compare literal tokens. They do not interpret the request,
// equate aliases, or infer that a statement entails a requested relationship.
bool _componentAnchor(String text, String anchor) {
  final tokens = _scopeTokens(text).join(' ');
  final label = _scopeTokens(anchor).join(' ');
  // A larger proper name cannot serve as the exact named anchor.
  final extended = _scopeNames(text)
      .map((name) => _scopeTokens(name).join(' '))
      .where((name) => name != label && _mentionsRecord(name, label));
  var remaining = ' $tokens ';
  for (final name in extended) {
    remaining = remaining.replaceAll(' $name ', '  ');
  }
  return remaining.contains(' $label ');
}

typedef _ComponentOriginal = ({
  String id,
  EvidenceExcerpt excerpt,
  SourceRef ref,
  String quote,
  bool qualified,
});

// The investigator emits these before any writer prediction. The writer's
// excerpt labels cannot certify a field or override its independently read evidence.
typedef _FieldCheck = ({
  String question,
  List<String> anchors,
  String? instance,
  List<String> evidence,
  bool limited,
});

List<_FieldCheck> _fieldChecks(Object? raw) {
  if (raw is! List || raw.length > _maxArchiveComponents) return const [];
  final result = <_FieldCheck>[];
  final selections = <String>{};
  for (final item in raw) {
    try {
      final row = _archiveObject(item);
      _keys(row, ['question', 'anchors', 'instance', 'evidence', 'limited']);
      final evidence = _stringList(
        row['evidence'],
        limit: _maxSelectedStatements,
      );
      if (evidence.any((quote) => quote.isEmpty || quote.length > 2000)) {
        continue;
      }
      final field = (
        question: _archiveFragment(row['question']),
        anchors: _stringList(
          row['anchors'],
          limit: 6,
        ).map(_componentText).toList(),
        instance: row['instance'] == null
            ? null
            : _componentText(row['instance']),
        evidence: evidence,
        limited: switch (row['limited']) {
          null || false => false,
          true => true,
          _ => throw const FormatException('Invalid field qualification'),
        },
      );
      if ({...selections, ...evidence}.length > _maxSelectedStatements) {
        continue;
      }
      selections.addAll(evidence);
      result.add(field);
    } on FormatException {
      // The independent mapping is optional. Broken entries confer no authority.
    }
  }
  return result;
}

Map<String, dynamic> _readArchiveWriter(String json) {
  try {
    return _archiveObject(jsonDecode(json));
  } on FormatException {
    // The independent read handoff can still support an extractive release.
    return {};
  }
}

Map<String, dynamic> _archiveObject(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Expected archive reply object');
  }
  return value;
}

String _archiveFragment(Object? value) =>
    _componentText(value).replaceFirst(_endsQuestion, '');

List<String> _stringList(Object? raw, {required int limit}) {
  if (raw is! List ||
      raw.length > limit ||
      raw.any((item) => item is! String)) {
    throw const FormatException('Invalid archive field list');
  }
  final values = raw.cast<String>();
  if (values.toSet().length != values.length) {
    throw const FormatException('Duplicate archive field value');
  }
  return values;
}

Map<String, Object?> _fieldCheckWire(_FieldCheck field) => {
  'question': field.question,
  'anchors': field.anchors,
  'instance': ?field.instance,
  'evidence': field.evidence,
  'limited': field.limited,
};

// Detect independently phrased questions even if both model replies omit one.
final _independentQuestionBoundary = RegExp(
  r'[!?]\s+|(?:[;.]\s+|,\s+(?:and\s+)?|\s+and\s+)'
  r'(?=(?:(?:then|also)\s+)?'
  r'(?:who|whose|what|where|when|which|how|why)\b)',
  caseSensitive: false,
);
final _archiveScopePrefix = RegExp(
  r'^(?:for|at|in|on|with|as of) [^,?!;]+,\s+',
  caseSensitive: false,
);
final _endsQuestion = RegExp(r'[?!.]+$');
final _instanceQuestion = RegExp(
  r'\b(?:each|every|all)\b',
  caseSensitive: false,
);

typedef _FieldKey = (String, String?);

_ArchiveClaimRelease _releaseArchiveComponents(
  Map<String, dynamic> reply,
  List<_FieldCheck> fieldChecks,
  Map<String, _TemporalStatement> offers,
  Map<String, EvidenceExcerpt> originals,
  Map<String, MeetingNoteEvidence> notes,
  _QuestionClaimScope scope, {
  required void Function(SourceRef, String) onNarrowCitation,
  required _OnPresentationEvidence onPresentationEvidence,
}) {
  final lines = <String>[];
  final refs = <String, SourceRef>{};
  final noteRefs = <NoteCitation>[];
  final cutoff = scope.record.explicitAsOf ? scope.record.asOf : null;

  final nextDay = cutoff?.add(const Duration(days: 1));

  bool admitted(EvidenceExcerpt excerpt) =>
      (scope.meetingId == null || scope.meetingId == excerpt._meetingId) &&
      (!scope.record.explicitAsOf ||
          (nextDay != null && excerpt._recordedAt?.isBefore(nextDay) == true));

  _ComponentOriginal? original(String id, List<String> anchors) {
    final offered = offers[id];
    if (offered == null) throw const AgentFailure('unread_evidence');
    final excerpt = originals[_refKey(offered.source)];
    if (excerpt == null) throw const AgentFailure('unread_evidence');
    if (!admitted(excerpt)) return null;
    final line = _presentStatement(offered, originals);
    if (line == null) return null;
    final qualifier = _followingClaimQualification(offered, excerpt);
    final quote = qualifier ?? line.quote;
    final start = quote == offered.quote
        ? offered.start
        : excerpt.text.indexOf(quote);
    if (start == null ||
        start < 0 ||
        !excerpt.text.startsWith(quote, start) ||
        (quote != offered.quote && excerpt.text.lastIndexOf(quote) != start)) {
      return null;
    }
    if (!anchors.every((anchor) => _componentAnchor(quote, anchor))) {
      return null;
    }
    final base = excerpt.source.startUtf16;
    if (base == null) return null;
    return (
      id: id,
      excerpt: excerpt,
      ref: SourceRef(
        sourceId: excerpt.source.sourceId,
        revision: excerpt.source.revision,
        historical: excerpt.source.historical,
        startUtf16: base + start,
        endUtf16: base + start + quote.length,
      ),
      quote: quote,
      qualified: qualifier != null || line.quote != offered.quote,
    );
  }

  final prefixEnd = _archiveScopePrefix.firstMatch(scope.request)?.end ?? 0;
  final parts = scope.request
      .substring(prefixEnd)
      .split(_independentQuestionBoundary);
  final clauses = [
    for (final (index, part) in parts.indexed)
      if (part.trim().isNotEmpty)
        '${index == 0 ? scope.request.substring(0, prefixEnd) : ''}$part'
            .trim()
            .replaceFirst(_endsQuestion, ''),
  ];
  String? clauseFor(String fragment) => clauses
      .where((part) => fragment.isNotEmpty && part.contains(fragment))
      .singleOrNull;

  List<String>? fieldAnchors(
    String fragment,
    List<String> anchors,
    String? instance,
  ) {
    final clause = clauseFor(fragment);
    if (clause == null ||
        anchors.any(
          (anchor) =>
              !_componentAnchor(scope.request, anchor) &&
              !_componentAnchor(scope.question, anchor),
        ) ||
        (instance != null &&
            (!_instanceQuestion.hasMatch(clause) ||
                !anchors.any(
                  (anchor) => _mentionsRecord(instance, _recordLabel(anchor)),
                )))) {
      return null;
    }
    final names = _requestedScopeNames(clause);
    final required = <String>{
      if (names.length == 1)
        names.single
      else
        ..._requestedScopeNames(fragment),
      ...anchors,
      ?instance,
      // Shared scope for dependent clauses. With multiple subjects the
      // investigator must identify which one the pronoun refers to.
      if (names.isEmpty && scope.names.length == 1 && scope.meetingId == null)
        scope.names.single,
    };
    if (scope.meetingId == null &&
        scope.names.isNotEmpty &&
        !scope.names.any(
          (name) => required.any((anchor) => _componentAnchor(anchor, name)),
        )) {
      return null;
    }
    return required
        .where(
          (anchor) =>
              instance == null ||
              anchor == instance ||
              !_mentionsRecord(instance, _recordLabel(anchor)),
        )
        .toList();
  }

  void cite(_ComponentOriginal row) {
    final key = _refKey(row.ref);
    if (refs.containsKey(key)) return;
    refs[key] = row.ref;
    onNarrowCitation(row.ref, row.quote);
  }

  void render(_ComponentOriginal row, String label) {
    lines.add('$label — “${row.quote}”');
    cite(row);
  }

  final coveredClauses = <String>{};
  final fields = <_FieldKey, (String, Map<String, _ComponentOriginal>, bool)>{};
  for (final check in fieldChecks) {
    final anchors = fieldAnchors(check.question, check.anchors, check.instance);
    if (anchors == null) continue;
    coveredClauses.add(clauseFor(check.question)!);
    final key = (_scopeTokens(check.question).join(' '), check.instance);
    final rows = <String, _ComponentOriginal>{...?fields[key]?.$2};
    var limited = check.limited || (fields[key]?.$3 ?? false);
    for (final id in check.evidence) {
      if (!offers.containsKey(id)) continue;
      final row = original(id, anchors);
      if (row == null) continue;
      rows[_refKey(row.ref)] = row;
      limited |= row.qualified;
    }
    fields[key] = (check.question, rows, limited);
  }
  final confirmedClauses = <String>{};
  for (final entry in fields.entries) {
    final (question, rows, limited) = entry.value;
    final instance = entry.key.$2;
    final label = instance == null ? '“$question”' : '“$question” ($instance)';
    if (rows.isEmpty) {
      // A repeated mapping may use a longer label for the same literal
      // fragment. An empty duplicate cannot contradict a supported row.
      final supportedDuplicate = fields.entries.any(
        (other) =>
            other.key.$2 == instance &&
            other.value.$2.isNotEmpty &&
            (other.key.$1.contains(entry.key.$1) ||
                entry.key.$1.contains(other.key.$1)),
      );
      if (!supportedDuplicate) {
        lines.add('I couldn’t verify $label from the available originals.');
      }
      continue;
    }
    if (!limited) confirmedClauses.add(clauseFor(question)!);
    for (final row in rows.values) {
      if (refs.length >= _maxSelectedStatements &&
          !refs.containsKey(_refKey(row.ref))) {
        lines.add('I couldn’t include all cited originals for $label.');
        break;
      }
      // Multiple accounts keep their own wording and qualifications. They
      // are not host declarations of disagreement or replacement.
      render(
        row,
        '${limited ? 'Partial original' : 'Original excerpt'} for $label',
      );
      if (!limited && rows.length == 1) {
        onPresentationEvidence(row.id, (
          source: row.ref,
          quote: row.quote,
          meetingId: row.excerpt._meetingId,
          qualified: false,
        ));
      }
    }
  }
  for (final clause in clauses.where(
    (clause) => !coveredClauses.contains(clause),
  )) {
    lines.add(
      'I couldn’t verify a field-specific answer to “$clause” from the available originals.',
    );
  }

  final selected = <String, List<String>>{};
  final writerRows = reply['components'];
  final recover =
      writerRows is! List ||
      writerRows.isEmpty ||
      writerRows.length > _maxArchiveComponents;
  if (!recover) {
    for (final item in writerRows) {
      try {
        final row = _archiveObject(item);
        _keys(row, ['question', 'anchors', 'instance', 'status', 'evidence']);
        final fragment = _archiveFragment(row['question']);
        final anchors = fieldAnchors(
          fragment,
          _stringList(row['anchors'], limit: 6).map(_componentText).toList(),
          row['instance'] == null ? null : _componentText(row['instance']),
        );
        if (anchors == null) continue;
        final ids = _stringList(row['evidence'], limit: _maxSelectedStatements);
        if (row['status'] == 'note') {
          final entry = notes[ids.singleOrNull];
          if (entry == null || entry.author != 'user') {
            throw const AgentFailure('unread_evidence');
          }
          final excerpt = originals[_refKey(entry.openedSource)];
          if (excerpt != null &&
              admitted(excerpt) &&
              scope.supportsNote(entry, originals) &&
              anchors.every((anchor) => _componentAnchor(entry.text, anchor))) {
            final ref = NoteCitation._(
              entry.meetingId,
              entry.noteId,
              entry.revision,
              entry.author,
            );
            if (!noteRefs.any(
              (other) =>
                  other.noteId == ref.noteId &&
                  other.meetingId == ref.meetingId &&
                  other.revision == ref.revision,
            )) {
              lines.add(_renderNoteReport(entry));
              noteRefs.add(ref);
            }
          }
          continue;
        }
        for (final id in ids) {
          if (!offers.containsKey(id)) {
            throw const AgentFailure('unread_evidence');
          }
          if (!confirmedClauses.contains(clauseFor(fragment)) &&
              selected.length < _maxSelectedStatements) {
            selected.putIfAbsent(id, () => anchors);
          }
        }
      } on FormatException {
        // A malformed component cannot confer either evidence or field coverage.
      }
    }
  } else if (fields.isEmpty && scope.names.length == 1) {
    // Recovery for an older or malformed envelope. Only host-scoped offers
    // may be shown, as unassigned excerpts. Ignore all draft prose and IDs.
    for (final id in offers.keys) {
      selected[id] = scope.names;
    }
  }
  for (final entry in selected.entries) {
    if (refs.length >= _maxSelectedStatements) break;
    final row = original(entry.key, entry.value);
    if (row == null || refs.containsKey(_refKey(row.ref))) continue;
    render(row, 'Related original excerpt');
  }
  return (
    text: lines.join('\n\n'),
    refs: refs.values.toList(),
    notes: noteRefs,
  );
}
