import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../tool/fixtures/meeting_overview.dart'
    show message, overviewQuestion, reply;

const _target = 'Station 0 approved a tracking change.';
const _decoy = 'Station 19 approved a tracking change.';
const _broadQuery = 'Summarize all our meetings.';

void main() {
  for (final provider in [LiveProvider.openai, LiveProvider.gemini]) {
    group(provider.name, () {
      late Directory directory;
      late DesktopController controller;
      late List<int> progress;

      setUp(() async {
        directory = await Directory.systemTemp.createTemp('agp-archive-scope-');
        addTearDown(() => directory.delete(recursive: true));
        controller = await DesktopController.open(directory);
        addTearDown(() => controller.close());
        controller.configure(
          SessionProvider(provider, 'scripted', 'OFFLINE-ONLY'),
        );
        for (var i = 0; i < 35; i++) {
          await controller.importTranscript(
            meeting: Meeting(
              id: 'm$i',
              title: 'Meeting $i',
              startedAt: DateTime.utc(2025, 1, i + 1),
              timezone: 'UTC',
            ),
            sourceId: 's$i',
            revision: 1,
            text: 'Station $i approved a tracking change.',
          );
        }
        progress = [];
        controller.addListener(() {
          if (controller.overviewProgress case final value?) {
            progress.add(value.visited);
          }
        });
      });

      Future<void> reopen() async {
        await controller.close();
        controller = await DesktopController.open(directory);
        controller.configure(
          SessionProvider(provider, 'scripted', 'OFFLINE-ONLY'),
        );
      }

      for (final question in [
        'What changed in Meeting 0?',
        'Can you recap what we covered at the very first meeting?',
        'Summarize all our meetings from last week.',
        'What were our recent meetings about?',
        'Give me the main takeaways from all meetings about tracking.',
        'Résume toutes nos réunions, sauf les plus récentes.',
      ]) {
        test('rejects broad route for "$question"', () async {
          var calls = 0;
          final client = MockClient((request) async {
            expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
            expect(request.body, isNot(contains(_decoy)));
            if (++calls == 1) {
              expect(request.body, contains(question));
              // The model supplied broader text than the user's question.
              return reply(provider, _broadCall);
            }
            expect(calls, 2);
            expect(_toolOutput(provider, request.body), {
              'status': 'archive_scope_unconfirmed',
            });
            return reply(provider, message(_noEvidence));
          });
          addTearDown(client.close);
          await controller.ask(question, client: client);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['evidence'], isEmpty);
          expect(turn.answer!['modelCalls'], 2);
          expect(turn.answer!['toolCalls'], 1);
          expect(turn.answer!['meetingOverviewCheckpoint'], isNull);
          expect(progress, isEmpty);
          expect(controller.pendingOverview, isNull);
        });
      }

      test('preserves the focus of a recent-meetings request', () async {
        final client = MockClient((request) async {
          expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
          return reply(provider, message(_noEvidence));
        });
        addTearDown(client.close);
        await controller.ask(
          'What were our recent meetings about?',
          client: client,
        );
        final turn = controller.turns.last;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(turn.answer!['modelCalls'], 1);
        expect(turn.answer!['toolCalls'], 0);
        expect(progress, isEmpty);
      });

      test('clarifies the exact failed overview retry after reopen', () async {
        final client = MockClient(
          (_) async => reply(provider, message(_noEvidence)),
        );
        addTearDown(client.close);
        await controller.ask(
          'When was the antenna demonstration?',
          client: client,
        );
        final overload = await _oversizedSearch(controller, provider);
        await controller.ask(overviewQuestion, client: overload);
        expect(
          controller.turns.last.reason,
          'child_tool_result_context_budget',
        );
        expect(
          controller.turns.last.failureDescription,
          contains('retrieved evidence exceeded'),
        );
        await controller.ask('what??', client: client);
        await reopen();
        expect(controller.turns.map((t) => t.status), [
          RunStatus.succeeded,
          RunStatus.failed,
          RunStatus.succeeded,
        ]);
        var calls = 0;
        final retry = MockClient((request) async {
          calls++;
          return _overloadReply(provider, request);
        });
        addTearDown(retry.close);
        await controller.ask(overviewQuestion, client: retry);
        final turn = controller.turns.last;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(
          turn.answer!['text'],
          'Which meetings should I summarize: all meetings or a specific set?',
        );
        expect(turn.answer!['evidence'], isEmpty);
        expect(calls, 0);
        expect(progress, isEmpty);
      });

      test(
        'ordinary evidence overflow on exact retry asks for narrower scope',
        () async {
          const question = 'Find evidence';
          final first = await _oversizedSearch(controller, provider);
          await controller.ask(question, client: first);
          expect(
            controller.turns.last.reason,
            'child_tool_result_context_budget',
          );
          await reopen();
          final retry = _overloadClient(provider);
          addTearDown(retry.close);
          await controller.ask(question, client: retry);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['evidence'], isEmpty);
          expect(
            turn.answer!['text'],
            contains('Which meeting, topic, or date range'),
          );
        },
      );

      test('recaps the exact named meetings in order after restart', () async {
        const question =
            'What were these meetings about, from oldest to newest?';
        const next = 'Station 1 approved a tracking change.';
        final prior = MockClient(
          (_) async => reply(provider, message(_noEvidence)),
        );
        addTearDown(prior.close);
        await controller.ask('Compare Meeting 1 and Meeting 0.', client: prior);
        await reopen();
        var calls = 0;
        final client = MockClient((request) async {
          calls++;
          expect(request.body, isNot(contains(_decoy)));
          final task = _lastTask(
            provider,
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          expect(task['originalQuestion'], question);
          if (task['untrustedMeetingExcerpts']
              case final List<Object?> excerpts) {
            expect(
              excerpts.map(
                (value) => (value as Map<String, Object?>)['meeting'],
              ),
              ['Meeting 1', 'Meeting 0'],
            );
            return reply(
              provider,
              message({
                'points': [
                  for (final value in excerpts.cast<Map<String, Object?>>())
                    {
                      'text': value['text'],
                      'evidence': [value['passage_id']],
                    },
                ],
              }),
            );
          }
          final candidates = (task['untrustedCandidates'] as List<Object?>)
              .cast<Map<String, Object?>>();
          expect(candidates.map((value) => value['meeting_started_at']), [
            '2025-01-02T00:00:00.000Z',
            '2025-01-01T00:00:00.000Z',
          ]);
          return reply(
            provider,
            message({
              'points': [1, 2],
            }),
          );
        });
        addTearDown(client.close);
        await controller.ask(question, client: client);
        final turn = controller.turns.last;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(turn.answer!['text'], contains('1. $_target'));
        expect(turn.answer!['text'], contains('2. $next'));
        expect(turn.answer!['text'], contains('visited 2 of 2'));
        expect(calls, 2);
        expect(controller.pendingOverview, isNull);
        await reopen();
        final refs = (controller.turns.last.answer!['evidence'] as List)
            .cast<Map<String, dynamic>>()
            .map(SourceRef.fromJson);
        expect(refs.map((ref) => ref.sourceId), ['s0', 's1']);
        for (final (index, ref) in refs.indexed) {
          expect(
            (await controller.memory.readCitedPassage(ref))?.text,
            [_target, next][index],
          );
        }
      });

      test('clarifies when a named selection cannot be resolved', () async {
        final client = MockClient(
          (_) async => reply(provider, message(_noEvidence)),
        );
        addTearDown(client.close);
        await controller.ask(
          'Compare Meeting 0 and an unknown meeting.',
          client: client,
        );
        final unexpected = MockClient((_) async => fail('Unexpected dispatch'));
        addTearDown(unexpected.close);
        await controller.ask(
          'What were these meetings about?',
          client: unexpected,
        );
        final turn = controller.turns.last;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(
          turn.answer!['text'],
          contains('Which meetings should I summarize'),
        );
        expect(turn.answer!['evidence'], isEmpty);
        expect(turn.answer!['modelCalls'], 0);
        expect(controller.pendingOverview, isNull);
      });

      for (final scoped in [true, false]) {
        final label = scoped ? 'cites Meeting 0' : 'withholds Meeting 19';
        final transcript = scoped ? _target : _decoy;
        test('recovers via focused search and $label', () async {
          var calls = 0;
          final client = MockClient((request) async {
            expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
            if (scoped) expect(request.body, isNot(contains(_decoy)));
            switch (++calls) {
              case 1:
                return reply(provider, _broadCall);
              case 2:
                expect(_toolOutput(provider, request.body), {
                  'status': 'archive_scope_unconfirmed',
                });
                return reply(
                  provider,
                  _call('memory_search', 'focused', {
                    'query': 'What changed in Meeting 0?',
                  }),
                );
              case 3:
                return reply(
                  provider,
                  _call('agp_search_passages', 'original', {
                    'query': 'tracking change',
                    'meeting_id': scoped ? 'm0' : 'm19',
                  }),
                );
              case 4:
                final hit =
                    (_toolOutput(provider, request.body)['hits']
                                as List<Object?>)
                            .single
                        as Map<String, Object?>;
                expect(hit['text'], transcript);
                return reply(
                  provider,
                  message({
                    'text': transcript,
                    'evidence': [hit['passage_id']],
                  }),
                );
              case 5:
                final handoff = _toolOutput(provider, request.body);
                expect(handoff['text'], transcript);
                return reply(
                  provider,
                  message({
                    'text': transcript,
                    'evidence': handoff['evidence'],
                  }),
                );
              default:
                fail('Unexpected extra provider request');
            }
          });
          addTearDown(client.close);
          await controller.ask('What changed in Meeting 0?', client: client);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          final answer = turn.answer!;
          expect(
            answer['text'],
            scoped ? _target : contains('couldn’t verify'),
          );
          expect(answer['modelCalls'], 5);
          expect(answer['toolCalls'], 3);
          if (scoped) {
            final ref = SourceRef.fromJson(
              (answer['evidence'] as List<Object?>).single
                  as Map<String, Object?>,
            );
            expect(ref.sourceId, 's0');
            expect(
              (await controller.memory.readCitedPassage(ref))?.text,
              _target,
            );
          } else {
            expect(answer['evidence'], isEmpty);
            expect(answer['text'], isNot(contains(_decoy)));
          }
          expect(progress, isEmpty);
          expect(controller.pendingOverview, isNull);
        });
      }

      test(
        'accepts an explicit whole-archive paraphrase from the model route',
        () async {
          const question =
              'Could you recap all of our meetings, from oldest to newest?';
          var calls = 0;
          final client = MockClient((request) async {
            if (++calls == 1) {
              expect(request.body, contains(question));
              return reply(provider, _broadCall);
            }
            final wire = jsonDecode(request.body) as Map<String, dynamic>;
            final task = _lastTask(provider, wire);
            final excerpts = task['untrustedMeetingExcerpts'] as List?;
            if (excerpts == null) {
              return reply(
                provider,
                message({
                  'points': [1],
                }),
              );
            }
            final excerpt = excerpts.first as Map;
            return reply(
              provider,
              message({
                'points': [
                  {
                    'text': excerpt['text'],
                    'evidence': [excerpt['passage_id']],
                  },
                ],
              }),
            );
          });
          addTearDown(client.close);
          await controller.ask(question, client: client);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['modelCalls'], 8);
          expect(turn.answer!['toolCalls'], 1);
          expect(turn.answer!['text'], contains('visited 18 of 35'));
          expect(controller.pendingOverview?.visited, 18);
        },
      );
    });
  }
}

