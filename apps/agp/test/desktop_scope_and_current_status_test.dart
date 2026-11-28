import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart'
    show Json, input, reply, results;
import 'support/personal_memory_fixture.dart';

List<Json> writerOffers(Json handoff) =>
    (readWriterHandoff(handoff)['statements'] as List<Object?>).cast<Json>();

Map<String, Object?> report(List<Object?> ids) => {
  'kind': 'report',
  'evidence': ids,
};

void main() {
  late Directory directory;
  late DesktopController desktop;

  Future<void> open({bool personal = false}) async {
    desktop = await DesktopController.open(directory);
    desktop.configure(
      personal
          ? SessionProvider(LiveProvider.openai, model, secret)
          : offlineProvider(),
    );
    if (personal) desktop.setPersonalMemoryEnabled(true);
  }

  Future<void> mount(WidgetTester tester, {bool personal = false}) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('agp-scope-review-');
      await open(personal: personal);
    });
    addTearDown(() async {
      await desktop.close();
      await directory.delete(recursive: true);
    });
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<void> restart(WidgetTester tester, {bool personal = false}) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await desktop.close();
      await open(personal: personal);
    });
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<void> send(
    WidgetTester tester,
    String question,
    http.Client client, {
    RunStatus status = RunStatus.succeeded,
  }) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Ask a question or follow up'),
      question,
    );
    await tester.pump();
    await tester.runAsync(() async {
      final complete = Completer<void>();
      void changed() {
        if (!desktop.busy &&
            desktop.turns.lastOrNull?.question == question &&
            !complete.isCompleted) {
          complete.complete();
        }
      }

      desktop.addListener(changed);
      try {
        await http.runWithClient(() async {
          await tester.tap(find.text('Send'));
          await complete.future.timeout(const Duration(seconds: 25));
        }, () => client);
      } finally {
        desktop.removeListener(changed);
        client.close();
      }
    });
    await tester.pump();
    expect(
      desktop.turns.last.status,
      status,
      reason: desktop.turns.last.reason,
    );
  }

  Future<void> seed(String id, String title, int day, String text) =>
      desktop.importTranscript(
        meeting: Meeting(
          id: id,
          title: title,
          startedAt: DateTime.utc(2033, 1, day),
          timezone: 'UTC',
        ),
        sourceId: id,
        revision: 1,
        text: text,
      );

  testWidgets(
    'direct, delegated and synthesis payloads respect overlapping scopes',
    (tester) async {
      await mount(tester, personal: true);
      const provider = LiveProvider.openai;
      Future<void> teach(String label, String color, {String? replaces}) async {
        final question = replaces == null
            ? 'For $label, I prefer $color folders.'
            : 'Correction: for $label, I now prefer $color folders.';
        await send(
          tester,
          question,
          scripted(provider, [
            (_, _) => noAnswerEvidence,
            (_, _) => proposals([
              claim(
                question,
                label: label,
                key: 'folder-color',
                title: 'Folder color',
                statement: 'The user prefers $color folders for $label.',
                replaces: replaces,
              ),
            ]),
          ]),
        );
        expect(desktop.personalMemoryError, isNull);
      }

      await teach('Mira', 'blue');
      final old = desktop.personalMemory.entries().single.id.toString();
      await teach('Mira', 'amber', replaces: old);
      await teach('Mira North', 'green');
      await restart(tester, personal: true);

      Future<void> recall(
        String question,
        Set<String> expected, {
        bool delegated = false,
        Set<String>? synthesis,
      }) async {
        Set<String> labels(Object? wire) => {
          for (final row in (wire as List? ?? const []))
            (row as Map)['label'] as String,
        };
        var dispatched = 0;
        final script = scripted(provider, [
          (input, wire) {
            expect(
              labels(jsonDecode(input)['untrustedPersonalMemory']),
              expected,
            );
            return delegated
                ? (
                    name: 'memory_search',
                    id: 'child',
                    args: <String, Object?>{'query': 'Mira folder color'},
                  )
                : noAnswerEvidence;
          },
          if (delegated) ...[
            (_, _) => (
              name: 'agp_search_personal_memory',
              id: 'lookup',
              args: <String, Object?>{'query': 'Mira folder preferences'},
            ),
            (input, _) {
              expect(labels(jsonDecode(input)['personal_memory']), expected);
              return '{"text":"","evidence":[]}';
            },
            (input, _) {
              expect(
                labels(jsonDecode(input)['untrusted_personal_memory']),
                expected,
              );
              return noAnswerEvidence;
            },
          ],
          (input, _) {
            expect(
              labels(jsonDecode(input)['existing']),
              synthesis ?? expected,
            );
            return proposals();
          },
        ]);
        await send(
          tester,
          question,
          MockClient((request) async {
            dispatched++;
            expect(request.body, isNot(contains('prefers blue folders')));
            for (final (label, value) in [
              ('Mira', 'amber'),
              ('Mira North', 'green'),
            ]) {
              if (!expected.contains(label)) {
                expect(request.body, isNot(contains('prefers $value folders')));
              }
            }
            final replay = http.Request(request.method, request.url)
              ..headers.addAll(request.headers)
              ..bodyBytes = request.bodyBytes;
            return http.Response.fromStream(await script.send(replay));
          }),
        );
        expect(dispatched, delegated ? 5 : 2);
        expect(desktop.personalMemoryError, isNull);
      }

      await recall('What color folders do I prefer for Mira?', {'Mira'});
      await recall('What color folders do I prefer for Mira North?', {
        'Mira North',
      }, delegated: true);
      await recall('Compare my folder preferences for Mira North and Mira.', {
        'Mira',
        'Mira North',
      });

      final north = desktop.personalMemory.entries().singleWhere(
        (entry) => entry.label == 'Mira North',
      );
      desktop.forgetPersonalMemory(north.id);
      await restart(tester, personal: true);
      await recall('Which folder color do I prefer for Mira North?', {});
      await recall('What are my folder preferences for Mira and Mira North?', {
        'Mira',
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'crossing spans, whole-word boundaries and clipped synthesis quotes',
    (tester) async {
      await mount(tester, personal: true);
      const provider = LiveProvider.openai;
      for (final (label, color) in [
        ('Port', 'blue'),
        ('Port East', 'amber'),
        ('East Gate', 'violet'),
        ('Gateway', 'orange'),
      ]) {
        final question = 'For $label, I prefer $color accents.';
        await send(
          tester,
          question,
          scripted(provider, [
            (_, _) => noAnswerEvidence,
            (_, _) => proposals([
              claim(
                question,
                label: label,
                statement: 'User prefers $color accents for $label.',
              ),
            ]),
          ]),
        );
        expect(desktop.personalMemoryError, isNull);
      }
      const question = 'For Port East Gate, I now prefer white accents.';
      await send(
        tester,
        question,
        scripted(provider, [
          (input, _) {
            expect(jsonDecode(input)['untrustedPersonalMemory'], isNull);
            return noAnswerEvidence;
          },
          (input, _) {
            expect(jsonDecode(input)['existing'], isEmpty);
            return proposals([
              claim(
                'Port East',
                label: 'Port',
                statement: 'User prefers white accents for Port.',
              ),
            ]);
          },
        ]),
      );
      expect(desktop.personalMemoryError, isNotNull);
      expect(desktop.personalMemory.entries(), hasLength(4));
      await send(
        tester,
        'Which accents are my preference for Gateways?',
        scripted(provider, [
          (input, _) {
            expect(jsonDecode(input)['untrustedPersonalMemory'], isNull);
            return noAnswerEvidence;
          },
          (input, _) {
            expect(jsonDecode(input)['existing'], isEmpty);
            return proposals();
          },
        ]),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'current dispatch checks other meetings and keeps unchanged time',
    (tester) async {
      await mount(tester);
      const previous = 'Talon dispatch approved dock C at 07:00.';
      const changed =
          'Talon dispatch has moved to dock F. Timing is unchanged.';
      await tester.runAsync(() async {
        await seed('approval', 'Dispatch approval', 1, previous);
        await seed('move', 'Dispatch correction', 2, changed);
        await seed(
          'decoy',
          'General shipping',
          3,
          'Other dispatch moved to dock G. Talon lighting was unchanged.',
        );
      });
      var calls = 0;
      final client = MockClient((request) async {
        final outputs = results(input(request));
        switch (++calls) {
          case 1:
            return reply([
              call('memory_search', {'query': 'Talon dispatch'}, 'child'),
            ]);
          case 2:
            return reply([
              call('agp_search_passages', {
                'query': 'Talon dock C approval',
                'meeting_id': 'approval',
              }, 'one-meeting'),
            ]);
          case 3:
            final hit = outputs.last['hits'].single;
            expect(hit['meeting_id'], 'approval');
            return reply([
              message(
                jsonEncode({
                  'evidence': [hit['passage_id']],
                  'open_questions': <String>[],
                }),
              ),
            ]);
          case 4:
            final handoff = outputs.last;
            expect(handoff['current_status_review'], 'checked');
            final statements = writerOffers(handoff);
            expect(statements.first['text'], contains('dock F'));
            expect(jsonEncode(statements), isNot(contains('dock G')));
            final ids = [
              for (final phrase in ['dock F', '07:00'])
                statements.singleWhere(
                  (s) => (s['text'] as String).contains(phrase),
                )['id'],
            ];
            return reply([
              message(
                jsonEncode({
                  'claims': [report(ids)],
                  'gaps': <String>[],
                }),
              ),
            ]);
        }
        throw StateError('Unexpected provider dispatch');
      });
      await send(
        tester,
        'Where and when is Talon dispatch now, and who owns it?',
        client,
      );
      final answer = desktop.turns.last.answer!;
      expect(
        answer['text'],
        allOf(
          contains('dock F'),
          contains('Timing is unchanged'),
          contains('07:00'),
          contains('who owns the requested item'),
        ),
      );
      expect(calls, 4);
      expect(answer['toolCalls'], 2);
      final refs = (answer['evidence'] as List)
          .cast<Map<String, dynamic>>()
          .map(SourceRef.fromJson)
          .toList();
      expect(refs.map((ref) => ref.sourceId).toSet(), {'move', 'approval'});
      await restart(tester);
      await tester.runAsync(() async {
        expect(desktop.turns.last.answer?['text'], answer['text']);
        for (final ref in refs) {
          final opened = await readSavedExcerpt(desktop.memory, ref);
          expect(
            opened.excerpt.text,
            ref.sourceId == 'approval' ? previous : changed,
          );
        }
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'current venue preserves an independent limit and a named owner',
    (tester) async {
      await mount(tester);
      await tester.runAsync(() async {
        await seed(
          'venue-start',
          'Facilities kickoff',
          3,
          'Vela shuttle will use Bay 4.',
        );
        await seed(
          'venue-change',
          'Facilities handover',
          5,
          'Vela shuttle will use Bay 9 only if the ramp inspection passes.',
        );
        await seed(
          'venue-cap',
          'Passenger safety',
          2,
          'Vela shuttle has a six-person limit. Priya owns the Vela shuttle.',
        );
        await seed(
          'venue-unrelated',
          'Separate maintenance',
          6,
          'Vela lights are off. The overnight shuttle moved to Bay 10.',
        );
      });
      var calls = 0;
      await send(
        tester,
        'Where is the Vela shuttle now, what is its passenger limit, and who owns it?',
        MockClient((request) async {
          final outputs = results(input(request));
          switch (++calls) {
            case 1:
              return reply([
                call('memory_search', {'query': 'Vela shuttle'}, 'child'),
              ]);
            case 2:
              return reply([
                call('agp_search_passages', {
                  'query': 'Vela shuttle Bay 4',
                  'meeting_id': 'venue-start',
                }, 'anchor'),
              ]);
            case 3:
              return reply([
                message(
                  jsonEncode({
                    'evidence': [outputs.last['hits'].single['passage_id']],
                    'open_questions': <String>[],
                  }),
                ),
              ]);
            case 4:
              final handoff = outputs.last;
              expect(jsonEncode(handoff), isNot(contains('Bay 10')));
              final statements = writerOffers(handoff);
              final ids = [
                for (final phrase in [
                  'Bay 9',
                  'six-person limit',
                  'Priya owns',
                ])
                  statements.singleWhere(
                    (s) => (s['text'] as String).contains(phrase),
                  )['id'],
              ];
              return reply([
                message(
                  jsonEncode({
                    'claims': [report(ids)],
                    'gaps': <String>[],
                  }),
                ),
              ]);
          }
          throw StateError('Unexpected provider dispatch');
        }),
      );
      final answer = desktop.turns.last.answer!;
      expect(
        answer['text'],
        allOf(
          contains('Bay 9 only if the ramp inspection passes'),
          contains('six-person limit'),
          contains('Priya owns'),
          isNot(contains('Bay 4')),
          isNot(contains('Bay 10')),
          isNot(contains('couldn’t verify who owns')),
        ),
      );
      expect(calls, 4);
      expect(answer['toolCalls'], 2);
      expect((answer['evidence'] as List).map((ref) => ref['id']).toSet(), {
        'venue-change',
        'venue-cap',
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (question, expectsReview) in [
    ('What did the status report say about Talon dispatch?', false),
    ('Where did the owner say Talon dispatch would go?', false),
    ('Where is Talon dispatch in the review process now?', true),
  ]) {
    testWidgets('archive status intent: $question', (tester) async {
      await mount(tester);
      const first = 'Talon dispatch is scheduled for dock C.';
      const correction = 'Talon dispatch has moved to dock F.';
      await tester.runAsync(() async {
        await seed('original', 'Status report', 1, first);
        await seed('correction', 'Dispatch correction', 2, correction);
      });

      var calls = 0;
      await send(
        tester,
        question,
        MockClient((request) async {
          final outputs = results(input(request));
          switch (++calls) {
            case 1:
              return reply([
                call('memory_search', {'query': 'Talon dispatch'}, 'child'),
              ]);
            case 2:
              return reply([
                call('agp_search_passages', {
                  'query': 'Talon dispatch',
                  'meeting_id': 'original',
                }, 'original'),
              ]);
            case 3:
              return reply([
                message(
                  jsonEncode({
                    'evidence': [outputs.last['hits'].single['passage_id']],
                  }),
                ),
              ]);
            case 4:
              final handoff = outputs.last;
              expect(
                handoff['current_status_review'],
                expectsReview ? 'checked' : isNull,
              );
              final offers = writerOffers(handoff);
              expect(
                offers.map((offer) => offer['text']),
                expectsReview ? contains(correction) : [first],
              );
              return reply([
                message(
                  jsonEncode({
                    'claims': [
                      report([
                        offers.firstWhere(
                          (offer) =>
                              offer['text'] ==
                              (expectsReview ? correction : first),
                        )['id'],
                      ]),
                    ],
                    'gaps': <String>[],
                  }),
                ),
              ]);
          }
          throw StateError('Unexpected provider dispatch');
        }),
      );
      final answer = desktop.turns.last.answer!['text'];
      expect(answer, contains(expectsReview ? correction : first));
      expect(answer, isNot(contains('who owns the requested item')));
      expect(calls, 4);
    });
  }

  for (final (question, scoped) in [
    ('How many Juniper kits did the standup approve, and who signed?', true),
    (
      'During the Juniper standup, what cap is still in effect and who signed?',
      true,
    ),
    ('What is the current Juniper shipment cap, and who signed?', false),
  ]) {
    testWidgets('scope and specific signer gap: $question', (tester) async {
      await mount(tester);
      const original = 'Juniper standup capped shipments at 18 kits.';
      await tester.runAsync(() async {
        await seed('standup', 'Juniper standup', 1, original);
        await seed(
          'demo',
          'Unrelated demo',
          2,
          'Juniper demo capped shipments at 80 kits.',
        );
      });
      var calls = 0;
      await send(
        tester,
        question,
        MockClient((request) async {
          final outputs = results(input(request));
          switch (++calls) {
            case 1:
              return reply([
                call('memory_search', {'query': 'Juniper standup'}, 'child'),
              ]);
            case 2:
              return reply([
                call('agp_search_passages', {
                  'query': 'Juniper standup kits',
                  'meeting_id': 'standup',
                }, 'search'),
              ]);
            case 3:
              return reply([
                message(
                  jsonEncode({
                    'evidence': [outputs.last['hits'].single['passage_id']],
                    'open_questions': ['attribution'],
                  }),
                ),
              ]);
            case 4:
              expect(jsonEncode(outputs.last), isNot(contains('80 kits')));
              final offered = writerOffers(outputs.last);
              return reply([
                message(
                  jsonEncode({
                    'claims': [
                      {
                        'kind': 'report',
                        'evidence': [offered.single['id']],
                      },
                    ],
                    'gaps': ['assignee'],
                  }),
                ),
              ]);
          }
          throw StateError('Unexpected provider dispatch');
        }),
      );
      final answer = desktop.turns.last.answer!;
      expect(
        answer['text'],
        allOf(
          contains('18 kits'),
          contains('who signed'),
          isNot(contains('80 kits')),
          isNot(contains('named assignee')),
        ),
      );
      expect((answer['text'] as String).contains('across meetings'), !scoped);
      expect(calls, 4);
      expect(answer['toolCalls'], 2);
      if (question.startsWith('How many')) {
        await restart(tester);
        const followUp = 'Who signed that?';
        var followUpCalls = 0;
        await send(
          tester,
          followUp,
          MockClient((request) async {
            followUpCalls++;
            expect(
              request.body,
              allOf(
                contains('18 kits'),
                contains(followUp),
                isNot(contains('80 kits')),
              ),
            );
            return reply([
              message('{"text":"No signer was established.","evidence":[]}'),
            ]);
          }),
        );
        expect(followUpCalls, 1);
        expect(desktop.turns.last.answer?['text'], contains('No signer'));
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
