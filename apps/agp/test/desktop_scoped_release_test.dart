import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart'
    show Json, answer, input, reply, results;
import 'support/personal_memory_fixture.dart' show claim, proposals;

final _controls = jsonDecode(
  File('../../eval/scoped_release/novel-controls.json').readAsStringSync(),
) as Json;

void main() {
  late Directory directory;
  late Directory root;
  late DesktopController desktop;
  late List<Json> audit;

  Future<void> open() async {
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
    desktop.setPersonalMemoryEnabled(false);
  }

  setUp(() async {
    directory = root = await Directory.systemTemp.createTemp('scoped-send-');
    audit = [];
    await open();
  });
  tearDown(() async {
    await desktop.close();
    await root.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<Json> send(
    WidgetTester tester,
    String question,
    http.Response Function(int, List<Json>) respond, {
    String Function(Json)? learn,
  }) async {
    var calls = 0;
    final client = MockClient((request) async {
      final wire = input(request);
      final task = _firstUser(wire);
      final stage = task.containsKey('userText')
          ? 'learning'
          : task.containsKey('originalQuestion')
          ? 'investigator'
          : results(wire).isEmpty
          ? 'foreground'
          : 'writer';
      audit.add({
        'stage': stage,
        'body': request.body,
        'bytes': request.bodyBytes.length,
      });
      if (stage == 'learning') {
        return reply([message(learn?.call(task) ?? proposals())]);
      }
      return respond(++calls, wire);
    });
    try {
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        question,
      );
      await tester.pump();
      await tester.runAsync(() async {
        final done = Completer<void>();
        void listener() {
          if (!desktop.busy &&
              desktop.turns.lastOrNull?.question == question &&
              !done.isCompleted) {
            done.complete();
          }
        }

        desktop.addListener(listener);
        try {
          await http.runWithClient(() async {
            await tester.tap(find.text('Send'));
            await done.future.timeout(const Duration(seconds: 30));
          }, () => client);
        } finally {
          desktop.removeListener(listener);
        }
      });
    } finally {
      client.close();
    }
    await tester.pump();
    final turn = desktop.turns.last;
    expect(
      turn.status,
      RunStatus.succeeded,
      reason: '$question after $calls requests: ${turn.reason}',
    );
    expect(desktop.personalMemoryError, isNull);
    expect(turn.answer!['modelCalls'], calls);
    return Map<String, dynamic>.of(turn.answer!);
  }

  for (final mode in ['claims', 'ids', 'refs', 'timeline', 'abstain']) {
    testWidgets('novel decisions through Send with $mode writer', (
      tester,
    ) async {
      final cases = [
        ..._controls['questions'] as List,
        // Verify that a missing writer field does not drop an independently
        // supported facet beside an unresolved selection.
        [
          'What gasket applies to Amber Circuit on 2034-03-19, and who owns Amber Circuit?',
          ['disagree', 'nickel', 'graphite', 'Jules'],
          ['titanium'],
          ['plan', 'correction', 'conflict'],
        ],
      ];
      for (final (index, row) in cases.indexed) {
        await tester.pumpWidget(const SizedBox.shrink());
        if (index > 0) {
          await tester.runAsync(() async {
            await desktop.close();
            directory = await root.createTemp('case-');
            await open();
          });
        }
        final (query, required, excluded, sources) = (
          row[0] as String,
          (row[1] as List).cast<String>(),
          (row[2] as List).cast<String>(),
          (row[3] as List).cast<String>(),
        );
        final originals = <String, String>{};
        await tester.runAsync(() async {
          for (final raw in _controls['originals'] as List) {
            final id = raw[0] as String;
            if (id == 'conflict' && index < 2) continue;
            final text = originals[id] = raw[2] as String;
            await desktop.importTranscript(
              meeting: Meeting(
                id: id,
                title: 'Synthetic $id',
                startedAt: DateTime.parse('${raw[1]}T00:00:00Z'),
                timezone: 'UTC',
              ),
              sourceId: id,
              revision: 1,
              text: text,
            );
          }
        });
        await mount(tester);
        final offset = audit.length;
        final result = await send(tester, query, (step, wire) {
          switch (step) {
            case 1:
              return reply([
                call('memory_search', {'query': 'Amber Circuit'}, 'archive'),
              ]);
            case 2:
              return reply([
                call('agp_search_passages', {
                  'query': 'Amber Circuit',
                  'limit': 5,
                }, 'originals'),
              ]);
            case 3:
              return reply([
                message(
                  jsonEncode({
                    'evidence': [
                      for (final hit in results(wire).last['hits'] as List)
                        hit['passage_id'],
                    ],
                  }),
                ),
              ]);
            case 4:
              final handoff = results(wire).last;
              final parsed = readWriterHandoff(handoff);
              final statements = parsed['statements'] as List? ?? const [];
              final ids = statements.take(6).map((row) => row['id']).toList();
              final refs = [
                for (final excerpt in parsed['excerpts'] as List? ?? const [])
                  excerpt['source'],
              ];
              return switch (mode) {
                'claims' => reply([
                  message(
                    jsonEncode({
                      'claims': [
                        if (ids.isNotEmpty) {'kind': 'report', 'evidence': ids},
                      ],
                    }),
                  ),
                ]),
                'ids' => answer('', ids),
                'refs' => answer('Unverified model narrative', refs),
                'timeline' => reply([
                  message(
                    jsonEncode({
                      'temporal': {
                        'intent': 'history',
                        'subject': '',
                        'statements': <Object?>[],
                      },
                    }),
                  ),
                ]),
                _ => reply([
                  message(
                    jsonEncode({
                      'gaps': ['answer'],
                    }),
                  ),
                ]),
              };
          }
          throw StateError('Unexpected Send request $step');
        });
        for (final wording in required) {
          expect(result['text'], contains(wording), reason: query);
        }
        for (final wording in excluded) {
          expect(result['text'], isNot(contains(wording)), reason: query);
        }
        final refs = (result['evidence'] as List)
            .map((item) => SourceRef.fromJson(item as Json))
            .toList();
        expect(
          refs.map((ref) => ref.sourceId).toSet(),
          sources.toSet(),
          reason: query,
        );
        await tester.runAsync(() async {
          for (final ref in refs) {
            await desktop.inspectCitation(ref);
            expect(
              desktop.selectedSource?.input.content,
              originals[ref.sourceId],
            );
            final span = originals[ref.sourceId]!.substring(
              ref.startUtf16!,
              ref.endUtf16!,
            );
            expect(span, isNotEmpty);
          }
        });
        expect(audit.length - offset, 4);
        if (index != 5) {
          for (final request in audit.skip(offset)) {
            expect(request['body'], isNot(contains('DECOY-PAYLOAD-X97')));
          }
        }
      }
      final output = Platform.environment['SCOPED_NOVEL_OUT'];
      if (output != null) {
        File('$output/$mode.json').writeAsStringSync(jsonEncode(audit));
      }
    });
  }

  testWidgets(
    'distributed duties retain exact sites after an empty writer selection',
    (tester) async {
      const originals = {
        'pier': 'Nora: Flint Pier opens at noon. Mika will bring the binders.',
        'quay': 'Omar: Flint Quay opens at dusk. Yara will bring the binders.',
      };
      await tester.runAsync(() async {
        for (final entry in originals.entries) {
          await desktop.importTranscript(
            meeting: Meeting(
              id: entry.key,
              title: 'Flint ${entry.key}',
              startedAt: DateTime.utc(2034),
              timezone: 'UTC',
            ),
            sourceId: entry.key,
            revision: 1,
            text: entry.value,
          );
        }
      });
      await mount(tester);
      Future<Json> ask(String question) => send(
        tester,
        question,
        (step, wire) => switch (step) {
          1 => reply([
            call('memory_search', {'query': 'Flint binders'}, 'archive'),
          ]),
          2 => reply([
            call('agp_search_passages', {
              'query': 'Flint binders',
              'limit': 5,
            }, 'find'),
          ]),
          3 => reply([
            message(
              jsonEncode({
                'evidence': [
                  for (final hit
                      in (results(wire).last['hits'] as List).cast<Json>())
                    hit['passage_id'],
                ],
                'open_questions': <String>[],
              }),
            ),
          ]),
          4 => reply([message('{"claims":[],"gaps":["answer"]}')]),
          _ => throw StateError('Unexpected request $step'),
        },
      );

      final result = await ask(
        'The binders are required at both Flint branches. Who brings each copy?',
      );
      expect(
        result['text'],
        contains('Flint Pier — Mika will bring the binders.'),
      );
      expect(
        result['text'],
        contains('Flint Quay — Yara will bring the binders.'),
      );
      expect(result['text'], isNot(contains('couldn’t verify')));
      final refs = (result['evidence'] as List)
          .map((item) => SourceRef.fromJson(item as Json))
          .toList();
      expect(refs.map((ref) => ref.sourceId), unorderedEquals(originals.keys));
      for (final ref in refs) {
        final original = originals[ref.sourceId]!;
        expect(
          original.substring(ref.startUtf16!, ref.endUtf16!),
          contains(ref.sourceId == 'pier' ? 'Flint Pier' : 'Flint Quay'),
        );
      }

      final partial = await ask(
        'For Flint Pier and Flint Cove, who brings the binders?',
      );
      expect(
        partial['text'],
        contains('Flint Pier — Mika will bring the binders.'),
      );
      expect(
        partial['text'],
        contains('who brings the binders for Flint Cove'),
      );
      expect(partial['text'], isNot(contains('Yara')));
      expect(partial['evidence'], hasLength(1));
    },
  );

  testWidgets('new and ambiguous scopes stay out of every Send body', (
    tester,
  ) async {
    await mount(tester);
    desktop.setPersonalMemoryEnabled(true);
    final questions = (_controls['personal'] as List).cast<String>();
    for (final (index, question) in questions.take(3).indexed) {
      final offset = audit.length;
      await send(
        tester,
        question,
        (step, wire) {
          return switch (step) {
            1 => reply([
              call('memory_search', {
                'query': 'Meadow Vector notes',
              }, 'personal'),
            ]),
            2 => reply([
              call('agp_search_personal_memory', {
                'query': 'Meadow Vector notes',
              }, 'probe'),
            ]),
            3 => reply([
              call('agp_search_passages', {
                'query': 'Meadow Vector notes',
              }, 'empty-archive'),
            ]),
            4 => answer('', []),
            5 => answer('Understood.', []),
            _ => throw StateError('Unexpected Send request $step'),
          };
        },
        learn: (_) => proposals([
          if (index < 2)
            claim(
              question,
              label: index == 0 ? 'Meadow Vector' : 'meadow vector studio',
              key: 'notes',
              title: 'Notes',
            ),
        ]),
      );
      final wires = audit.skip(offset).toList();
      expect(wires.map((wire) => wire['stage']).toSet(), {
        'foreground',
        'investigator',
        'writer',
        'learning',
      });
      for (final wire in wires) {
        if (index > 0) expect(wire['body'], isNot(contains('apricot')));
        if (index > 1) expect(wire['body'], isNot(contains('azure')));
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await desktop.close();
      await open();
      desktop.setPersonalMemoryEnabled(true);
    });
    await mount(tester);
    for (final (index, question) in questions.skip(3).indexed) {
      await send(tester, question, (_, wire) {
        final contexts = _firstUser(wire)['untrustedPersonalMemory'] as List;
        expect(contexts, hasLength(1));
        expect(
          contexts.single['label'],
          index == 0 ? 'meadow vector studio' : 'Meadow Vector',
        );
        return answer('Recalled.', []);
      });
    }
    final output = Platform.environment['SCOPED_NOVEL_OUT'];
    if (output != null) {
      File('$output/personal.json').writeAsStringSync(jsonEncode(audit));
    }
  });
}

Json _firstUser(List<Json> wire) => jsonDecode(
  wire.firstWhere(
        (row) =>
            row['role'] == 'user' && (row['content'] as String).startsWith('{'),
      )['content']
      as String,
) as Json;
