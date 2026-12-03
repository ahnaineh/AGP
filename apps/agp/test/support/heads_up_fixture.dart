import 'dart:convert';

import 'package:http/http.dart' as http;

const headsUpScript = [
  (text: 'I could book the venue for Friday.', speaker: 1),
  (text: 'Yes, Friday is agreed. Please book the venue.', speaker: 2),
  (text: 'Correction, the venue is booked for Monday.', speaker: 1),
  (text: 'I will send the agenda to everyone.', speaker: 2),
  (
    text: 'My venue confirmation says Tuesday, and I cannot verify Monday.',
    speaker: 2,
  ),
  (text: 'This unknown voice should never reach the model.', speaker: -1),
  (text: 'The coffee is good.', speaker: 2),
];

/// Scripted OpenAI Responses wire payloads. Exact assertions guard the adapter
/// boundary and deliberately fail when an interim or unattributed span leaks.
http.Response replyToHeadsUp(
  http.Request request, {
  void Function(Map<String, dynamic>)? seen,
  List<({String text, int speaker})> script = headsUpScript,
  Map<int, String> titles = const {},
  Map<int, String> quotes = const {},
  Map<int, Map<String, Object?>> args = const {},
}) {
  final wire = jsonDecode(request.body) as Map;
  final input = jsonDecode(
    (wire['input'] as List).last['content'] as String,
  ) as Map<String, dynamic>;
  if (wire['model'] != 'gpt-6.1-terra' ||
      wire['store'] != false ||
      wire['text']['format']['type'] != 'json_schema' ||
      wire['reasoning']['effort'] != 'low' ||
      request.url.toString() != 'https://api.openai.com/v1/responses') {
    throw StateError('Unexpected detector provider configuration.');
  }
  seen?.call(input);
  final turns = input['turns'] as List;
  final items = input['items'] as List;
  Map<String, Object?> source(int index) {
    final text = script[index].text;
    final turn = turns.singleWhere((row) => row['text'] == text);
    return {'turn': turn['id'], 'quote': quotes[index] ?? text};
  }

  final updates = <Object>[];
  for (final id in input['new_turns'] as List) {
    final text = turns.singleWhere((row) => row['id'] == id)['text'];
    final step = script.indexWhere((turn) => turn.text == text);
    if (step == 6) continue;
    final (kind, title, refs) = switch (step) {
      0 => ('proposal', 'Book the venue for Friday', [0]),
      1 => ('agreed', 'Book the venue for Friday', [0, 1]),
      2 => ('corrected', 'Venue moved to Monday', [1, 2]),
      3 => ('action', 'Send the agenda', [3]),
      4 => ('conflict', 'Venue date needs confirmation', [2, 4]),
      _ => throw StateError('Unexpected transcript turn: $text'),
    };
    updates.add({
      'kind': args.containsKey(step) ? 'calendar_event' : kind,
      'args': ?args[step],
      'title': titles[step] ?? title,
      'item': const {1, 2, 4}.contains(step)
          ? items.singleWhere(
              (item) =>
                  item['title'].toString().toLowerCase().contains('venue'),
            )['id']
          : null,
      'sources': refs.map(source).toList(),
    });
  }
  return http.Response(
    jsonEncode({
      'model': 'gpt-6.1-terra',
      'status': 'completed',
      'output': [
        {
          'type': 'message',
          'role': 'assistant',
          'status': 'completed',
          'content': [
            {
              'type': 'output_text',
              'text': jsonEncode({'items': updates}),
            },
          ],
        },
      ],
    }),
    200,
  );
}
