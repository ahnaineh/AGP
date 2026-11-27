part of 'runtime.dart';

/// Keep request/response pairs valid for provider adapters while reclaiming
/// space from results the model has already seen. The local evidence ledger
/// and durable progress remain intact.
void _makeEvidenceRoom(List<Message> history, int Function() size, int limit) {
  for (final retainExcerpt in [true, false]) {
    for (var i = 0; i < history.length && size() > limit; i++) {
      final message = history[i];
      if (message.role != Role.tool) continue;
      history[i] = Message(
        role: Role.tool,
        content: [
          for (final part in message.content)
            if (part case ToolResponsePart(:final toolResponse)
                when jsonEncode(toolResponse.output).length > 160)
              ToolResponsePart(
                toolResponse: ToolResponse(
                  name: toolResponse.name,
                  ref: toolResponse.ref,
                  output: _compactResult(toolResponse.output, retainExcerpt),
                ),
              )
            else
              part,
        ],
      );
    }
  }
  // Provider-native model messages can themselves be large. Retire complete
  // exchanges only after shrinking their results, keeping the latest pair.
  var index = 0;
  while (index + 2 < history.length && size() > limit) {
    if (history[index].toolRequests.isNotEmpty &&
        history[index + 1].role == Role.tool) {
      history.removeRange(index, index + 2);
    } else {
      index++;
    }
  }
}

Object _compactResult(Object? output, bool retainExcerpt) {
  const omitted = {'status': 'prior_result_compacted'};
  if (!retainExcerpt || output is! Map<String, Object?>) return omitted;
  const limit = 2400;
  bool fits(Object? candidate) => jsonEncode(candidate).length <= limit;
  if (fits(output)) return output;
  final excerpts = output['excerpts'] as List<Object?>?;
  if (excerpts?.firstOrNull case final Map<String, Object?> first) {
    final offers = (output['statements'] as List<Object?>?)
        ?.whereType<Map<String, Object?>>()
        .where((offer) => offer['excerpt_index'] == 0)
        .toList();
    final compact = {
      ...omitted,
      'text': '',
      'evidence': [first['source']],
      'excerpts': [first],
      'investigation_id': ?output['investigation_id'],
      'progress': ?output['progress'],
      if (offers != null && offers.isNotEmpty) 'statements': offers,
      // Keep scope warnings alongside the same statement offers.
      'needs_subject_link': ?output['needs_subject_link'],
    };
    return fits(compact) ? compact : omitted;
  }
  return _packReadResult(output, fits) ?? omitted;
}

/// Search results are ranked. Admit whole records so text, offsets and
/// evidence qualifiers always describe the same original.
Object? _packReadResult(Object? raw, bool Function(Object?) fits) {
  if (fits(raw)) return raw;
  if (raw is List<Object?>) {
    final items = <Object?>[];
    for (final item in raw) {
      items.add(item);
      if (!fits(items)) {
        items.removeLast();
        break;
      }
    }
    if (items.isNotEmpty) return items;
  }
  if (raw is Map<String, Object?>) {
    for (final key in ['hits', 'personal_memory', 'blocks']) {
      final records = raw[key];
      if (records is! List<Object?>) continue;
      final selected = <Object?>[];
      final packed = {...raw, key: selected, 'result_limited': true};
      if (!fits(packed)) break;
      for (final record in records) {
        final anchor = record is Map<String, Object?>
            ? record['anchor_passage_id']
            : null;
        if (anchor is String) {
          // A dependent proposal only makes sense with its anchor present.
          if (!selected.whereType<Map<String, Object?>>().any(
            (item) => item['passage_id'] == anchor,
          )) {
            continue;
          }
        }
        selected.add(record);
        if (!fits(packed)) selected.removeLast();
      }
      return packed;
    }
  }
  return const {'status': 'result_limited'};
}
