import 'dart:convert';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const overviewQuestion =
    'what are these meetings about what are the 10 main points';

Map<String, Object?> message(Map<String, Object?> value) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {'type': 'output_text', 'text': jsonEncode(value)},
  ],
};

http.Response reply(LiveProvider provider, Map<String, Object?> output) {
  if (provider == LiveProvider.openai) {
    return http.Response(
      jsonEncode({
        'model': 'scripted',
        'status': 'completed',
        'usage': {'input_tokens': 4800, 'output_tokens': 260},
        'output': [output],
      }),
      200,
    );
  }
  final part = output['type'] == 'function_call'
      ? {
          'functionCall': {
            'name': output['name'],
            'args': jsonDecode(output['arguments']! as String),
          },
        }
      : {
          'text':
              ((output['content']! as List).single
                  as Map<String, dynamic>)['text'],
        };
  return http.Response(
    jsonEncode({
      'usageMetadata': {'promptTokenCount': 4800, 'candidatesTokenCount': 260},
      'candidates': [
        {
          'content': {
            'role': 'model',
            'parts': [part],
          },
          'finishReason': 'STOP',
        },
      ],
    }),
    200,
  );
}

const olderDecision = 'The committee approved the cobalt permit for 18 sites.';

Future<Map<String, String>> seedOverview(
  DesktopController controller, {
  int count = 13,
}) async {
  final originals = <String, String>{};
  for (var i = 0; i < count; i++) {
    final opening = i == 0
        ? olderDecision
        : 'The team opened pilot ${i.toString().padLeft(2, '0')} for review.';
    final source = 'overview-source-$i';
    final text = '$opening\n${'Routine status discussion. 🎙️\n' * 2500}';
    originals[source] = text;
    await controller.importTranscript(
      meeting: Meeting(
        id: 'overview-meeting-$i',
        title: 'Planning meeting $i',
        startedAt: DateTime.utc(2026, 11, i + 1),
        timezone: 'UTC',
      ),
      sourceId: source,
      revision: 1,
      text: text,
      reason: 'Synthetic overview fixture',
    );
  }
  return originals;
}

class OverviewFixture {
  OverviewFixture(this.provider, {this.beforeBatch});

  final LiveProvider provider;
  final Future<void> Function(List<int>)? beforeBatch;
  int requests = 0;
  int peakRequestBytes = 0;
  final batches = <List<int>>[];

  late final client = MockClient((request) async {
    requests++;
    final bytes = utf8.encode(request.body).length;
    if (bytes > peakRequestBytes) peakRequestBytes = bytes;
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    if (bytes > 60000 ||
        (body['tools'] as List?)?.isNotEmpty == true ||
        request.body.contains('meetingOverviewCheckpoint')) {
      throw StateError('Unexpected overview request');
    }
    final openAi = provider == LiveProvider.openai;
    final last = (body[openAi ? 'input' : 'contents'] as List).last as Map;
    final user =
        (openAi ? last['content'] : (last['parts'] as List).single['text'])
            as String;
    final task = jsonDecode(user) as Map;
    if (task['originalQuestion'] != overviewQuestion) {
      throw StateError('Expected the original screenshot question');
    }
    if (task['untrustedMeetingExcerpts'] case final List<dynamic> samples) {
      final numbers = samples
          .map((s) => s['meeting_number'] as int)
          .toSet()
          .toList();
      batches.add(numbers);
      await beforeBatch?.call(numbers);
      return reply(
        provider,
        message({
          'points': [
            for (final sample in samples)
              if ((sample['text'] as String).startsWith('The '))
                {
                  'text': (sample['text'] as String).split('\n').first,
                  'evidence': [sample['passage_id']],
                },
          ],
        }),
      );
    }
    final candidates = (task['untrustedCandidates'] as List)
        .cast<Map<String, dynamic>>();
    if (candidates.any(
      (c) => !(c['original_excerpt'] as String).contains(c['text'] as String),
    )) {
      throw StateError('Candidate omitted its original statement');
    }
    return reply(
      provider,
      message({
        'points': [
          ...candidates.where((c) => c['text'] == olderDecision),
          ...candidates.where((c) => c['text'] != olderDecision),
        ].take(10).map((c) => c['id']).toList(),
      }),
    );
  });
}
