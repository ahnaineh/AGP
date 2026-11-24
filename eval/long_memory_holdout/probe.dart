// Deterministic offline transport policy. All inputs come from the wire.
// This file has no fixture IDs, expected facts, or synonyms.
import 'dart:convert';

typedef Json = Map<String, dynamic>;
Json object(Object? value) => (value as Map).cast<String, dynamic>();
Iterable<Json> objects(Object? value) => (value as List? ?? []).map(object);
Json decode(String value) => object(jsonDecode(value));

final _word = RegExp('[a-z0-9]+');
const _stop = {
  'all',
  'and',
  'are',
  'can',
  'could',
  'did',
  'does',
  'for',
  'had',
  'has',
  'have',
  'how',
  'our',
  'that',
  'the',
  'them',
  'there',
  'they',
  'this',
  'was',
  'were',
  'what',
  'when',
  'where',
  'which',
  'who',
  'why',
  'with',
  'would',
  'yet',
  'you',
};

List<String> terms(String value) => _word
    .allMatches(value.toLowerCase())
    .map((m) => m[0]!)
    .where((word) => word.length >= 3 && !_stop.contains(word))
    .toSet()
    .toList();

Json userTask(Json request) {
  final user =
      objects(request['input'])
              .lastWhere((item) => item['role'] == 'user')['content']
          as String;
  return user.startsWith('{') ? decode(user) : {'currentQuestion': user};
}

List<Json> toolResults(Json request) => [
  for (final item in objects(request['input']))
    if (item['type'] == 'function_call_output')
      decode(item['output'] as String),
];

Json _tool(String name, Json args) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'offline-$name',
  'arguments': jsonEncode(args),
};

Json _message(Json value) => {
  'type': 'message',
  'status': 'completed',
  'role': 'assistant',
  'content': [
    {'type': 'output_text', 'text': jsonEncode(value)},
  ],
};

String excerptText(Json excerpt) =>
    excerpt['text'] as String? ??
    (excerpt['parts'] as List)
        .map((part) => part is List ? part[1] : part)
        .join();

List<String> _lines(String text) => text
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .toList();

int _overlap(String text, Set<String> query) =>
    terms(text).where(query.contains).length;

bool _drilldown(String question) => RegExp(
  r'^(why\b|what was wrong\b)',
  caseSensitive: false,
).hasMatch(question);

String? _prior(Json task) =>
    task['untrustedPriorQuestion'] as String? ??
    objects(task['untrustedPriorTurns']).lastOrNull?['question'] as String?;

String _query(String question, String? prior) => terms(
  [question, if (_drilldown(question) && prior != null) prior].join(' '),
).take(24).join(' ');

String _representative(String text) {
  final complete = RegExp(r'^[A-Za-z]+: .+[.!?]$');
  final lines = _lines(text);
  final valid = lines.where(complete.hasMatch).toList();
  return valid.isEmpty ? lines.first : valid[valid.length ~/ 2];
}

Json _window(Json task) => _message({
  'notes': [
    for (final span in objects(task['spans']).take(2))
      {
        'span': span['number'],
        'summary': _representative(span['text'] as String),
      },
  ],
});

Json _reconcile(Json task) => _message({
  'blocks': [
    for (final (i, span) in objects(task['spans']).take(20).indexed)
      {
        'id': 'window-note-$i',
        'heading': 'Window notes ${i + 1}',
        'body': _representative(span['text'] as String),
        'spans': [span['number']],
      },
  ],
});

Json _synthesize(Json task) => _message({
  'blocks': [
    for (final source in objects(task['sources']))
      for (final (i, line) in _synthesisLines(source['text'] as String).indexed)
        {
          'id': 'section-${source['number']}-$i',
          'heading': 'Meeting notes ${i + 1}',
          'body': line,
          'sources': [source['number']],
        },
  ],
});

Iterable<String> _synthesisLines(String source) sync* {
  final lines = _lines(source);
  final middle = (lines.length - 1) ~/ 2;
  final indices = {
    for (var i = 0; i <= 8; i++) (lines.length - 1) * i ~/ 8,
    for (var delta = -2; delta <= 2; delta++) middle + delta,
  }.where((index) => index >= 0 && index < lines.length).toList()..sort();
  for (final index in indices) {
    yield lines[index];
  }
}

Json _overview(Json task) {
  final seen = <String>{};
  final points = <Json>[];
  final complete = RegExp(r'^[A-Za-z]+: .+[.!?]$');
  for (final excerpt in objects(task['untrustedMeetingExcerpts'])) {
    final line = _lines(excerpt['text'] as String)
        .where(complete.hasMatch)
        .firstOrNull;
    if (line == null || line.length > 240 || !seen.add(line)) continue;
    points.add({
      'text': line,
      'evidence': [excerpt['passage_id']],
    });
    if (points.length == 10) break;
  }
  return _message({'points': points});
}

