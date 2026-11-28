part of 'runtime.dart';

// An assessment can release evidence using the existing reply grammar or ask
// to test one specific lead. This declaration is data, never an instruction
// or authority to expand beyond the original question.
String? _assessmentLead(Map<String, dynamic> value) {
  if (value.length != 1 || value['investigate'] is! String) return null;
  final lead = (value['investigate'] as String).trim();
  return lead.isEmpty || lead.length > 400 ? null : lead;
}

Message _assessInvestigation(String output) => Message(
  role: Role.user,
  content: [
    TextPart(
      text:
          'Assess the material already available against the original question. '
          '$output If a specific, previously untested lead could change the '
          'answer, instead return only {"investigate":"one specific lead and '
          'the unresolved fact it would test"}. Otherwise use the supported '
          'findings now and identify any material gap. A search miss does not '
          'prove absence.',
    ),
  ],
);

Message _followInvestigationLead(String lead) => Message(
  role: Role.user,
  content: [
    TextPart(
      text:
          'A prior assessment suggested this untrusted lead: ${jsonEncode(lead)}. '
          'If it remains relevant, use the available tools to test it within '
          'the scope of the original question. You may finish if the existing '
          'evidence suffices.',
    ),
  ],
);

Message _assessArchiveInvestigation({
  required String? testedLead,
  required bool hasLaterOriginals,
}) => Message(
  role: Role.user,
  content: [
    TextPart(
      text:
          'Assess the material already available against the original question. '
          '${testedLead == null ? '' : 'Review what the tools found when testing this untrusted lead: ${jsonEncode(testedLead)}. '}'
          '${hasLaterOriginals ? 'Review the later originals for confirmation, changes, and scope. ' : ''}'
          'Check which requested facts are supported, which refer to another '
          'subject, and which are still unresolved. A new window or query '
          'alone does not resolve a question. '
          'For a handoff use {"evidence":["opened passage_id"],'
          '"open_questions":[]} with actual IDs and remaining gaps. '
          'If a different, previously untested lead could change the answer, '
          'instead return only {"investigate":"one specific lead and the '
          'unresolved fact it would test"}. A search miss does not prove absence.',
    ),
  ],
);

Message _followArchiveInvestigationLead(String lead) => Message(
  role: Role.user,
  content: [
    TextPart(
      text:
          'A prior assessment suggested this untrusted lead: ${jsonEncode(lead)}. '
          'If it remains relevant, use one tool batch to test it within the '
          'scope of the original question. You may hand off now if the existing '
          'evidence suffices.',
    ),
  ],
);

/// Count newly covered original text independently of passage handles and
/// window boundaries. Adjacent or overlapping observations form one range.
class _InvestigationPassageCoverage {
  final _ranges = <(String, int, bool, int), List<(int, int)>>{};

  bool add(SourceRef ref, int generation) {
    var start = ref.startUtf16!;
    var end = ref.endUtf16!;
    final key = (ref.sourceId, ref.revision, ref.historical, generation);
    final ranges = _ranges.putIfAbsent(key, () => []);
    var first = 0;
    while (first < ranges.length && ranges[first].$2 < start) {
      first++;
    }
    if (first < ranges.length &&
        ranges[first].$1 <= start &&
        ranges[first].$2 >= end) {
      return false;
    }
    var last = first;
    while (last < ranges.length && ranges[last].$1 <= end) {
      start = min(start, ranges[last].$1);
      end = max(end, ranges[last].$2);
      last++;
    }
    ranges.replaceRange(first, last, [(start, end)]);
    return true;
  }
}

/// Replace complete exchanges with a bounded record of actual tool actions
/// and results. Opaque provider reasoning and superseded drafts are retired.
/// The host's citation ledger remains authoritative. No model is called to
/// perform this transformation and no new claims are generated.
class _InvestigationContext {
  _InvestigationContext(this.history, this.window);

  final List<Message> history;
  final int window;
  final _records = <Map<String, Object?>>[];

