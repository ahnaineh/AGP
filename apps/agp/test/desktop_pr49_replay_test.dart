import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

typedef Json = Map<String, dynamic>;
const baseline = bool.fromEnvironment('PR49_BASELINE');
const model = 'openai/gpt-6.1-terra';

Map<String, List<Object?>> handles(List<dynamic> messages) => {
  for (final msg in messages.where((m) => m['role'] == 'tool'))
    ...toolHandles(jsonDecode(msg['content'] as String) as Json),
};

Map<String, List<Object?>> toolHandles(Json tool) => {
  for (final hit in [...?tool['hits'] as List?, ...?tool['passages'] as List?])
    if (hit['passage_id'] != null && hit['source'] != null)
      hit['passage_id'] as String: [
        hit['source']['id'],
        hit['source']['start_utf16'],
      ],
  for (final ex in tool['excerpts'] as List? ?? [])
    for (final part in ex['parts'] as List? ?? [])
      if (part is List) part[0] as String: [ex['source']['id'], part[1]],
  if (tool['investigation_id'] case final String id)
    id: ['investigation', null],
};

void main() {
  final data = jsonDecode(
    File('test/fixtures/pr49_replies.json').readAsStringSync(),
  ) as Json;
  late Directory dir;
  late DesktopController desktop;
  Future<void> open() async {
    desktop = await DesktopController.open(dir);
    desktop.configure(
      SessionProvider(
        LiveProvider.openrouter,
        model,
        'fixture',
        upstream: 'openai',
      ),
    );
    desktop.setPersonalMemoryEnabled(true);
  }

  Future<void> replay(String id) async {
    final question =
        (int.tryParse(id) == null
                ? data['questions'][id]
                : data['facts'][int.parse(id)])
            as String;
    final trace = data['traces'][id] as List;
    var calls = 0;
    final elapsed = Stopwatch()..start();
    final captured = <String>[];
    await desktop.ask(
      question,
      client: MockClient((request) async {
        captured.add(request.body);
        var index = calls++;
        final messages = (jsonDecode(request.body) as Json)['messages'] as List;
        if (!baseline &&
            int.tryParse(id) == null &&
            (messages.last['content'] as String).startsWith('{"userText"')) {
          index = trace.length - 1;
        }
        final old = jsonDecode(jsonEncode(trace[index])) as Json;
        final message = old['choices'][0]['message'] as Json;
        if (index == 0 && {'both', 'meeting_only'}.contains(id)) {
          message['reasoning_details'] = [
            {
              'type': 'reasoning.encrypted',
              'data': 'x' * (id == 'both' ? 3930 : 3640),
            },
          ];
        }
        if (index == 4) {
          final bytes = switch (id) {
            'both' => 16500,
            'meeting_only' => 17300,
            _ => 0,
          };
          if (bytes > 0) {
            message['reasoning_details'] = [
              {'type': 'reasoning.encrypted', 'data': 'x' * bytes},
            ];
          }
        }
        final actual = handles(
          (jsonDecode(request.body) as Json)['messages'] as List,
        );
        String remap(String text) {
          for (final entry in (old['ids'] as Json).entries) {
            final replacement = actual.entries
                .where(
                  (handle) =>
                      jsonEncode(handle.value) == jsonEncode(entry.value),
                )
                .firstOrNull;
            if (replacement != null) {
              text = text.replaceAll(entry.key, replacement.key);
            }
          }
          return text;
        }

        if (message['content'] case final String content) {
          message['content'] = remap(content);
        }
        if (message['tool_calls'] case final List<dynamic> tools) {
          if (!baseline &&
              {'both', 'meeting_only', 'personal_only'}.contains(id)) {
            tools.removeWhere(
              (t) => t['function']['name'] == 'agp_search_personal_memory',
            );
          }
          for (final t in tools) {
            t['function']['arguments'] = remap(
              t['function']['arguments'] as String,
            );
          }
        }
        return http.Response(
          jsonEncode({
            'id': 'replay-$calls',
            'object': 'chat.completion',
            'provider': 'OpenAI',
            'model': model,
            'choices': old['choices'],
            'usage': old['usage'],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final turn = desktop.turns.last;
    // ignore: avoid_print
    print(
      'REPLAY $id calls=$calls ms=${elapsed.elapsedMilliseconds} status=${turn.status.name} reason=${turn.reason} answer=${turn.answer?['text']}',
    );
    if (baseline) {
      if ({'both', 'meeting_only'}.contains(id)) {
        expect(turn.reason, 'context_budget');
      }
      return;
    }
    if (int.tryParse(id) != null) return;
    expect(turn.status.name, 'succeeded', reason: turn.reason);
    final expected =
        {
          'both': ['spiral route booklet', '09:15'],
          'meeting_only': ['saved personal preference', '09:15'],
          'personal_only': ['spiral route booklet', 'couldn’t verify'],
          'compound': [
            '09:15',
            'Jules',
            'Thursday',
            'Nobody has been assigned',
          ],
          'control': ['Lina'],
        }[id] ??
        [];
    for (final part in expected) {
      expect(turn.answer!['text'], contains(part));
    }
    if (id == 'meeting_only') {
      for (final body in captured) {
        expect(body, isNot(contains('spiral route booklet')));
        expect(body, isNot(contains('folded route card')));
        expect(body, isNot(contains('laminated map')));
      }
    }
    for (final ref in turn.answer!['evidence'] as List) {
      expect(
        await desktop.memory.readCitedPassage(SourceRef.fromJson(ref as Json)),
        isNotNull,
      );
    }
  }

  test(
    'terminal opaque continuation is excluded from publication budget',
    () async {
      if (baseline) return;
      dir = await Directory.systemTemp.createTemp('pr49-terminal-');
      await open();
      try {
        await desktop.ask(
          'Hello',
          client: MockClient((request) async {
            final wire = jsonDecode(request.body) as Json;
            final learner = (wire['messages'].last['content'] as String)
                .startsWith('{"userText"');
            return http.Response(
              jsonEncode({
                'model': model,
                'provider': 'OpenAI',
                'choices': [
                  {
                    'finish_reason': 'stop',
                    'message': {
                      'role': 'assistant',
                      'content': learner
                          ? '{"proposals":[]}'
                          : '{"text":"Hello there.","evidence":[]}',
                      if (!learner)
                        'reasoning_details': [
                          {'type': 'reasoning.encrypted', 'data': 'x' * 34000},
                        ],
                    },
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        expect(desktop.turns.last.answer?['text'], 'Hello there.');
      } finally {
        await desktop.close();
        await dir.delete(recursive: true);
      }
    },
  );

  final fresh = jsonDecode(
    File('../../eval/pr49_architecture/fresh.json').readAsStringSync(),
  ) as Json;
  for (final row in <(String, List<String>, List<String>)>[
    ('explicit_unassigned', ['No one has been assigned'], ['Soren']),
    ('missing', ['couldn’t verify'], ['No one has been assigned', 'Soren']),
    (
      'compound',
      ['07:25', 'Rowan', 'Friday', 'No one has been assigned'],
      ['06:10', '05:30', 'Soren'],
    ),
    (
      'mixed_reverse',
      ['07:25', 'mint tea'],
      ['pocket diagram', 'full-page chart'],
    ),
    (
      'mixed_separate',
      ['07:25', 'pocket diagram'],
      ['mint tea', 'full-page chart'],
    ),
    (
      'unsupported_personal',
      ['07:25', 'couldn’t verify a saved'],
      ['mint tea', 'pocket diagram', 'full-page chart'],
    ),
  ]) {
    test('frozen development control ${row.$1}', () async {
      if (baseline) return;
      dir = await Directory.systemTemp.createTemp('pr49-fresh-');
      await open();
      try {
        var i = 0;
        for (final original in fresh['meetings'] as List) {
          i++;
          await desktop.importTranscript(
            meeting: Meeting(
              id: 'fresh-$i',
              title: original[0] as String,
              startedAt: DateTime.utc(2026, 11, 10 + i),
              timezone: 'UTC',
            ),
            sourceId: 'original-$i',
            revision: 1,
            text: original[1] as String,
          );
        }
        i = 0;
        for (final (label, title, value) in [
          ('Maple Reach', 'Route handout', 'a pocket diagram'),
          ('Maple Ridge', 'Route handout', 'a full-page chart'),
          ('Maple Reach', 'Morning drink', 'mint tea'),
        ]) {
          final quote = fresh['facts'][i++] as String;
          await desktop.ask(
            quote,
            client: MockClient((request) async {
              final wire = jsonDecode(request.body) as Json;
              final synthesis = (wire['messages'].last['content'] as String)
                  .startsWith('{"userText"');
              final response = synthesis
                  ? {
                      'proposals': [
                        {
                          'scope': 'project',
                          'label': label,
                          'key': title.toLowerCase().replaceAll(' ', '-'),
                          'title': title,
                          'statement': 'The user prefers $value for $label.',
                          'quote': quote,
                          'replaces': null,
                        },
                      ],
                    }
                  : {'text': 'Acknowledged.', 'evidence': <Object?>[]};
              return http.Response(
                jsonEncode({
                  'id': 'seed-$i',
                  'model': model,
                  'provider': 'OpenAI',
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {
                        'role': 'assistant',
                        'content': jsonEncode(response),
                      },
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }),
          );
          expect(desktop.turns.last.answer?['text'], contains(value));
        }
        var calls = 0;
        await desktop.ask(
          fresh['questions'][row.$1] as String,
          client: MockClient((request) async {
            calls++;
            for (final value in [
              'mint tea',
              'pocket diagram',
              'full-page chart',
            ]) {
              expect(request.body, isNot(contains(value)));
            }
            final wire = jsonDecode(request.body) as Json;
            final history = wire['messages'] as List;
            final last = history.last['content'] as String;
            final toolNames = (wire['tools'] as List? ?? [])
                .map((t) => t['function']['name'])
                .toSet();
            final seen = handles(history);
            final Object reply;
            String? call;
            if (last.startsWith('{"userText"')) {
              reply = {'proposals': <Object?>[]};
            } else if (toolNames.contains('memory_search')) {
              call = 'memory_search';
              reply = {
                'query': 'Maple Reach gate access list battery inspection',
              };
            } else if (toolNames.contains('agp_search_passages') &&
                calls == 2) {
              call = 'agp_search_passages';
              reply = {
                'query': 'Maple Reach gate access list battery inspection',
                'limit': 5,
              };
            } else if (seen.keys.any(
                  (key) => !key.startsWith('st_') && !key.startsWith('inv_'),
                ) &&
                toolNames.contains('agp_search_passages')) {
              reply = {
                'text': '',
                'evidence': seen.keys.toList(),
                'open_questions': <Object?>[],
              };
            } else {
              reply = {
                'claims': <Object?>[],
                'gaps': ['answer'],
              };
            }
            return http.Response(
              jsonEncode({
                'id': 'fresh-$calls',
                'model': model,
                'provider': 'OpenAI',
                'choices': [
                  {
                    'finish_reason': call == null ? 'stop' : 'tool_calls',
                    'message': {
                      'role': 'assistant',
                      'content': call == null ? jsonEncode(reply) : null,
                      if (call != null)
                        'tool_calls': [
                          {
                            'id': 'tool-$calls',
                            'type': 'function',
                            'function': {
                              'name': call,
                              'arguments': jsonEncode(reply),
                            },
                          },
                        ],
                    },
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        expect(
          desktop.turns.last.status,
          RunStatus.succeeded,
          reason: desktop.turns.last.reason,
        );
        final answer = desktop.turns.last.answer!;
        for (final expected in row.$2) {
          expect(answer['text'], contains(expected));
        }
        for (final forbidden in row.$3) {
          expect(answer['text'], isNot(contains(forbidden)));
        }
        final citations = (answer['evidence'] as List).map(
          (ref) => SourceRef.fromJson(ref as Json),
        );
        await desktop.close();
        await open();
        for (final ref in citations) {
          expect(await desktop.memory.readCitedPassage(ref), isNotNull);
        }
      } finally {
        await desktop.close();
        await dir.delete(recursive: true);
      }
    });
  }

  for (final id in [
    'both',
    'meeting_only',
    'personal_only',
    'compound',
    'control',
    'scope',
  ]) {
    test('recorded Desktop Send $id', () async {
      dir = await Directory.systemTemp.createTemp('pr49-replay-');
      await open();
      try {
        var i = 0;
        for (final original in data['meetings'] as List) {
          i++;
          await desktop.importTranscript(
            meeting: Meeting(
              id: 'pq-$i',
              title: original[0] as String,
              startedAt: DateTime.utc(2026, 11, 10 + i),
              timezone: 'UTC',
            ),
            sourceId: 'minutes-$i',
            revision: 1,
            text: original[1] as String,
          );
        }
        final clean = id == 'compound' || id == 'control';
        if (!clean) {
          for (final seed in ['0', '1', '2']) {
            await replay(seed);
            await desktop.close();
            await open();
          }
        }
        await replay(id);
      } finally {
        await desktop.close();
        await dir.delete(recursive: true);
      }
    });
  }
}
