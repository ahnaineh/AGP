import 'dart:convert';
import 'dart:io';

import 'package:agp/ui/duo/duo_loader.dart';
import 'package:agp/desktop_agent_actions.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse, planningSource;

http.Response reply(
  String text, {
  List<String> cites = const [],
  Map<String, Object?>? presentation,
}) => openAiResponse(
  message(
    jsonEncode({
      'answer': text,
      'citations': cites,
      'presentation': ?presentation,
    }),
  ),
);

http.Response readSource(String id) =>
    openAiResponse(call('agp_read_source', {'source_id': id}, 'read'));

SourceInput source(String id, {int revision = 1, String? meeting}) =>
    SourceInput(
      eventId: '$id-$revision',
      sourceId: id,
      revision: revision,
      kind: SourceKind.transcript,
      finalized: true,
      content: revision == 1
          ? 'The red shuttle leaves at nine.'
          : 'The blue shuttle leaves at ten.',
      recordedAt: DateTime.utc(2031),
      ingestedAt: DateTime.utc(2031),
      meetingId: meeting,
      reason: revision == 1 ? null : 'Correction',
    );

void main() {
  late Directory dir;
  late DesktopController c;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-evidence-');
    c = await DesktopController.open(dir);
    // These tests let the assistant write without the approval card.
    await c.agentActions.setMode(AgentActionMode.auto);
    c.configure(offlineProvider());
  });
  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });
  Future<void> reopen() async {
    await c.close();
    c = await DesktopController.open(dir);
    c.configure(offlineProvider());
  }

  for (final change in ['excluded', 'corrected']) {
    test(
      'transport rejects a source $change after the agent checkpoint',
      () async {
        await c.memory.ingest(source('shuttle'));
        var admissions = 0;
        c.beforeProviderDispatch = () async {
          if (++admissions != 2) return;
          if (change == 'excluded') {
            await c.memory.excludeSource('shuttle', operationId: 'exclude');
          } else {
            await c.memory.ingest(source('shuttle', revision: 2));
          }
        };
        final requests = <String>[];
        await c.ask(
          'Check the schedule',
          client: MockClient((r) async {
            requests.add(r.body);
            return requests.length == 1
                ? readSource('shuttle')
                : reply('At nine.');
          }),
        );
        expect(admissions, 2);
        expect(requests, hasLength(1));
        expect(c.turns.single.status, RunStatus.failed);
        expect(
          c.turns.single.reason,
          change == 'excluded' ? 'evidence_withdrawn' : 'stale_context_retry',
        );
      },
    );
  }

  for (final kind in ['transcript', 'personal', 'note']) {
    test('uncited $kind text stays out of history after restart', () async {
      await c.seedSynthetic();
      c.setPersonalMemoryEnabled(true);
      c.personalMemory.save(statement: 'I travel by bus.');
      c.notes.addUser(c.meetings.single.id, 'note-1', 'Reserve the projector.');
      var n = 0;
      const paraphrase = 'The arrangement is confirmed for the group.';
      await c.ask(
        'Look up my arrangement',
        client: MockClient((_) async {
          if (++n == 2) return reply(paraphrase);
          return switch (kind) {
            'transcript' => readSource(planningSource),
            'note' => openAiResponse(
              call('agp_user_notes', {
                'meeting_id': c.meetings.single.id,
              }, 'notes'),
            ),
            _ => openAiResponse(
              call('agp_personal_search', {'query': 'travel'}, 'search'),
            ),
          };
        }),
      );
      expect(c.turns.single.status, RunStatus.succeeded);
      if (kind == 'transcript') {
        await c.memory.deleteSource(planningSource, operationId: 'removed');
      }
      await reopen();
      String? outgoing;
      await c.ask(
        'Any update?',
        client: MockClient((r) async {
          outgoing = r.body;
          return reply('Checking.');
        }),
      );
      expect(c.turns.last.status, RunStatus.succeeded);
      expect(outgoing, isNotNull);
      expect(outgoing, isNot(contains(paraphrase)));
    });
  }

  test(
    'excluding source before note addition leaves no durable note',
    () async {
      await c.seedSynthetic();
      final meeting = c.meetings.single.id;
      var n = 0;
      await c.ask(
        'Save a note from this transcript',
        client: MockClient((_) async {
          if (++n == 1) return readSource(planningSource);
          await c.memory.excludeSource(planningSource, operationId: 'removed');
          return openAiResponse(
            call('agp_note_add', {
              'meeting_id': meeting,
              'text': 'Book the telescope room.',
              'cite': 'S1',
            }, 'note'),
          );
        }),
      );
      expect(n, 2);
      expect(c.turns.single.status, RunStatus.failed);
      await reopen();
      expect(c.notes.list(meeting), isEmpty);
    },
  );

  test(
    'forget revokes the citation and drops earlier provider context',
    () async {
      c.setPersonalMemoryEnabled(true);
      const statement = 'I travel by cable car.';
      final item = c.personalMemory.save(statement: statement);
      final requests = <String>[];
      await c.ask(
        'Forget my saved travel preference.',
        client: MockClient((r) async {
          requests.add(r.body);
          return switch (requests.length) {
            1 => openAiResponse(
              call('agp_personal_search', {'query': 'travel'}, 'search'),
            ),
            2 => openAiResponse(
              call('agp_personal_forget', {'id': item.id}, 'forget'),
            ),
            3 => reply('Obsolete citation.', cites: ['P1']),
            _ => reply('Forgotten.'),
          };
        }),
      );
      expect(requests[1], contains(statement));
      expect(requests.skip(2), everyElement(isNot(contains(statement))));
      expect(c.personalMemory.entry(item.id), isNull);
      expect(c.turns.single.answer?['text'], 'Forgotten.');
      expect(c.turns.single.answer?['personalEvidence'], isNull);
    },
  );

  test(
    'an unrelated source write permits the next investigation dispatch',
    () async {
      await c.seedSynthetic();
      var n = 0;
      await c.ask(
        'Read the planning transcript',
        client: MockClient((r) async {
          if (++n == 1) {
            await c.memory.ingest(source('unrelated'));
            return readSource(planningSource);
          }
          return reply('Jon will book the room.', cites: ['S1']);
        }),
      );
      expect(n, 2);
      expect(c.turns.single.answer?['evidence'], hasLength(1));
    },
  );

  test(
    'unrelated archive writes also permit conversation compaction',
    () async {
      await c.seedSynthetic();
      var summaries = 0;
      final client = MockClient((r) async {
        if (r.body.contains('Write a short continuation note')) {
          await c.memory.ingest(source('unrelated-${++summaries}'));
          return openAiResponse(
            message('Earlier questions discussed the schedule.'),
          );
        }
        return reply('Schedule confirmed.');
      });
      for (var i = 0; i < 20 && summaries == 0; i++) {
        await c.ask('Schedule question $i', client: client);
        expect(
          c.turns.last.status,
          RunStatus.succeeded,
          reason: c.turns.last.reason,
        );
      }
      expect(summaries, greaterThan(0));
    },
  );

  for (final change in ['corrected', 'withdrawn', 'policy', 'none']) {
    test(
      'publication classifies released evidence under the fence ($change)',
      () async {
        await c.memory.ingest(source('shuttle'));
        c.setPersonalMemoryEnabled(true);
        var n = 0;
        Future<void>? mutation;
        // Saving a preference notifies observers after agent release and before
        // desktop publication. Queue the archive change in precisely that gap.
        c.addListener(() {
          if (n != 3 || mutation != null) return;
          mutation = switch (change) {
            'corrected' => c.memory.ingest(source('shuttle', revision: 2)),
            'withdrawn' => c.memory.deleteSource(
              'shuttle',
              operationId: 'delete',
            ),
            'policy' => c.memory.setPolicyVersion(1, 2),
            _ => Future<void>.value(),
          };
        });
        await c.ask(
          'Check the shuttle',
          client: MockClient((_) async {
            return switch (++n) {
              1 => readSource('shuttle'),
              2 => openAiResponse(
                call('agp_personal_save', {
                  'statement': 'I prefer brief replies.',
                }, 'save'),
              ),
              _ => reply(
                'The shuttle leaves at nine.',
                cites: change == 'withdrawn' ? [] : ['S1'],
                presentation: {
                  'kind': 'table',
                  'rows': [
                    {'cite': 'S1', 'quote': 'red shuttle'},
                    {'cite': 'S1', 'quote': 'at nine'},
                  ],
                },
              ),
            };
          }),
        );
        expect(mutation, isNotNull);
        await mutation;
        final turn = c.turns.single;
        if (change == 'withdrawn' || change == 'policy') {
          expect(turn.status, RunStatus.failed);
          expect(turn.encodedAnswer, isEmpty);
        } else {
          expect(turn.status, RunStatus.succeeded);
          final ref = (turn.answer!['evidence'] as List).single as Map;
          expect(ref['historical'] == true, change == 'corrected');
          expect(turn.presentation != null, change == 'none');
        }
      },
    );
  }

  testWidgets('note citations display the matched revision’s stored author', (
    tester,
  ) async {
    late String meetingId;
    const userText = 'Reserve the projector.';
    const duoText = 'Confirm the attendees.';
    late List<NoteCitation> citations;
    await tester.runAsync(() async {
      await c.seedSynthetic();
      meetingId = c.meetings.single.id;
      c.notes.addUser(meetingId, 'user-note', userText);
      final duoLink = c.notes.applyCorrection(
        runId: 'legacy-chat',
        meetingId: meetingId,
        text: duoText,
      );
      final user = c.notes.readNote((
        meetingId: meetingId,
        noteId: 'user-note',
      ))!;
      final duo = c.notes.readNote(duoLink)!;
      citations = [
        for (final note in [user, duo])
          NoteCitation(
            meetingId: note.meetingId,
            noteId: note.id,
            revision: note.revision,
            author: 'user',
          ),
      ];
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAgpThemeData(
          tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Open sources'),
              onPressed: () async {
                final selected = await showReplySources(
                  context,
                  controller: c,
                  evidence: const [],
                  notes: citations,
                );
                if (context.mounted && selected is NoteCitation) {
                  await showSavedNoteEvidence(context, c.notes, selected);
                }
              },
            ),
          ),
        ),
      ),
    );
    // The sheet reads the archive with real I/O and shows a looping loader
    // until it finishes, so give that work real time before settling.
    Future<void> openSources() async {
      await tester.tap(find.text('Open sources'));
      await tester.pump();
      for (
        var i = 0;
        i < 300 && find.byType(DuoLoader).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await openSources();
    expect(find.text('User note 1'), findsOneWidget);
    await tester.tap(find.text('Duo note 2'));
    await tester.pumpAndSettle();
    expect(find.text('Duo note citation'), findsOneWidget);
    expect(find.text(duoText), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await openSources();
    await tester.tap(find.text('User note 1'));
    await tester.pumpAndSettle();
    expect(find.text('User note citation'), findsOneWidget);
    expect(find.text(userText), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    c.notes.edit(meetingId, citations.last.noteId, 'A different revision.');
    await openSources();
    await tester.tap(find.text('Meeting note 2'));
    await tester.pumpAndSettle();
    expect(find.text('Meeting note citation'), findsOneWidget);
    expect(
      find.text('The note was edited. The cited revision is unavailable.'),
      findsOneWidget,
    );
    expect(find.text('A different revision.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('saved personal evidence cannot resolve to a later edit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      c.setPersonalMemoryEnabled(true);
      final entry = c.personalMemory.save(statement: 'I travel by bus.');
      c.personalMemory.save(statement: 'I travel by tram on weekends.');
      var n = 0;
      await c.ask(
        'How do I travel?',
        client: MockClient(
          (_) async => ++n == 1
              ? openAiResponse(
                  call('agp_personal_search', {'query': 'travel'}, 'p'),
                )
              : reply('By bus, and by tram on weekends.', cites: ['P1', 'P2']),
        ),
      );
      expect(c.turns.single.status, RunStatus.succeeded);
      c.personalMemory.edit(entry.id, statement: 'I travel by ferry.');
      await reopen();
    });
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preference evidence'));
    await tester.pumpAndSettle();
    expect(find.text('From personal memory'), findsOneWidget);
    expect(find.text('I travel by tram on weekends.'), findsOneWidget);
    expect(find.text('I travel by ferry.'), findsNothing);
    expect(find.textContaining('unavailable'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