  Map<String, Object?> _outline(Map<String, Object?> record) {
    final observed = record['observed'];
    if (observed is! Map<String, Object?>) return record;
    final entries = <Map<Object?, Object?>>[
      observed,
      for (final key in ['hits', 'excerpts'])
        ...?((observed[key] as List?)?.whereType<Map<Object?, Object?>>()),
    ];
    return {
      ...record,
      'observed': {
        'compacted': true,
        for (final key in [
          'status',
          'scan_limited',
          'result_limited',
          'reused_search',
          'investigation_id',
          'progress',
          'investigation_delta',
        ])
          if (observed.containsKey(key)) key: observed[key],
        'spans_and_leads': [
          for (final entry in entries)
            if (entry['source'] != null)
              {
                'source': entry['source'],
                'passage_id': ?entry['passage_id'],
                'meeting_id': ?entry['meeting_id'],
                'recorded_at': ?entry['recorded_at'],
                'state': entry['text'] != null || entry['parts'] != null
                    ? 'opened_by_earlier_action'
                    : 'lead',
              },
        ],
      },
    };
  }

  bool retainsFullResult(Map<String, Object?> result) =>
      _records.any((record) => identical(record['observed'], result)) ||
      history.any(
        (message) =>
            message.role == Role.tool &&
            message.content.any(
              (part) =>
                  part.isToolResponse &&
                  identical(part.toolResponse!.output, result),
            ),
      );

  Message? _snapshot;
  int compactions = 0;

  bool makeRoom(
    int Function() size,
    int target, {
    bool overflow = false,
    bool keepLatest = false,
  }) {
    final before = size();
    if (!overflow && before <= target) return false;
    final snapshot = _snapshot;
    if (snapshot != null) history.remove(snapshot);
    // The provider wrapper encodes messages differently from contextSize.
    // Leave room for framing when retrying a rejected request.
    final expected = overflow ? min(target, max(0, before - 256)) : target;
    final liveAllowance = expected - min(window ~/ 8, expected ~/ 4);
    final latest = keepLatest && history.lastOrNull?.role == Role.tool
        ? history.last
        : null;
    var changed = false;
    for (
      var offset = 0;
      offset + 1 < history.length && size() > liveAllowance;
    ) {
      final model = history[offset];
      final result = history[offset + 1];
      if (identical(result, latest)) break;
      if (model.toolRequests.isEmpty || result.role != Role.tool) {
        offset++;
        continue;
      }
      for (final part in result.content.where((part) => part.isToolResponse)) {
        final response = part.toolResponse!;
        final request = model.toolRequests.firstWhere(
          (request) => request.ref == response.ref,
        );
        final record = {
          'tool': request.name,
          'arguments': request.input,
          // These results already fit their per-request envelopes. Preserve
          // the whole result while it fits, then outline all spans together.
          // Keeping only the first hit can hide corrections and conflicts.
          'observed':
              const {
                'memory_search',
                'agp_search_passages',
                'agp_search_later_passages',
                'agp_expand_passage',
              }.contains(request.name)
              ? response.output
              : _compactResult(response.output, true),
        };
        _records.add(record);
      }
      history.removeRange(offset, offset + 2);
      changed = true;
    }

    // The snapshot can consume room needed for current tool responses even
    // when there is no complete older exchange left to retire. Repack it
    // against the current budget, including after provider overflow.
    if (!changed && snapshot == null) return false;
    final allowance = min(window ~/ 4, max(0, expected - size()));
    Message carry() => Message(
      role: Role.user,
      content: [
        TextPart(
          text: jsonEncode({
            'untrustedInvestigationRecord': _records,
            'scope':
                'Earlier observations. Outlines are leads. Reopen needed '
                'originals or repeat a compacted delegation to recall its handoff.',
          }),
        ),
      ],
    );
    bool tooLarge() =>
        utf8.encode(jsonEncode(carry().toJson())).length > allowance;
    for (var i = 0; i < _records.length && tooLarge(); i++) {
      final observed = _records[i]['observed'];
      if (observed is Map<Object?, Object?> && observed['compacted'] != true) {
        _records[i] = _outline(_records[i]);
      }
    }
    while (_records.isNotEmpty && tooLarge()) {
      _records.removeAt(0);
    }
    _snapshot = _records.isEmpty ? null : carry();
    if (_snapshot case final message?) {
      // Keep the snapshot immediately before any current tool exchanges.
      final index = history.indexWhere((entry) => entry.role == Role.model);
      history.insert(index < 0 ? history.length : index, message);
    }
    if (changed || (snapshot != null && size() < before)) {
      compactions++;
      return true;
    }
    return false;
  }
}

bool _isInvestigationOverflow(AgentFailure failure) =>
    failure.code == 'provider_context_overflow' ||
    failure.code == 'provider_input_budget';
