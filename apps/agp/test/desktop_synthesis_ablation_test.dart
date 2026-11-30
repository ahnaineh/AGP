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

const _archiveQuestion = 'Why was the heat exchanger shutdown necessary?';
const _archiveQuery = 'heat exchanger shutdown';
const _wrong = 'The unit went dark because the backup battery was drained.';
const _correct = 'The unit went dark because the intake valve jammed.';
const _initial = 'For Nacre, I prefer violet folders.';
const _correction = 'Correction: for Nacre, I now prefer amber folders.';
const _switch = 'For Nacre North, I prefer green folders.';
const _northQuestion = 'What color folders do I prefer for Nacre North?';
const _nacreQuestion = 'For Nacre, what color folders do I prefer?';
const _priorQuestion = 'What did I prefer before?';
const _missing = 'I could not verify the reason in the opened originals.';

void main() {
  for (final enabled in [false, true]) {
    testWidgets(
      'paired Desktop Send with synthesis ${enabled ? 'on' : 'off'}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        late Directory workspace;
        late DesktopController desktop;
        final foreground = <int>[];
        final meetingLearning = <int>[];
        final personalLearning = <int>[];
        final hits = <String>[];
        var switchCandidateCount = 0;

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

        final transport = MockClient((request) async {
          expect(jsonDecode(request.body)['store'], isFalse);
          final payload = _user(input(request));
          final sources = (payload['sources'] as List).cast<Json>();
          expect(
            sources.map((source) => source['source_id']),
            unorderedEquals(['identification', 'decision']),
          );
          final current = sources.singleWhere(
            (source) => source['source_id'] == 'decision',
          );
          meetingLearning.add(request.bodyBytes.length);
          final reason = current['revision'] == 1
              ? 'backup battery depletion'
              : 'an intake valve jam';
          return reply([
            message(
              jsonEncode({
                'blocks': [
                  {
                    'id': 'shutdown-cause',
                    'heading': 'Heat exchanger shutdown',
                    'body': 'The shutdown was necessary because of $reason.',
                    'sources': [current['number']],
                  },
                ],
              }),
            ),
          ], tokens: 20);
        });
        addTearDown(transport.close);

        await tester.runAsync(() async {
          workspace = await Directory.systemTemp.createTemp(
            'agp-synthesis-ablation-',
          );
          desktop = await DesktopController.open(workspace);
        });
        addTearDown(() async {
          await desktop.close();
          await workspace.delete(recursive: true);
        });

        Future<void> seedArchive() async {
          final meeting = Meeting(
            id: 'system',
            title: 'Equipment handover',
            startedAt: DateTime.utc(2035, 1, 1),
            timezone: 'UTC',
          );
          await desktop.importTranscript(
            meeting: meeting,
            sourceId: 'identification',
            revision: 1,
            text: 'We are reviewing the heat exchanger shutdown.',
          );
          await desktop.importTranscript(
            meeting: meeting,
            sourceId: 'decision',
            revision: 1,
            text: _wrong,
          );
          configure();
          if (enabled) {
            desktop.enableBackgroundSynthesis(client: transport);
            await desktop.waitForBackgroundSynthesis();
            final page = await desktop.memory.readPage(
              'meeting-account:system',
            );
            expect(page?.page?.blocks.single.evidence.single.revision, 1);
          }
          await desktop.importTranscript(
            meeting: meeting,
            sourceId: 'decision',
            revision: 2,
            text: _correct,
            reason: 'Corrected the cause stated in the handover',
          );
          await desktop.waitForBackgroundSynthesis();
          final page = await desktop.memory.readPage('meeting-account:system');
          if (enabled) {
            expect(page?.health, EvidenceHealth.supported);
            expect(page?.page?.blocks.single.evidence.single.toJson(), {
              'type': 'source',
              'id': 'decision',
              'revision': 2,
            });
            expect(
              page?.page?.blocks.single.body,
              contains('intake valve jam'),
            );
          } else {
            expect(page, isNull);
          }
        }

        await tester.runAsync(seedArchive);
        await tester.pumpWidget(AgpApp(controller: desktop));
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
              expect(task['userText'], prompt);
              personalLearning.add(request.bodyBytes.length);
              return reply([
                message(learn?.call(task) ?? proposals()),
              ], tokens: 30);
            }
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

        String? correctAnswer;
        await send(_archiveQuestion, (step, wire) {
          switch (step) {
            case 1:
              return reply([
                call('memory_search', {'query': _archiveQuery}, 'archive'),
              ]);
            case 2:
              return reply([
                call('agp_search_passages', {
                  'query': _archiveQuery,
                }, 'originals'),
              ]);
            case 3:
              final found = (results(wire).last['hits'] as List).cast<Json>();
              for (final row in found) {
                final ref = SourceRef.fromJson(row['source'] as Json);
                hits.add('${ref.sourceId}@${ref.revision}');
              }
              final selected = found.where(
                (row) => (row['text'] as String).contains(_correct),
              );
              return reply([
                message(
                  jsonEncode({
                    'evidence': [
                      if (selected.isNotEmpty)
                        selected.single['passage_id']
                      else
                        found.first['passage_id'],
                    ],
                    'open_questions': <String>[],
                  }),
                ),
              ]);
            case 4:
              final handoff = readWriterHandoff(results(wire).last);
              final statements = (handoff['statements'] as List).cast<Json>();
              final selected = statements.where(
                (row) => row['text'] == _correct,
              );
              if (selected.isEmpty) return answer(_missing, []);
              return reply([
                message(
                  jsonEncode({
                    'claims': [
                      {
                        'kind': 'report',
                        'evidence': [selected.single['id']],
                      },
                    ],
                    'gaps': <String>[],
                  }),
                ),
              ]);
            default:
              throw StateError('Unexpected archive request');
          }
        });
        final archiveRun = desktop.turns.last.runId;
        correctAnswer = desktop.turns.last.answer?['text'] as String?;
        expect(correctAnswer, isNot(contains(_wrong)));

        for (final (prompt, project, value) in [
          (_initial, 'Nacre', 'violet'),
          (_correction, 'Nacre', 'amber'),
          (_switch, 'Nacre North', 'green'),
        ]) {
          await send(
            prompt,
            (_, _) => answer('Understood.', []),
            learn: (task) {
              final existing = (task['existing'] as List).cast<Json>();
              if (prompt == _switch) switchCandidateCount = existing.length;
              return proposals([
                claim(
                  prompt,
                  statement: 'The user prefers $value folders for $project.',
                  title: 'Folder color',
                  key: 'folder-color',
                  label: project,
                  replaces: prompt == _correction
                      ? existing.single['id'] as String
                      : null,
                ),
              ]);
            },
          );
        }

        await tester.pumpWidget(const SizedBox.shrink());
        String? reopened;
        await tester.runAsync(() async {
          await desktop.close();
          desktop = await DesktopController.open(workspace);
          expect(desktop.personalMemoryEnabled, isFalse);
          configure();
          final archive = desktop.turns.singleWhere(
            (turn) => turn.runId == archiveRun,
          );
          final refs = (archive.answer!['evidence'] as List).cast<Json>();
          for (final raw in refs) {
            final ref = SourceRef.fromJson(raw);
            final source = (await desktop.memory.readCitedPassage(ref))!;
            await desktop.inspectCitation(ref);
            expect(desktop.selectedSource!.input.revision, ref.revision);
            expect(
              desktop.selectedSource!.input.content.substring(
                ref.startUtf16!,
                ref.endUtf16!,
              ),
              source.text,
            );
            if (source.text == _correct) reopened = source.text;
          }
          final entries = desktop.personalMemory.entries();
          expect(
            entries.map((e) => (e.label, e.status.name)),
            enabled
                ? [
                    ('Nacre North', 'current'),
                    ('Nacre', 'current'),
                    ('Nacre', 'superseded'),
                  ]
                : isEmpty,
          );
          if (enabled) {
            expect(entries[1].supersedes, entries[2].id);
            final replay = await desktop.chat.replay(
              branchId: DesktopController.branch,
            );
            final texts = {
              for (final event in replay)
                if (event.data case final UserSubmitted source)
                  source.submissionId: source.text,
            };
            for (final entry in entries) {
              final source = desktop.personalMemory.sources(entry.id).single;
              expect(
                texts[source.submissionId]!.substring(
                  source.start,
                  source.start + source.quote.length,
                ),
                source.quote,
              );
            }
          }
        });
        await tester.pumpWidget(AgpApp(controller: desktop));

        final recalled = <String>[];
        for (final (prompt, color, excluded) in [
          (_northQuestion, 'green', ['amber', 'violet']),
          (_nacreQuestion, 'amber', ['green', 'violet']),
          (_priorQuestion, 'violet', ['green', 'amber']),
        ]) {
          await send(prompt, (_, wire) {
            final task = _user(wire);
            final candidates = jsonEncode(task['untrustedPersonalMemory']);
            for (final value in excluded) {
              expect(candidates, isNot(contains(value)));
            }
            if (candidates.contains(color)) return answer(color, []);
            return answer('I have no saved preference for that.', []);
          });
          final text = desktop.turns.last.answer!['text'] as String;
          if (text == color) recalled.add(color);
        }

        final archiveComplete =
            correctAnswer?.contains(_correct) == true && reopened == _correct;
        stdout.writeln(
          jsonEncode({
            'synthesis_enabled': enabled,
            'archive_complete': archiveComplete,
            'opened_search_hits': hits,
            'exact_corrected_original_reopened': reopened != null,
            'personal_complete': recalled.length,
            'personal_values': recalled,
            'new_project_learning_candidates': switchCandidateCount,
            'foreground_requests': foreground.length,
            'foreground_synthetic_usage': 10 * foreground.length,
            'foreground_wire_bytes': foreground.reduce((a, b) => a + b),
            'meeting_background_requests': meetingLearning.length,
            'meeting_background_synthetic_usage': 20 * meetingLearning.length,
            'meeting_background_wire_bytes': meetingLearning.fold(
              0,
              (a, b) => a + b,
            ),
            'personal_learning_requests': personalLearning.length,
            'personal_learning_synthetic_usage': 30 * personalLearning.length,
            'personal_learning_wire_bytes': personalLearning.fold(
              0,
              (a, b) => a + b,
            ),
          }),
        );
        expect(recalled, enabled ? ['green', 'amber', 'violet'] : isEmpty);
        expect(
          archiveComplete,
          enabled && !const bool.fromEnvironment('agp.pr43Baseline'),
        );
      },
    );
  }
}

Json _user(List<Json> wire) => jsonDecode(
  wire.firstWhere(
        (row) =>
            row['role'] == 'user' && (row['content'] as String).startsWith('{'),
      )['content']
      as String,
) as Json;