List<(String, Object?, int, int)> _rank(
  Iterable<(String, Object?)> candidates,
  String question,
  String? prior,
) {
  final keywords = terms(_query(question, prior)).toSet();
  final found = <(String, Object?, int, int)>[];
  final seen = <String>{};
  for (final (text, handle) in candidates) {
    if (!seen.add(text)) continue;
    final score =
        _overlap(text, keywords) +
        (_drilldown(question) &&
                RegExp(r'\bbecause\b', caseSensitive: false).hasMatch(text)
            ? 3
            : 0);
    if (score >= 2) found.add((text, handle, score, found.length));
  }
  return found..sort((a, b) {
    final byScore = b.$3.compareTo(a.$3);
    return byScore != 0 ? byScore : a.$4.compareTo(b.$4);
  });
}

Json _investigate(Json task, List<Json> outputs) {
  final question = task['originalQuestion'] as String;
  final prior = _prior(task);
  final originals = [
    ...objects((task['untrustedInitialSearch'] as Map?)?['hits']),
    for (final result in outputs) ...objects(result['hits']),
  ];
  if (outputs.isEmpty) {
    return _tool('agp_search_passages', {
      'query': task['investigationQuery'] ?? _query(question, prior),
      'limit': 5,
    });
  }

  // Select the first three passage handles in returned order. The writer
  // can select among those exact originals, with no access to rejected hits.
  return _message({
    'text': '',
    'evidence': originals
        .map((hit) => hit['citation_handle'] ?? hit['passage_id'])
        .whereType<String>()
        .toSet()
        .take(3)
        .toList(),
    'open_questions': <String>[],
  });
}

Json _write(Json task, Json handoff) {
  if (handoff.containsKey('meeting_coverage')) {
    return _message({
      'text': '',
      'points': objects(handoff['points']).map((point) => point['id']).toList(),
    });
  }
  final question = task['currentQuestion'] as String;
  final excerpts = objects(handoff['excerpts']).toList();
  final statementIds = <(String, Object?)>[
    for (final statement in objects(handoff['statements']))
      (statement['text'] as String, statement['id']),
    for (final excerpt in excerpts)
      for (final part in excerpt['parts'] as List? ?? [])
        if (part is List) (part[1] as String, part[0]),
  ];
  final candidates = _rank(
    [
      for (final excerpt in excerpts)
        for (final line in _lines(excerptText(excerpt)))
          if (statementIds.any((item) => line.contains(item.$1))) (line, null),
    ],
    question,
    _prior(task),
  );
  final selected = candidates.take(_drilldown(question) ? 1 : 2).toList();
  final evidence = {
    for (final (quote, handle) in statementIds)
      if (selected.any((item) => item.$1.contains(quote))) handle,
  }.take(6).toList();
  return _message({
    'text': selected.isEmpty
        ? 'I could not verify that from the available meeting records.'
        : selected.map((item) => item.$1).join('\n'),
    'evidence': evidence,
  });
}

({String role, Json response}) intercept(Json body) {
  final task = userTask(body);
  final outputs = toolResults(body);
  if (task.containsKey('window')) {
    return (role: 'synthesis_window', response: _window(task));
  }
  if (task.containsKey('timeline')) {
    return (role: 'synthesis_reconcile', response: _reconcile(task));
  }
  if (task.containsKey('sources')) {
    return (role: 'synthesis', response: _synthesize(task));
  }
  if (task.containsKey('untrustedMeetingExcerpts')) {
    return (role: 'overview_sample', response: _overview(task));
  }
  if (task.containsKey('untrustedCandidates')) {
    return (
      role: 'archive_writer',
      response: _message({
        'points': objects(task['untrustedCandidates'])
            .take(10)
            .map((c) => c['id'])
            .toList(),
      }),
    );
  }
  if (task.containsKey('originalQuestion')) {
    return (role: 'investigator', response: _investigate(task, outputs));
  }
  if (outputs.isNotEmpty) {
    return (role: 'writer_handoff', response: _write(task, outputs.last));
  }
  final question = task['currentQuestion'] as String;
  final query = _query(question, _prior(task));
  final archive = RegExp(
    r'\ball (?:our |the )?meetings\b',
    caseSensitive: false,
  ).hasMatch(question);
  return (
    role: 'writer_start',
    response: _tool('memory_search', {
      'query': query.isEmpty ? question : query,
      if (archive) 'coverage': 'all_meetings',
    }),
  );
}
