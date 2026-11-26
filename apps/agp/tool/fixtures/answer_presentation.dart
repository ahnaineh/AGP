import 'dart:convert';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../../packages/agp_agent/test/support/writer_handoff.dart';

typedef _Json = Map<String, dynamic>;

final presentationProvider = SessionProvider(
  LiveProvider.openai,
  'synthetic-catalog-fixture',
  'OFFLINE-ONLY',
);
const _counts = [
  'Jo: We have 12 open tickets.',
  'Kai: We have 8 open tickets.',
];
const _dates = [
  'Jo: The triage review is scheduled for 22 May 2031.',
  'Kai: The triage review is scheduled for 19 May 2031.',
];

Future<void> seedPresentation(
  DesktopController controller, {
  List<String> counts = _counts,
}) async {
  for (final (index, title) in ['Triage Monday', 'Triage Thursday'].indexed) {
    await controller.importTranscript(
      meeting: Meeting(
        id: 'triage-$index',
        title: title,
        startedAt: DateTime.utc(2031, 5, 12 + index * 3),
        timezone: 'UTC',
      ),
      sourceId: 'triage-transcript-$index',
      revision: 1,
      text: '${counts[index]}\n${_dates[index]}',
    );
  }
}

/// Synthetic transport that uses dynamically issued Search and writer IDs.
final class PresentationFixture {
  PresentationFixture({this.counts = _counts, this.values = const ['12', '8']});

  final List<String> counts;
  final List<String> values;
  late final http.Client client = MockClient(_respond);
  int requests = 0;
  final questions = <String>[];
  Object? failure;
  String _question = '';
  int _phase = 0;

  Future<http.Response> _respond(http.Request request) async {
    try {
      requests++;
      final body = jsonDecode(request.body) as _Json;
      final input = (body['input'] as List<Object?>).cast<_Json>();
      _Json toolOutput() => jsonDecode(input.last['output'] as String) as _Json;
      final response = switch (_phase++ % 4) {
        0 => _delegate(input),
        1 => _tool('agp_search_passages', {
          'query': 'triage open tickets',
          'limit': 5,
        }, 'search-$requests'),
        2 => _message({
          'text': '',
          'evidence': [
            for (final hit
                in (toolOutput()['hits'] as List<Object?>).cast<_Json>())
              hit['passage_id'],
          ],
        }),
        _ => _write(readWriterHandoff(toolOutput())),
      };
      return http.Response(
        jsonEncode({
          'model': presentationProvider.modelId,
          'status': 'completed',
          'output': [response],
        }),
        200,
      );
    } catch (error) {
      failure = error;
      rethrow;
    }
  }

  _Json _delegate(List<_Json> input) {
    final task = jsonDecode(input.last['content'] as String) as _Json;
    _question = (task['currentQuestion'] as String).toLowerCase();
    questions.add(task['currentQuestion'] as String);
    final lead = _question.startsWith('what does the meeting record')
        ? 'open tickets'
        : 'triage open tickets';
    return _tool('memory_search', {'query': lead}, 'delegate-$requests');
  }

  _Json _write(_Json handoff) {
    final offers = {
      for (final offer
          in (handoff['statements'] as List<Object?>).cast<_Json>())
        offer['text'] as String: offer['id'] as String,
    };
    final timeline = _question.contains('timeline');
    final chart = _question.contains('chart');
    final quotes = timeline ? _dates : counts;
    final ids = quotes
        .map(
          (quote) =>
              offers[quote] ??
              (throw StateError(
                'Original statement missing from handoff: $quote; ${offers.keys}',
              )),
        )
        .toList();
    final followUp = _question.startsWith('what does the meeting record');
    return _message({
      'claims': [
        {
          'kind': 'report',
          'evidence': followUp ? [ids.first] : ids,
        },
      ],
      'gaps': <String>[],
      if (!followUp && !_question.contains('plain'))
        'presentation': {
          'kind': timeline
              ? 'timeline'
              : chart
              ? 'chart'
              : 'table',
          if (chart) 'metric': 'open tickets',
          'rows': [
            for (final (index, id) in ids.indexed)
              {
                'id': _question.contains('unknown') && index == 1
                    ? 'not-offered'
                    : id,
                if (timeline) 'value': ['22 May 2031', '19 May 2031'][index],
                if (chart)
                  'value': _question.contains('invalid') && index == 1
                      ? '80'
                      : values[index],
              },
          ],
        },
    });
  }
}

_Json _tool(String name, _Json arguments, String id) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': id,
  'arguments': jsonEncode(arguments),
};

_Json _message(_Json value) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {'type': 'output_text', 'text': jsonEncode(value)},
  ],
};
