// A deterministic test double at the Responses API boundary. No fixture or
// rubric access. Search terms are a fixed policy shared by both arms.
import 'dart:convert';

typedef Json = Map<String, dynamic>;

Json object(Object? value) => (value as Map).cast<String, dynamic>();
Json decode(String text) => object(jsonDecode(text));
Iterable<Json> objects(Object? value) => (value as List? ?? []).map(object);

final _words = RegExp(r'[a-z]+');
final _calendar = RegExp(
  r'\b(?:January|February|March|April|May|June|July|August|September|October|November|December) \d',
);
final _speaker = RegExp(r'^[A-Za-z]+:\s+');
final _noise = RegExp(
  r'previous minutes were circulated',
  caseSensitive: false,
);

Iterable<String> _lines(String passage) => passage
    .split('\n')
    .map((line) => line.trim().replaceFirst(_speaker, ''))
    .where((line) => line.isNotEmpty && !_noise.hasMatch(line));

String _question(Json task) =>
    (task['currentQuestion'] ?? task['originalQuestion']) as String;

String _focus(String question) {
  final match = RegExp(
    r'original target for the (.*?),|did the (.*?) actually happen',
    caseSensitive: false,
  ).firstMatch(question);
  return match?.group(1) ?? match?.group(2) ?? question;
}

bool _overview(String text) => RegExp(
  r'top ten|10 main (?:points|takeaways)',
  caseSensitive: false,
).hasMatch(text);
bool _change(String text) => text.contains('original target');
bool _occurrence(String text) => text.contains('actually happen');

const _stop = {
  'what',
  'which',
  'for',
  'the',
  'is',
  'and',
  'holds',
  'should',
  'does',
  'did',
};

Set<String> _terms(String text) => _words
    .allMatches(text.toLowerCase())
    .map((match) => match[0]!)
    .where((word) => word.length > 2 && !_stop.contains(word))
    .toSet();

List<Json> _factLines(List<Json> excerpts, String question) {
  final terms = _terms(_focus(question));
  final lines = <Json>[];
  final seen = <String>{};
  for (final excerpt in excerpts) {
    for (final line in _lines(excerpt['text'] as String)) {
      if (!seen.add(line)) continue;
      final rank = _terms(line).intersection(terms).length;
      if (_overview(question)
          ? !_calendar.hasMatch(line) &&
                !line.contains('report yet') &&
                !line.contains('results sheet')
          : rank >= 2) {
        lines.add({'text': line, 'source': excerpt['source'], 'rank': rank});
      }
    }
  }
  if (!_overview(question)) {
    lines.sort((a, b) => (b['rank'] as int).compareTo(a['rank'] as int));
  }
  return lines;
}

Json _tool(String name, Json args, int id) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'offline-$id',
  'arguments': jsonEncode(args),
};

Json _answer(Json body) => {
  'type': 'message',
  'status': 'completed',
  'role': 'assistant',
  'content': [
    {'type': 'output_text', 'text': jsonEncode(body)},
  ],
};

Json _draft(String text, Iterable<Object?> evidence) => {
  'text': text,
  'evidence': evidence.toList(),
};

List<Json> _synthesize(Json task) {
  if (task.containsKey('window')) {
    return [
      _answer({
        'notes': [
          for (final span in objects(task['spans']).take(2))
            {
              'span': span['number'],
              'summary':
                  _lines(span['text'] as String).firstOrNull ??
                  'Routine meeting administration.',
            },
        ],
      }),
    ];
  }
  final windowed = task.containsKey('timeline');
  final items = objects(task[windowed ? 'spans' : 'sources']);
  return [
    _answer({
      'blocks': [
        for (final (i, item) in items.indexed)
          {
            'id': 'record-${i + 1}',
            'heading': _calendar.hasMatch(item['text'] as String)
                ? 'Schedule and decision history'
                : 'Operations, responsibilities and decisions',
            'body': _lines(item['text'] as String).join(' '),
            (windowed ? 'spans' : 'sources'): [item['number']],
          },
      ],
    }),
  ];
}

Json _normalizeExcerpt(Json excerpt) => {
  'source': excerpt['source'],
  'text':
      excerpt['text'] ??
      (excerpt['parts'] as List)
          .map((part) => part is List ? part[1] : part)
          .join(),
};

Iterable<(String, String)> _statements(Json handoff) sync* {
  for (final item in objects(handoff['statements'])) {
    yield (item['id'] as String, item['text'] as String);
  }
  for (final excerpt in objects(handoff['excerpts'])) {
    for (final part in excerpt['parts'] as List? ?? []) {
      if (part is List) yield (part[0] as String, part[1] as String);
    }
  }
}

