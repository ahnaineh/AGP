import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message;
import 'desktop_model_led_investigation_test.dart'
    show Json, answer, input, reply, results;
import 'support/personal_memory_fixture.dart' show claim, proposals;

final f = jsonDecode(
  File(Platform.environment['REVIEW_FREEZE']!).readAsStringSync(),
);
void main() {
  for (final enabled in [false, true]) {
    for (final meetingOn in [false, true])
      for (final i in [0, 3, 8, 10, 11, 12]) {
        testWidgets('supplement $enabled $meetingOn $i', (tester) async {
          await tester.binding.setSurfaceSize(const Size(1280, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final audit = <Json>[];
          final observations = <Json>[];
          final foreground = <int>[], personalLearning = <int>[];
          late Directory workspace;
          late DesktopController desktop;
          void configure() {
            desktop.configure(
              SessionProvider(
                LiveProvider.openai,
                'explicit-model-id',
                'offline',
              ),
            );
            desktop.setPersonalMemoryEnabled(enabled);
          }

          Future<void> mount() async {
            await tester.pumpWidget(AgpApp(controller: desktop));
          }

          await tester.runAsync(() async {
            workspace = await Directory.systemTemp.createTemp('blind-');
            desktop = await DesktopController.open(workspace);
            configure();
          });
          addTearDown(() async {
            File(
              '${Platform.environment['REVIEW_OUT']}/$enabled-$meetingOn-$i.json',
            ).writeAsStringSync(
              jsonEncode({'audit': audit, 'observations': observations}),
            );
            await desktop.close();
            await workspace.delete(recursive: true);
          });
          final synth = MockClient((request) async {
            final task = _user(input(request));
            final src = (task['sources'] as List).first;
            audit.add({
              'stage': 'meeting',
              'body': request.body,
              'bytes': request.bodyBytes.length,
              'task': task,
            });
            return reply([
              message(
                jsonEncode({
                  'blocks': [
                    {
                      'id': 'account',
                      'heading': task['title'] ?? 'Cabinet decision',
                      'body': src['text'] ?? 'Cabinet decision',
                      'sources': [src['number']],
                    },
                  ],
                }),
              ),
            ], tokens: 20);
          });
          addTearDown(synth.close);
          if (i != 8)
            await tester.runAsync(() async {
              for (final (j, m) in (f['meetings'] as List).indexed) {
                await desktop.importTranscript(
                  meeting: Meeting(
                    id: 'm$j',
                    title: m[1],
                    startedAt: DateTime.parse(m[0] + 'T00:00:00Z'),
                    timezone: 'UTC',
                  ),
                  sourceId: 's$j',
                  revision: 1,
                  text: m[2],
                );
              }
              if (i >= 10) {
                for (final (id, text) in [
                  ('base', 'The Quill Index cabinet is cedar.'),
                  (
                    'change',
                    'Effective 2026-06-12, the Quill Index cabinet changes from cedar to willow.',
                  ),
                  if (i == 12)
                    (
                      'conflict',
                      'Effective 2026-06-12, the Quill Index cabinet changes from cedar to pine.',
                    ),
                ]) {
                  await desktop.importTranscript(
                    meeting: Meeting(
                      id: id,
                      title: 'Quill Index',
                      startedAt: DateTime.utc(2026, 5, id == 'base' ? 1 : 10),
                      timezone: 'UTC',
                    ),
                    sourceId: id,
                    revision: 1,
                    text: text,
                  );
                }
              }
              if (meetingOn) {
                desktop.enableBackgroundSynthesis(client: synth);
                await desktop.waitForBackgroundSynthesis();
              }
            });
          await mount();
          Future<void> send(
            String prompt,
            http.Response Function(int, List<Json>) script, {
            String Function(Json)? learn,
          }) async {
            var calls = 0;
            final client = MockClient((request) async {
              final wire = input(request);
              final task = _user(wire);
              if (task.containsKey('userText')) {
                expect(enabled, isTrue);
                audit.add({
                  'stage': 'learning',
                  'prompt': prompt,
                  'task': task,
                  'body': request.body,
                  'bytes': request.bodyBytes.length,
                  'wire': wire,
                });
                personalLearning.add(request.bodyBytes.length);
                return reply([
                  message(learn?.call(task) ?? proposals()),
                ], tokens: 30);
              }
              audit.add({
                'stage': 'answer',
                'prompt': prompt,
                'body': request.body,
                'bytes': request.bodyBytes.length,
                'wire': wire,
              });
              foreground.add(request.bodyBytes.length);
              return script(++calls, wire);
            });
            await tester.enterText(
              find.widgetWithText(TextField, 'Ask a question or follow up'),
              prompt,
            );
            await tester.pump();
            try {
              await tester.runAsync(() async {
                final done = Completer<void>();
                void changed() {
                  if (!desktop.busy &&
                      desktop.turns.lastOrNull?.question == prompt &&
                      !done.isCompleted) {
                    done.complete();
                  }
                }

                desktop.addListener(changed);
                try {
                  await http.runWithClient(() async {
                    await tester.tap(find.text('Send'));
                    await done.future.timeout(const Duration(seconds: 25));
                  }, () => client);
                } finally {
                  desktop.removeListener(changed);
                }
              });
            } finally {
              client.close();
            }
            await tester.pump();
            expect(
              desktop.turns.last.status,
              RunStatus.succeeded,
              reason: desktop.turns.last.reason,
            );
            expect(desktop.personalMemoryError, isNull, reason: prompt);
          }

          Future<void> reopen() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(() async {
              await desktop.close();
              desktop = await DesktopController.open(workspace);
              configure();
            });
            await mount();
          }

          Future<void> record(String q) async {
            final t = desktop.turns.last;
            final refs = <Object?>[];
            await tester.runAsync(() async {
              for (final raw in t.answer?['evidence'] ?? []) {
                final ref = SourceRef.fromJson(raw);
                await desktop.inspectCitation(ref);
                refs.add({
                  'ref': raw,
                  'reopened': desktop.selectedSource?.input.content.substring(
                    ref.startUtf16!,
                    ref.endUtf16!,
                  ),
                });
              }
            });
            observations.add({
              'prompt': q,
              'text': t.answer?['text'],
              'refs': refs,
              'reason': t.reason,
            });
          }

          Future<void> archive(int k) async {
            final q = k < 10
                ? f['cases'][k][0] as String
                : 'Which cabinet applies to Quill Index on 2026-06-${k == 10 ? '11' : '13'}?';
            final query = k < 10 ? 'Nacre Harbor' : 'Quill Index';
            await send(q, (step, wire) {
              final out = results(wire);
              if (step == 1)
                return reply([
                  call('memory_search', {'query': query}, 'archive'),
                ]);
              if (step == 2)
                return reply([
                  call('agp_search_passages', {'query': query}, 'originals'),
                ]);
              if (step == 3) {
                final hits = (out.last['hits'] as List);
                return reply([
                  message(
                    jsonEncode({
                      'evidence': [for (final hit in hits) hit['passage_id']],
                      'open_questions': [],
                    }),
                  ),
                ]);
              }
              if (step == 4) {
                final hand = readWriterHandoff(out.last);
                final rows = (hand['statements'] as List);
                return reply([
                  message(
                    jsonEncode({
                      'claims': [
                        if (rows.isNotEmpty)
                          {
                            'kind': 'report',
                            'evidence': [
                              for (final row in rows.take(6)) row['id'],
                            ],
                          },
                      ],
                      'gaps': [],
                    }),
                  ),
                ]);
              }
              throw StateError('Unexpected stage $step');
            });
            await record(q);
          }

          if (i >= 10) {
            await archive(i);
          } else if (i < 6) {
            if (i == 4) {
              await archive(0);
              await reopen();
            }
            await archive(i);
            if (i == 4) {
              await reopen();
              await record(f['cases'][4][0]);
            }
          } else if (i < 8) {
            if (i == 6) {
              await archive(5);
              await reopen();
            }
            final q = f['cases'][i][0] as String;
            await send(
              q,
              (_, wire) => answer('Which project do you mean?', []),
            );
            await record(q);
          } else if (i == 8) {
            for (final (label, value) in [
              ('Tern Loom', 'saffron'),
              ('Tern Loom', 'pewter'),
              ('Tern Loom Bay', 'aquamarine'),
            ]) {
              final q = 'For $label, I now prefer $value labels.';
              await send(
                q,
                (_, wire) => answer('Understood.', []),
                learn: (task) {
                  final old = (task['existing'] as List);
                  return proposals([
                    claim(
                      q,
                      statement: q,
                      title: 'Label color',
                      key: 'label-color',
                      label: label,
                      replaces: value == 'pewter' && old.isNotEmpty
                          ? old.first['id']
                          : null,
                    ),
                  ]);
                },
              );
            }
            await reopen();
            for (final q in [
              'Which labels do I prefer for Tern Loom?',
              'What did I prefer before?',
            ]) {
              if (q.startsWith('What did')) await reopen();
              await send(q, (_, wire) {
                final values = jsonEncode(
                  _user(wire)['untrustedPersonalMemory'],
                );
                return answer(
                  [
                    'saffron',
                    'pewter',
                    'aquamarine',
                  ].where(values.contains).join(', ').padRight(1, '?'),
                  [],
                );
              });
              await record(q);
            }
          } else {
            final q = 'Write a two-word greeting.';
            await send(q, (_, wire) => answer('Hello there.', []));
            await record(q);
          }
        });
      }
  }
}

Json _user(List<Json> wire) => jsonDecode(
  wire.firstWhere(
        (row) =>
            row['role'] == 'user' && (row['content'] as String).startsWith('{'),
      )['content']
      as String,
) as Json;