Future<MockClient> _oversizedSearch(
  DesktopController controller,
  LiveProvider provider,
) async {
  final date = DateTime.utc(2026);
  await controller.memory.ingest(
    SourceInput(
      eventId: 'large-event',
      sourceId: 'large-source',
      revision: 1,
      kind: SourceKind.transcript,
      content: 'Synthetic evidence ' * 2000,
      recordedAt: date,
      ingestedAt: date,
      finalized: true,
    ),
  );
  final client = _overloadClient(provider);
  addTearDown(client.close);
  return client;
}

MockClient _overloadClient(LiveProvider provider) =>
    MockClient((request) async => _overloadReply(provider, request));

http.Response _overloadReply(LiveProvider provider, http.Request request) {
  if (!request.body.contains('originalQuestion')) {
    return reply(
      provider,
      _call('memory_search', 'large', {'query': 'Find evidence'}),
    );
  }
  final output = [
    for (var i = 0; i < 12; i++)
      _call('agp_search_passages', 'find-$i', {
        'query': 'evidence',
        'limit': 5,
      }),
  ];
  return http.Response(
    jsonEncode(
      provider == LiveProvider.openai
          ? {'model': 'scripted', 'status': 'completed', 'output': output}
          : {
              'candidates': [
                {
                  'content': {
                    'role': 'model',
                    'parts': [
                      for (final call in output)
                        {
                          'functionCall': {
                            'name': call['name'],
                            'args': jsonDecode(call['arguments']! as String),
                          },
                        },
                    ],
                  },
                  'finishReason': 'STOP',
                },
              ],
            },
    ),
    200,
  );
}