List<Json> _writer(String question, Json handoff) {
  if (handoff.containsKey('meeting_coverage')) {
    return [
      _answer({
        'text': '',
        'points': objects(handoff['points'])
            .map((point) => point['id'])
            .toList(),
      }),
    ];
  }
  if (_change(question) || _occurrence(question)) {
    final terms = _terms(_focus(question));
    return [
      _answer(
        _draft(
          '',
          [
            for (final (id, text) in _statements(handoff))
              if (_terms(text).containsAll(terms) &&
                  (_change(question)
                      ? RegExp(r'proposed|moved|approved').hasMatch(text)
                      : text.contains('approved')))
                id,
          ].take(6),
        ),
      ),
    ];
  }
  final lines = _factLines(
    objects(handoff['excerpts']).map(_normalizeExcerpt).toList(),
    question,
  ).take(_overview(question) ? 10 : 1).toList();
  final text = lines.isEmpty
      ? 'I could not verify that from the available meeting records.'
      : _overview(question)
      ? lines.indexed.map((e) => '${e.$1 + 1}. ${e.$2['text']}').join('\n')
      : lines.single['text'] as String;
  return [_answer(_draft(text, lines.map((item) => item['source'])))];
}

List<Json> _investigate(Json task, List<Json> outputs, int ordinal) {
  final question = _question(task);
  if (task['untrustedMeetingExcerpts'] case final List<Object?> excerpts) {
    final points = <Json>[];
    final seen = <String>{};
    for (final excerpt in excerpts.map(object)) {
      for (final line in _lines(excerpt['text'] as String)) {
        if (points.length == 10) break;
        if (_calendar.hasMatch(line) ||
            line.contains('results sheet') ||
            line.contains('report yet') ||
            !seen.add(line)) {
          continue;
        }
        points.add({
          'text': line,
          'evidence': [excerpt['passage_id']],
        });
      }
    }
    return [
      _answer({'points': points}),
    ];
  }
  if (_overview(question)) {
    throw StateError(
      'The standalone overview did not reach the overview sampler',
    );
  }
  final focus = _focus(question);
  if (outputs.isEmpty) {
    return [
      _tool('agp_search_passages', {'query': focus, 'limit': 5}, ordinal),
    ];
  }

  final initial = object(task['untrustedInitialSearch'] ?? {});
  final originals = [
    ...objects(initial['hits']),
    for (final output in outputs)
      ...objects(output['hits']).where((hit) => hit.containsKey('text')),
  ];
  if (outputs.length == 1) {
    final present = {
      for (final original in originals) object(original['source'])['id'],
    };
    final accountLeads = <String>{};
    final notebook = object(task['untrustedNotebook'] ?? {});
    final terms = _terms(focus);
    const accountPrefix = 'meeting-account:';
    for (final block in objects(notebook['blocks'])) {
      final body = block['body'] as String;
      final id = block['page_id'] as String;
      if (!id.startsWith(accountPrefix) ||
          _terms(body).intersection(terms).length < 2 ||
          objects(block['original_leads'])
              .any((lead) => present.contains(object(lead['source'])['id']))) {
        continue;
      }
      accountLeads.add(id.substring(accountPrefix.length));
    }
    if (accountLeads.isNotEmpty) {
      return [
        for (final (i, id) in accountLeads.take(3).indexed)
          _tool('agp_search_passages', {
            'query': focus,
            'meeting_id': id,
            'limit': 2,
          }, ordinal + i),
      ];
    }
  }
  final candidates = _factLines(originals, question);
  final selected = <Object?, Object?>{};
  for (final candidate in candidates) {
    final source = candidate['source'];
    final key = object(source)['id'];
    selected.putIfAbsent(
      key,
      () => originals.firstWhere(
        (original) => jsonEncode(original['source']) == jsonEncode(source),
      )['citation_handle'],
    );
    if (selected.length == 4) break;
  }
  // Do not assert a decision or absence in this draft. The writer and
  // production release checks receive the selected original passages.
  return [
    _answer({
      ..._draft('', selected.values),
      'open_questions': [if (_occurrence(question)) 'missing_original'],
    }),
  ];
}

List<Json> reply(Json body) {
  final input = objects(body['input']).toList();
  final user =
      input.lastWhere((item) => item['role'] == 'user')['content'] as String;
  final task = user.startsWith('{') ? decode(user) : {'currentQuestion': user};
  if (task.containsKey('sources') && !task.containsKey('currentQuestion')) {
    return _synthesize(task);
  }
  final outputs = [
    for (final item in input)
      if (item['type'] == 'function_call_output')
        decode(item['output'] as String),
  ];
  final ordinal = input.where((item) => item['type'] == 'function_call').length;
  if (task.containsKey('originalQuestion')) {
    return _investigate(task, outputs, ordinal);
  }
  final question = _question(task);
  if (outputs.isNotEmpty) return _writer(question, outputs.single);
  return [
    _tool('memory_search', {'query': _focus(question)}, ordinal),
  ];
}
