// The frozen extractor handles archive batches as it handled the old sample.
// Both writers select offered points in order. The archive already interleaves
// batches and uses numeric IDs, so only the transport shape and cap differ.
import 'dart:convert';

import 'probe.dart' as baseline;

baseline.Json taskOf(baseline.Json body) {
  final user =
      baseline
              .objects(body['input'])
              .lastWhere((item) => item['role'] == 'user')['content']
          as String;
  return user.startsWith('{') ? baseline.decode(user) : {};
}

List<baseline.Json> reply(baseline.Json body) {
  final task = taskOf(body);
  if (!task.containsKey('untrustedCandidates')) return baseline.reply(body);
  return [
    {
      'type': 'message',
      'status': 'completed',
      'role': 'assistant',
      'content': [
        {
          'type': 'output_text',
          'text': jsonEncode({
            'points': [
              for (final candidate
                  in baseline.objects(task['untrustedCandidates']).take(10))
                candidate['id'] as int,
            ],
          }),
        },
      ],
    },
  ];
}