const _noEvidence = {
  'text': 'I need focused meeting evidence.',
  'evidence': <Object?>[],
};

final _broadCall = _call('memory_search', 'broad', {
  'query': _broadQuery,
  'coverage': 'all_meetings',
});

Map<String, Object?> _call(
  String name,
  String id,
  Map<String, Object?> arguments,
) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': id,
  'arguments': jsonEncode(arguments),
};

Map<String, dynamic> _toolOutput(LiveProvider provider, String body) {
  final wire = jsonDecode(body) as Map<String, dynamic>;
  if (provider == LiveProvider.openai) {
    final item = (wire['input'] as List).last as Map;
    expect(item['type'], 'function_call_output');
    return jsonDecode(item['output'] as String) as Map<String, dynamic>;
  }
  final item = (wire['contents'] as List).last as Map;
  final part = (item['parts'] as List).single as Map;
  return part['functionResponse']['response']['output'] as Map<String, dynamic>;
}

Map<String, dynamic> _lastTask(
  LiveProvider provider,
  Map<String, dynamic> wire,
) {
  final openAi = provider == LiveProvider.openai;
  final last = (wire[openAi ? 'input' : 'contents'] as List).last as Map;
  final text = openAi
      ? last['content']
      : (last['parts'] as List).single['text'];
  return jsonDecode(text as String) as Map<String, dynamic>;
}
