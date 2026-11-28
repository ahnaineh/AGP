import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/main.dart';
import 'package:agp/transcript_limits.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';

Map<String, Object?> call(String name, Map<String, Object?> args, String id) =>
    {
      'type': 'function_call',
      'status': 'completed',
      'name': name,
      'call_id': id,
      'arguments': jsonEncode(args),
    };
Map<String, Object?> message(String text) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {'type': 'output_text', 'text': text},
  ],
};
const answer =
    '{"text":"The room booking is assigned to Jon; invitations are undecided.","evidence":[{"id":"synthetic-planning-transcript","revision":1}]}';
const planningSource = 'synthetic-planning-transcript';

http.Response openAiResponse(Map<String, Object?> item) => http.Response(
  jsonEncode({
    'model': 'explicit-model-id',
    'status': 'completed',
    'usage': {'input_tokens': 3000, 'output_tokens': 140},
    'output': [item],
  }),
  200,
);

SessionProvider offlineProvider() => SessionProvider(
  LiveProvider.openai,
  'explicit-model-id',
  'OFFLINE-ONLY-SECRET',
);

void main() {
  late Directory dir;
  late DesktopController c;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-desktop-test-');
    c = await DesktopController.open(dir);
  });
  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });

  test('transcript edit preserves attribution and historic citations, delete fences stale revisions', () async {
    final start = DateTime.utc(2032, 8, 12);
    final meeting = Meeting(
      id: 'meeting-time',
      title: 'Timing',
      startedAt: start,
      timezone: 'UTC',
    );
    final source = SourceInput(
      eventId: 'original-speech-event',
      sourceId: 'asr/meeting-time/microphone/initial/batch/mono/0',
      revision: 1,
      kind: SourceKind.transcript,
      content: 'We will meet on Monday.',
      recordedAt: start.add(const Duration(seconds: 4)),
      ingestedAt: start.add(const Duration(minutes: 10)),
      finalized: true,
      meetingId: meeting.id,
      speakerLabel: 'Speaker 1',
      speakerPersonId: 'user-confirmed-name',
      attribution: 'user_confirmed',
      startMs: 4000,
      endMs: 7200,
    );
    await c.memory.ingestMeetingSource(meeting, source);
    await c.selectMeeting(meeting);
    final citation = SourceRef(
      sourceId: source.sourceId,
      revision: 1,
      startUtf16: 0,
      endUtf16: source.content.length,
    );
    await c.changeTranscript(
      source,
      text: 'We will meet on Tuesday.',
      reason: 'Correct the day.',
    );
    final corrected = c.selectedSource!.input;
    expect(
      corrected.toJson(),
      containsPair('speaker_person_id', 'user-confirmed-name'),
    );
    expect(corrected.recordedAt, source.recordedAt);
    expect(corrected.startMs, source.startMs);
    expect(corrected.endMs, source.endMs);
    expect(corrected.revision, 2);
    final prior = await readSavedExcerpt(c.memory, citation);
    expect(prior.excerpt.text, source.content);
    expect(prior.newerRevision, isTrue);
    await expectLater(c.changeTranscript(source), throwsArgumentError);
    await c.changeTranscript(corrected);
    expect(c.sources, isEmpty);
    await expectLater(readSavedExcerpt(c.memory, citation), throwsStateError);
    expect(await c.memory.readSource(source.sourceId, revision: 1), isNull);
  });

  testWidgets('edit, delete text, and delete meeting through Meetings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final start = DateTime.utc(2032, 8, 12);
    final meeting = Meeting(
      id: 'segment-ui',
      title: 'Segment review',
      startedAt: start,
      timezone: 'UTC',
    );
    final source = SourceInput(
      eventId: 'segment-ui-ingested',
      sourceId: 'asr/segment-ui/microphone/initial/batch/mono/1-0',
      revision: 1,
      kind: SourceKind.transcript,
      content: 'We will meet on Monday.',
      recordedAt: start,
      ingestedAt: start,
      meetingId: meeting.id,
      finalized: true,
      startMs: 4000,
      endMs: 7200,
      speakerLabel: 'Speaker 1',
      attribution: 'provider_attributed',
    );
    final ref = SourceRef(
      sourceId: source.sourceId,
      revision: 1,
      startUtf16: 0,
      endUtf16: source.content.length,
    );
    await tester.runAsync(() async {
      await c.seedSynthetic();
      await c.memory.ingestMeetingSource(meeting, source);
      await c.refresh();
      await c.selectMeeting(meeting);
      c.notes.addAssistant(
        meeting.id,
        'fixture-answer',
        'An anchored assistant note',
        passage: ref,
        passageMs: 4000,
      );
    });
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.tap(find.text('Meetings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Speaker 1'), findsOneWidget);
    expect(find.text('4.0–7.2 s'), findsOneWidget);
    await tester.runAsync(() => tester.tap(find.text('Edit text')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Transcript text'),
      'We will meet on Tuesday.',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Correction reason'),
      'Correct the day.',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save revision'),
          )
          .onPressed,
      isNotNull,
    );
    Future<void> commit(Finder button, bool Function() finished) async {
      await tester.runAsync(() async {
        await tester.tap(button);
        final limit = DateTime.now().add(const Duration(seconds: 5));
        while (!finished() && DateTime.now().isBefore(limit)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(finished(), isTrue);
      await tester.pumpAndSettle();
    }

    await commit(
      find.text('Save revision'),
      () => c.selectedSource?.input.revision == 2,
    );
    expect(c.selectedSource!.input.startMs, source.startMs);
    expect(c.selectedSource!.input.endMs, source.endMs);
    expect(find.text('We will meet on Tuesday.'), findsOneWidget);
    await tester.runAsync(() => tester.tap(find.text('Delete text')));
    await tester.pumpAndSettle();
    await commit(
      find.widgetWithText(FilledButton, 'Delete text'),
      () => c.sources.isEmpty,
    );
    await tester.runAsync(() async {
      await expectLater(readSavedExcerpt(c.memory, ref), throwsStateError);
      expect(c.notes.list(meeting.id), hasLength(1));
    });
    await tester.runAsync(() => tester.tap(find.text('Delete meeting')));
    await tester.pumpAndSettle();
    await commit(
      find.widgetWithText(FilledButton, 'Delete meeting'),
      () => c.deletedMeetings.contains(meeting.id) && !c.deletingMeeting,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.meetings.single.id, 'synthetic-planning');
      expect(c.notes.list(meeting.id), isEmpty);
      await expectLater(
        c.memory.ingestMeetingSource(meeting, source),
        throwsA(isA<MemoryException>()),
      );
      await expectLater(
        c.memory.commitCaptureWindow(
          meeting: meeting,
          decoder: 'fixture',
          windowId: 'late-window',
          fingerprint: 'late-fingerprint',
          segments: [],
        ),
        throwsA(isA<MemoryException>()),
      );
    });
  });

  testWidgets(
    'Stop replaces Send in place and returns to Send after cancellation',
    (tester) async {
      c.configure(offlineProvider());
      await tester.pumpWidget(AgpApp(controller: c));
      final slot = find.byKey(const ValueKey('composer-send-stop'));
      final sendRect = tester.getRect(slot);
      late Completer<http.Response> response;
      late Future<void> pending;
      await tester.runAsync(() async {
        final entered = Completer<void>();
        response = Completer<http.Response>();
        final client = MockClient((_) {
          entered.complete();
          return response.future;
        });
        addTearDown(client.close);
        pending = c.ask('A question to stop', client: client);
        await entered.future.timeout(const Duration(seconds: 5));
      });
      await tester.pump();
      expect(
        find.descendant(of: slot, matching: find.text('Stop')),
        findsOneWidget,
      );
      expect(tester.getRect(slot), sendRect);
      await tester.runAsync(() async {
        await tester.tap(slot);
        await pending.timeout(const Duration(seconds: 5));
        response.complete(http.Response('{}', 200));
      });
      await tester.pumpAndSettle();
      expect(c.turns.single.status, RunStatus.cancelled);
      expect(find.text('Answer cancelled.'), findsOneWidget);
      expect(find.text('Use question again'), findsNothing);
      expect(
        find.descendant(of: slot, matching: find.text('Send')),
        findsOneWidget,
      );
      expect(tester.getRect(slot), sendRect);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'a capture has a stable meeting before any speech and survives reopen',
    () async {
      final time = DateTime.utc(2032, 6, 21, 14, 40);
      final id = 'capture-${time.microsecondsSinceEpoch}-aa';
      c.notes.startCapture(id, time);
      c.captureTimelineChanged();
      for (var attempt = 0; c.meetings.isEmpty && attempt < 200; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(c.meetings.single.id, id);
      expect(c.notes.captures.single.open, isTrue);
      expect(await c.memory.listSources(meetingId: id), isEmpty);
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.meetings.single.id, id);
      expect(c.meetings.single.startedAt, time);
      expect(c.notes.captures.single.open, isFalse);
    },
  );

  testWidgets(
    'conversation loads earlier pages and retains its viewport across navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      c.turns = [
        for (var i = 1; i <= 85; i++)
          SavedTurn('buffer-$i', 'History question $i')
            ..status = RunStatus.cancelled,
      ];
      c.timeline = [...c.turns];
      await tester.pumpWidget(AgpApp(controller: c));
      final chat = find.byKey(const PageStorageKey('conversation'));
      ListView list() => tester.widget<ListView>(chat);
      expect(find.text('Questions'), findsNothing);
      expect(find.text('History question 85'), findsOneWidget);
      expect(list().controller!.offset, 0);
      expect(list().childrenDelegate.estimatedChildCount, 41);
      await tester.scrollUntilVisible(
        find.text('History question 35'),
        300,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable && widget.controller == list().controller,
        ),
        maxScrolls: 60,
      );
      final offset = list().controller!.offset;
      expect(offset, greaterThan(0));
      expect(
        list().childrenDelegate.estimatedChildCount,
        greaterThanOrEqualTo(80),
      );
      await tester.tap(find.text('Meetings'));
      await tester.pumpAndSettle();
      final newTurn = SavedTurn('buffer-86', 'History question 86')
        ..status = RunStatus.cancelled;
      c.turns.add(newTurn);
      c.timeline.add(newTurn);
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(list().controller!.offset, closeTo(offset, 0.01));
      await tester.tap(find.text('Latest'));
      await tester.pumpAndSettle();
      expect(list().controller!.offset, 0);
      expect(find.text('History question 86'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final provider in [LiveProvider.openai, LiveProvider.gemini]) {
    test(
      'offline ${provider.name}: desktop follow-up after reopen retrieves fresh citations',
      () async {
        await c.seedSynthetic();
        c.configure(
          SessionProvider(provider, 'explicit-model-id', 'OFFLINE-ONLY-SECRET'),
        );
        const originalQuestion =
            '  What was approved and what remains undecided?\n'
            'Identify who owns the booking and preserve any qualifiers. 🎙️  ';
        const followUp = 'And who owns it?';
        const focus = 'Read the original planning evidence.';
        const childDraft =
            'The room booking is assigned to Jon; invitations are undecided.';
        const referents = ['observatory room booking'];
        late Map<String, dynamic> passage;
        late String investigationId;
        late String resumePassage;
        late String releasedPriorAnswer;
        var requests = 0;
        Future<http.Response> respond(http.Request request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final n = requests++ % 5;
          if (provider == LiveProvider.openai) {
            expect(body['model'], 'explicit-model-id');
            expect(body.containsKey('reasoning'), false);
            expect(
              request.headers['authorization'],
              'Bearer OFFLINE-ONLY-SECRET',
            );
          } else {
            expect(
              request.url.path.endsWith('/explicit-model-id:generateContent'),
              true,
            );
            expect(request.headers['x-goog-api-key'], 'OFFLINE-ONLY-SECRET');
          }
          final tools = body['tools'] as List<dynamic>? ?? [];
          String userText() => provider == LiveProvider.openai
              ? (body['input'] as List).last['content'] as String
              : (body['contents'] as List).last['parts'][0]['text'] as String;
          Map<String, dynamic> lastToolOutput() =>
              (provider == LiveProvider.openai
                      ? jsonDecode(
                          (body['input'] as List).lastWhere(
                            (item) => item['type'] == 'function_call_output',
                          )['output'] as String,
                        )
                      : (body['contents'] as List)
                            .expand((item) => item['parts'] as List)
                            .lastWhere((part) => part['functionResponse'] != null)
                            ['functionResponse']['response']['output'])
                  as Map<String, dynamic>;
          if (requests == 1) {
            final context = jsonDecode(userText()) as Map;
            expect(context['currentQuestion'], originalQuestion);
            expect(
              context['untrustedNotebookOrientation'],
              isA<Map<String, dynamic>>(),
            );
          }
          if (requests == 6) {
            final context = jsonDecode(userText()) as Map;
            expect(context['currentQuestion'], followUp);
            final prior =
                (context['untrustedPriorTurns'] as List).single as Map;
            expect(prior['question'], originalQuestion);
            expect(prior['status'], 'succeeded');
            expect(prior['answer'], releasedPriorAnswer);
            expect(context['untrustedAvailableInvestigations'], [
              {
                'investigation_id': investigationId,
                'prior_turn': prior['sequence'],
              },
            ]);
            expect(
              request.body,
              isNot(contains('SYNTHETIC EXPLORATION FIXTURE')),
            );
            expect(request.body, isNot(contains(planningSource)));
          }
          final declarations = tools.isEmpty || provider == LiveProvider.openai
              ? tools
              : (tools.single as Map<String, dynamic>)['functionDeclarations']
                    as List<dynamic>;
          expect(
            declarations.cast<Map<String, dynamic>>().map(
              (tool) => tool['name'],
            ),
            n == 4
                ? <String>[]
                : n == 0
                ? ['memory_search']
                : [
                    'agp_search_passages',
                    if (n > 1) 'agp_search_later_passages',
                    'agp_expand_passage',
                    'agp_find_sources',
                    'agp_find_pages',
                    'agp_read_page',
                  ],
          );
          if (n == 1) {
            final task = jsonDecode(userText()) as Map;
            expect(
              task['originalQuestion'],
              requests > 5 ? followUp : originalQuestion,
            );
            expect(task['investigationQuery'], focus);
            final notebook = task['untrustedNotebook'] as Map;
            expect(
              notebook['recent_synthesis_job_gaps'],
              containsPair('pending', 1),
            );
            if (requests > 5) {
              expect(task['untrustedFollowUpReferents'], referents);
              final hints = task['untrustedInvestigationHints'] as Map;
              final checked = (hints['checked_passages'] as List).first as Map;
              expect(checked['source'], passage['source']);
              resumePassage = checked['passage_id'] as String;
              expect(hints['open_questions'], ['decision_status']);
              expect(request.body, isNot(contains(childDraft)));
              expect(request.body, isNot(contains('Original excerpt:')));
            }
          }
          if (n == 3) {
            passage = lastToolOutput();
            expect(passage['text'], contains('observatory'));
            expect(passage['source'], {
              'type': 'source',
              'id': planningSource,
              'revision': 1,
              'start_utf16': passage['start_utf16'],
              'end_utf16': passage['end_utf16'],
            });
          }
          String citePassage() {
            if (n == 3) {
              return jsonEncode({
                'text': childDraft,
                'evidence': [passage['source']],
                'open_questions': ['decision_status'],
              });
            }
            final handoff = readWriterHandoff(lastToolOutput());
            final offers = (handoff['statements'] as List<dynamic>)
                .cast<Map<String, dynamic>>();
            final ids = [
              for (final quote in [
                'Jon: I will book the telescope room by Tuesday.',
                'The invitation is not approved yet.',
              ])
                offers.singleWhere((offer) => offer['text'] == quote)['id'],
            ];
            return jsonEncode({
              'claims': [
                {'kind': 'report', 'evidence': ids},
              ],
              'gaps': <String>[],
            });
          }

          if (n == 4) {
            final output = lastToolOutput();
            if (requests == 5) {
              investigationId = output['investigation_id'] as String;
            } else {
              expect(output['investigation_id'], investigationId);
            }
            expect(
              readWriterHandoff(output)['excerpts'],
              contains(equals({
                'source': passage['source'],
                'text': passage['text'],
              })),
            );
          }
          final Object item = switch (n) {
            0 => call('memory_search', {
              'query': focus,
              if (requests > 5) ...{
                'referents': referents,
                'investigation_id': investigationId,
              },
            }, 'delegate'),
            1 when requests > 5 => call('agp_expand_passage', {
              'passage_id': resumePassage,
            }, 'resume'),
            1 => call('agp_search_passages', {'query': 'observatory'}, 'find'),
            2 => call('agp_expand_passage', {
              'passage_id': (requests > 5
                  ? lastToolOutput()
                  : (lastToolOutput()['hits'] as List).first)['passage_id'],
            }, 'expand'),
            3 || 4 => message(citePassage()),
            _ => throw StateError('Unexpected extra request'),
          };
          if (provider == LiveProvider.openai) {
            return http.Response(
              jsonEncode({
                'model': 'explicit-model-id',
                'status': 'completed',
                'output': [item],
              }),
              200,
            );
          }
          final value = item as Map<String, Object?>;
          final part = value['type'] == 'function_call'
              ? {
                  'functionCall': {
                    'name': value['name'],
                    'args': jsonDecode(value['arguments']! as String),
                  },
                }
              : {'text': citePassage()};
          return http.Response(
            jsonEncode({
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

        (Object, StackTrace)? mockFailure;
        final client = MockClient((request) async {
          try {
            return await respond(request);
          } catch (error, stack) {
            mockFailure = (error, stack);
            rethrow;
          }
        });
        await c.ask(originalQuestion, client: client);
        if (mockFailure case (final error, final stack)) {
          Error.throwWithStackTrace(error, stack);
        }
        expect(
          c.turns.single.status,
          RunStatus.succeeded,
          reason: c.turns.single.reason,
        );
        expect(requests, 5);
        final saved = c.turns.single.answer!;
        releasedPriorAnswer = saved['text'] as String;
        expect(releasedPriorAnswer, contains('Jon'));
        expect(releasedPriorAnswer, isNot(contains(childDraft)));
        expect(saved['modelCalls'], 5);
        expect(saved['toolCalls'], 3);
        expect(saved['internalOperations'], 18);
        final ref = SourceRef.fromJson(
          (saved['evidence'] as List<dynamic>).single as Map<String, dynamic>,
        );
        expect(ref.toJson(), passage['source']);
        final delivered = await readSavedExcerpt(c.memory, ref);
        expect(delivered.excerpt.text, passage['text']);
        expect(delivered.newerRevision, isFalse);
        await c.close();
        c = await DesktopController.open(dir);
        expect(c.configuration, isNull);
        c.configure(
          SessionProvider(provider, 'explicit-model-id', 'OFFLINE-ONLY-SECRET'),
        );
        await c.ask(followUp, client: client);
        if (mockFailure case (final error, final stack)) {
          Error.throwWithStackTrace(error, stack);
        }
        expect(requests, 10);
        expect(
          c.turns.last.status,
          RunStatus.succeeded,
          reason: c.turns.last.reason,
        );
        expect(c.turns.last.answer!['evidence'], saved['evidence']);
        final meeting = c.meetings.single;
        await c.importTranscript(
          meeting: meeting,
          sourceId: ref.sourceId,
          revision: 2,
          text: 'SYNTHETIC correction: invitations are now approved.',
          reason: 'User correction',
        );
        expect((await c.memory.readSource(ref.sourceId))!.input.revision, 2);
        final historical = await readSavedExcerpt(c.memory, ref);
        expect(historical.excerpt.text, delivered.excerpt.text);
        expect(historical.newerRevision, isTrue);
        await c.close();
        c = await DesktopController.open(dir);
        expect(c.configuration, isNull);
        expect(c.turns.map((turn) => turn.status), [
          RunStatus.succeeded,
          RunStatus.succeeded,
        ]);
        expect(c.turns.first.answer, saved);
        expect(
          (await c.memory.findSources('invitations')).single.input.revision,
          2,
        );
        // Release the mandatory Windows byte-range lock before inspecting every
        // persisted file, including the lock file, for leaked credentials.
        await c.close();
        for (final file in dir.listSync().whereType<File>()) {
          expect(
            latin1
                .decode(file.readAsBytesSync())
                .contains('OFFLINE-ONLY-SECRET'),
            false,
            reason: 'Credential persisted in ${file.path}',
          );
        }
        client.close();
      },
    );
  }

  for (final change in [
    'corrected',
    'historical',
    'excluded',
    'purged',
    'deleted turn',
  ]) {
    test(
      'reopened follow-up revalidates prior history after $change',
      () async {
        await c.seedSynthetic();
        // A completed investigation saved by an earlier desktop session.
        final writer = await c.chat.acquireWriter('prior-desktop');
        await c.chat.submit(
          writer,
          branchId: DesktopController.branch,
          expectedVersion: (await c.chat.branchHead(DesktopController.branch))
              .version,
          submissionId: 'saved-submit',
          runId: 'saved-run',
          text: 'What was the plan?',
        );
        await c.chat.startRun(writer, 'saved-run');
        await c.chat.completeText(writer, 'saved-run', [
          jsonEncode({
            'version': 1,
            'text': 'Prior evidence-based answer',
            'provider': 'gemini',
            'model': 'prior-model',
            'modelCalls': 5,
            'toolCalls': 3,
            'sourceSequence': await c.memory.sequence,
            'evidence': [
              SourceRef(
                sourceId: planningSource,
                revision: 1,
                historical: change == 'historical' || change == 'purged',
              ).toJson(),
            ],
          }),
        ], isCancelled: () => false);
        switch (change) {
          case 'corrected' || 'historical':
            // A manual import also writes a meeting notice. Reopen the
            // controller after the simulated prior session took its writer.
            await c.close();
            c = await DesktopController.open(dir);
            await c.importTranscript(
              meeting: c.meetings.single,
              sourceId: planningSource,
              revision: 2,
              text: 'The open evening has moved to Saturday.',
              reason: 'Date correction',
            );
          case 'excluded':
            await c.memory.excludeSource(
              planningSource,
              operationId: 'exclude',
            );
          case 'purged':
            await c.memory.deleteSource(planningSource, operationId: 'purge');
          case 'deleted turn':
            await c.chat.deleteTurn(
              writer,
              branchId: DesktopController.branch,
              runId: 'saved-run',
            );
        }
        await c.close();
        c = await DesktopController.open(dir);
        expect(c.turns.length, change == 'deleted turn' ? 0 : 1);
        c.configure(offlineProvider());
        var requests = 0;
        final client = MockClient((request) async {
          requests++;
          final body = jsonDecode(request.body) as Map;
          final text = (body['input'] as List).last['content'] as String;
          final context = jsonDecode(text) as Map;
          expect(context['currentQuestion'], 'Does that still stand?');
          if (change == 'deleted turn') {
            expect(context['untrustedPriorTurns'], isNull);
          } else {
            final prior =
                (context['untrustedPriorTurns'] as List).single as Map;
            expect(prior['question'], 'What was the plan?');
            expect(prior['status'], 'succeeded');
            if (change == 'historical') {
              expect(prior['answer'], 'Prior evidence-based answer');
            } else {
              expect(prior['answerOmission'], 'unverifiedEvidence');
            }
          }
          expect(request.body, isNot(contains('prior-model')));
          expect(request.body, isNot(contains(planningSource)));
          // Even an eligible prior answer cannot authorize a final citation.
          return openAiResponse(message(answer));
        });
        addTearDown(client.close);
        await c.ask('Does that still stand?', client: client);
        expect(requests, 1);
        expect(c.turns.last.status, RunStatus.failed);
        expect(c.turns.last.reason, 'unread_evidence');
        expect(c.turns.last.encodedAnswer, isEmpty);
      },
    );
  }

  for (final blockedAttempt in [1, 2]) {
    test(
      'archive mutation before transport blocks request $blockedAttempt',
      () async {
        await c.seedSynthetic();
        c.configure(offlineProvider());
        var checks = 0;
        c.beforeProviderDispatch = () async {
          if (++checks == blockedAttempt) {
            await c.memory.deleteSource(
              planningSource,
              operationId: 'pre-wire-purge',
            );
          }
        };
        var sent = 0;
        final client = MockClient((_) async {
          sent++;
          return openAiResponse(
            call('memory_search', {'query': 'Check the plan'}, 'delegate'),
          );
        });
        addTearDown(client.close);
        await c.ask('What is the plan?', client: client);
        expect(checks, blockedAttempt);
        expect(sent, blockedAttempt - 1);
        final turn = c.turns.single;
        expect(turn.status, RunStatus.failed);
        expect(
          turn.reason,
          blockedAttempt == 1
              ? 'stale_context_retry'
              : 'child_stale_context_retry',
        );
        expect(turn.encodedAnswer, isEmpty);
        final journal = File('${dir.path}/request-${turn.runId}.jsonl');
        expect(
          journal
              .readAsLinesSync()
              .map(jsonDecode)
              .where((row) => row['event'] == 'admission'),
          hasLength(blockedAttempt - 1),
        );
      },
    );
  }

  test('terminal chat publication holds the archive mutation fence', () async {
    c.configure(offlineProvider());
    final externalArchive = sqlite3.open('${dir.path}/memory.sqlite');
    addTearDown(externalArchive.close);
    var publicationChecked = false;
    c.beforeAnswerCommit = () async {
      expect(
        () => externalArchive.execute('BEGIN IMMEDIATE'),
        throwsA(
          isA<SqliteException>().having((e) => e.resultCode, 'SQLite code', 5),
        ),
      );
      publicationChecked = true;
    };
    final client = MockClient(
      (_) async => openAiResponse(message('{"text":"A reply","evidence":[]}')),
    );
    addTearDown(client.close);
    await c.ask('Hello', client: client);
    expect(publicationChecked, isTrue);
    expect(c.turns.single.status, RunStatus.succeeded);
    externalArchive.execute('BEGIN IMMEDIATE');
    externalArchive.execute('ROLLBACK');
  });

  for (final closeInstead in [false, true]) {
    test(
      'cancel/close during terminal publication rolls back answer ($closeInstead)',
      () async {
        c.configure(
          SessionProvider(
            LiveProvider.openai,
            'explicit-model-id',
            'OFFLINE-ONLY-SECRET',
          ),
        );
        final entered = Completer<void>();
        final release = Completer<void>();
        c.beforeAnswerCommit = () async {
          entered.complete();
          await release.future;
        };
        final client = MockClient(
          (_) async => http.Response(
            jsonEncode({
              'model': 'explicit-model-id',
              'status': 'completed',
              'output': [
                message(
                  jsonEncode({
                    'text': 'late answer ' * 700,
                    'evidence': <Object?>[],
                  }),
                ),
              ],
            }),
            200,
          ),
        );
        final pending = c.ask('Hello', client: client);
        await Future.any([
          entered.future,
          pending.then((_) => fail('Run ended before answer publication')),
        ]);
        Future<void>? closing;
        if (closeInstead) {
          closing = c.close();
        } else {
          c.cancel();
        }
        release.complete();
        await pending;
        await closing;
        if (!closeInstead) await c.close();
        c = await DesktopController.open(dir);
        expect(c.turns.single.status, RunStatus.cancelled);
        expect(
          (await c.chat.run(c.turns.single.runId)).cancelRequested,
          isTrue,
        );
        expect(c.turns.single.encodedAnswer, isEmpty);
        expect(c.turns.single.answer, isNull);
        final events = await c.chat.replay(limit: 1000);
        expect(events.where((event) => event.data is TextAppended), isEmpty);
        expect(
          events
              .map((event) => event.data)
              .whereType<RunChanged>()
              .map((event) => event.status),
          [RunStatus.running, RunStatus.cancelRequested, RunStatus.cancelled],
        );
        client.close();
      },
    );
  }

  test('file and pasted imports share a UTF-8 byte limit', () async {
    await c.seedSynthetic();
    final file = File('${dir.path}/transcript.txt');
    final text = '😀' * (maxTranscriptBytes ~/ 4);
    await file.writeAsString(text);
    expect(await readTranscript(file.openRead()) == text, isTrue);
    await c.importTranscript(
      meeting: c.meetings.single,
      sourceId: 'at-byte-limit',
      revision: 1,
      text: text,
    );
    expect(
      (await c.memory.readSource('at-byte-limit'))!.input.content == text,
      isTrue,
    );
    for (final rejected in ['$text!', ' \r\n', String.fromCharCode(0xd800)]) {
      await expectLater(
        c.importTranscript(
          meeting: c.meetings.single,
          sourceId: 'rejected',
          revision: 1,
          text: rejected,
        ),
        throwsArgumentError,
      );
      expect(await c.memory.readSource('rejected'), isNull);
    }
    for (final bytes in [
      utf8.encode('$text!'),
      [0x20, 0x0a],
      [0xed, 0xa0, 0x80],
    ]) {
      await file.writeAsBytes(bytes);
      await expectLater(readTranscript(file.openRead()), throwsFormatException);
    }
  });

  final fixturePath = Platform.environment['AGP_TRANSCRIPT_FIXTURE'];
  for (final useAttachment in [false, true]) {
    test(
      'reopen preserves ${useAttachment ? 'attached' : 'synthetic'} long transcript bytes',
      () async {
        final file = useAttachment
            ? File(fixturePath!)
            : await File('${dir.path}/transcript.txt').writeAsString(
                '\ufeff  \r\n${'Mira: Cafe\u0301 😀\r\n' * 7000} \r\n',
              );
        final bytes = await file.readAsBytes();
        expect(bytes.length, greaterThan(48000));
        final text = await readTranscript(file.openRead());
        await c.importTranscript(
          meeting: Meeting(
            id: 'long-meeting',
            title: 'Long transcript test',
            startedAt: DateTime.utc(2026, 11, 18),
            timezone: 'UTC',
          ),
          sourceId: 'long-transcript',
          revision: 1,
          text: text,
        );
        await c.close();
        c = await DesktopController.open(dir);
        await c.selectMeeting(c.meetings.single);
        final source = c.sources.single.input;
        expect(source.sourceId, 'long-transcript');
        expect(source.revision, 1);
        expect(
          listEquals(utf8.encode(source.content), bytes),
          isTrue,
          reason: 'The reopened revision must match the original file bytes.',
        );
      },
      skip: useAttachment && fixturePath == null
          ? 'Set AGP_TRANSCRIPT_FIXTURE to the private transcript path.'
          : false,
    );
  }

  for (final version in [1, 2, 3, 4, 5, 6, 7]) {
    test('preflight opens and preserves data in AGP schema $version', () async {
      await c.close();
      final file = File('${dir.path}/memory.sqlite');
      await file.delete();
      final db = sqlite3.open(file.path);
      final snapshot = jsonDecode(
        File(
          '../../packages/agp_memory/drift_schemas/memory/drift_schema_v$version.json',
        ).readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final entity in snapshot['fixed_sql'] as List<dynamic>) {
        final statements =
            (entity as Map<String, dynamic>)['sql'] as List<dynamic>;
        final sql = statements.cast<Map<String, dynamic>>().singleWhere(
          (entry) => entry['dialect'] == 'sqlite',
        );
        db.execute(sql['sql'] as String);
      }
      db.execute('INSERT INTO store_meta(id,sequence) VALUES (1,7)');
      if (version >= 6) {
        db.execute(
          "INSERT INTO archive_identity VALUES (1, 'existing-archive')",
        );
      }
      db.execute('PRAGMA user_version=$version');
      db.close();
      c = await DesktopController.open(dir);
      expect(await c.memory.sequence, 7);
      final archiveId = await c.memory.investigationArchiveId();
      expect(
        archiveId,
        version >= 6 ? 'existing-archive' : matches(r'^[a-f0-9]{32}$'),
      );
      await c.seedSynthetic();
      expect(c.meetings.single.id, 'synthetic-planning');
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.meetings.single.id, 'synthetic-planning');
      expect(await c.memory.investigationArchiveId(), archiveId);
      final migrated = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        expect(
          migrated.select('PRAGMA user_version').single['user_version'],
          7,
        );
      } finally {
        migrated.close();
      }
    });
  }

  for (final setup in [
    'CREATE VIEW foreign_view AS SELECT 1',
    'CREATE TABLE foreign_table (id INTEGER); PRAGMA user_version=1',
    'CREATE TABLE foreign_table (id INTEGER); PRAGMA user_version=4',
    'CREATE TABLE sqliteXforeign (id INTEGER)',
    'PRAGMA application_id=123',
    'PRAGMA user_version=2',
    'CREATE TABLE store_meta (id INTEGER); PRAGMA user_version=1',
  ]) {
    test(
      'preflight rejects foreign database without changing bytes: $setup',
      () async {
        await c.close();
        final file = File('${dir.path}/memory.sqlite');
        await file.delete();
        final db = sqlite3.open(file.path);
        db.execute(setup);
        db.close();
        final before = await file.readAsBytes();
        await expectLater(DesktopController.open(dir), throwsStateError);
        expect(await file.readAsBytes(), before);
        // Restore a fresh supported store for shared teardown, and prove the
        // rejected open released its OS workspace lock.
        await file.delete();
        c = await DesktopController.open(dir);
      },
    );
  }

  test(
    'import rejects identity/revision conflicts and keeps canonical metadata',
    () async {
      await c.seedSynthetic();
      final m = c.meetings.single;
      await expectLater(
        c.importTranscript(
          meeting: m,
          sourceId: 'synthetic-planning-transcript',
          revision: 3,
          text: 'bad revision',
          reason: 'test',
        ),
        throwsArgumentError,
      );
      await expectLater(
        c.importTranscript(
          meeting: Meeting(
            id: m.id,
            title: 'changed',
            startedAt: m.startedAt,
            timezone: m.timezone,
          ),
          sourceId: 'new',
          revision: 1,
          text: 'text',
        ),
        throwsA(isA<MemoryException>()),
      );
      expect((await c.memory.listSources(meetingId: m.id)).length, 1);
      expect((await c.memory.listMeetings()).single.title, m.title);
      await expectLater(
        c.importTranscript(
          meeting: m,
          sourceId: 'too-long',
          revision: 1,
          text: 'a' * (maxTranscriptBytes + 1),
        ),
        throwsArgumentError,
      );
    },
  );

  test('cancellation retains terminal status and makes no retry', () async {
    c.configure(
      SessionProvider(
        LiveProvider.openai,
        'explicit-model-id',
        'OFFLINE-ONLY-SECRET',
      ),
    );
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    var requests = 0;
    final client = MockClient((request) {
      requests++;
      entered.complete();
      return response.future;
    });
    final pending = c.ask('A question', client: client);
    await entered.future;
    c.cancel();
    await pending;
    expect(c.turns.single.status, RunStatus.cancelled);
    expect(requests, 1);
    response.complete(http.Response('{}', 200));
    client.close();
  });

  test('provider failure is durable, redacted, and not retried', () async {
    c.configure(
      SessionProvider(
        LiveProvider.openai,
        'explicit-model-id',
        'OFFLINE-ONLY-SECRET',
      ),
    );
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response('OFFLINE-ONLY-SECRET', 401);
    });
    await c.ask('A question', client: client);
    expect(c.turns.single.status, RunStatus.failed);
    expect(c.turns.single.reason, isNot(contains('SECRET')));
    expect(requests, 1);
    client.close();
  });

  test(
    'a large parallel evidence batch reaches the writer and reopens',
    () async {
      final date = DateTime.utc(2026, 11, 10);
      const quote =
          'Fixture evidence was proposed for field use and remains pending.';
      final original = List.filled(780, quote).join('\n');
      await c.memory.ingest(
        SourceInput(
          eventId: 'large-event',
          sourceId: 'large-source',
          revision: 1,
          kind: SourceKind.transcript,
          content: original,
          recordedAt: date,
          ingestedAt: date,
          finalized: true,
        ),
      );
      c.configure(offlineProvider());
      var requests = 0;
      final client = MockClient((request) async {
        expect(request.bodyBytes.length, lessThan(60000));
        final wire = jsonDecode(request.body) as Map<String, Object?>;
        final outputs = (wire['input'] as List)
            .whereType<Map<String, Object?>>()
            .where((item) => item['type'] == 'function_call_output')
            .map(
              (item) =>
                  jsonDecode(item['output'] as String) as Map<String, Object?>,
            )
            .toList();
        switch (requests++) {
          case 0:
            return openAiResponse(
              call('memory_search', {'query': 'Find evidence'}, 'delegate'),
            );
          case 1:
            return http.Response(
              jsonEncode({
                'model': 'explicit-model-id',
                'status': 'completed',
                'output': [
                  for (var i = 0; i < 12; i++)
                    call('agp_search_passages', {
                      'query': 'evidence',
                      'limit': 5,
                    }, 'find-$i'),
                ],
              }),
              200,
            );
          case 2:
            expect(outputs, hasLength(12));
            expect(
              outputs.any((output) => output['result_limited'] == true),
              isTrue,
            );
            final hits = outputs
                .expand((output) => output['hits'] as List? ?? [])
                .toList();
            expect(hits.length, lessThan(60));
            expect(hits.first['text'], contains(quote));
            return openAiResponse(
              message(
                jsonEncode({
                  'text': '',
                  'evidence': [
                    for (final hit in hits.take(5)) hit['passage_id'],
                  ],
                  'open_questions': ['decision_status'],
                }),
              ),
            );
          case 3:
            final wire = outputs.single;
            final refs = wire['evidence'] as List;
            expect(refs, isNotEmpty);
            expect(wire['excerpts'], hasLength(refs.length));
            return openAiResponse(
              message(
                jsonEncode({
                  'text': 'The proposal is pending.',
                  'evidence': [refs.first],
                }),
              ),
            );
          default:
            fail('unexpected provider request');
        }
      });
      addTearDown(client.close);
      await c.ask('Find evidence', client: client);
      expect(requests, 4);
      await c.close();
      c = await DesktopController.open(dir);
      final turn = c.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final ref = SourceRef.fromJson(
        (turn.answer!['evidence'] as List).single as Map<String, dynamic>,
      );
      final reopened = await readSavedExcerpt(c.memory, ref);
      expect(
        reopened.excerpt.text,
        original.substring(ref.startUtf16!, ref.endUtf16!),
      );
      expect(reopened.excerpt.text, contains(quote));
    },
  );

  test(
    'startup recovers interrupted and cancels queued work without dispatch',
    () async {
      final chat = c.chat;
      final writer = await chat.acquireWriter('test-crash');
      await chat.submit(
        writer,
        branchId: DesktopController.branch,
        expectedVersion: (await chat.branchHead(DesktopController.branch))
            .version,
        submissionId: 'crash-submit',
        runId: 'crashed-run',
        text: 'crash question',
      );
      await chat.startRun(writer, 'crashed-run');
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.turns.single.status, RunStatus.interrupted);
      final writer2 = await c.chat.acquireWriter('test-queue');
      await c.chat.submit(
        writer2,
        branchId: DesktopController.branch,
        expectedVersion: (await c.chat.branchHead(DesktopController.branch))
            .version,
        submissionId: 'queued-submit',
        runId: 'queued-run',
        text: 'queued question',
      );
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.turns.last.status, RunStatus.cancelled);
    },
  );

  test(
    'source mutation during generation suppresses stale answer release',
    () async {
      await c.seedSynthetic();
      c.configure(
        SessionProvider(
          LiveProvider.openai,
          'explicit-model-id',
          'OFFLINE-ONLY-SECRET',
        ),
      );
      final entered = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((_) {
        entered.complete();
        return response.future;
      });
      final pending = c.ask('Question about current evidence', client: client);
      await entered.future;
      await c.memory.ingestMeetingSource(
        c.meetings.single,
        SourceInput(
          eventId: 'external-correction',
          sourceId: 'synthetic-planning-transcript',
          revision: 2,
          kind: SourceKind.transcript,
          content: 'SYNTHETIC corrected evidence',
          recordedAt: c.meetings.single.startedAt,
          ingestedAt: DateTime.now().toUtc(),
          meetingId: c.meetings.single.id,
          finalized: true,
          reason: 'Concurrent correction',
        ),
      );
      response.complete(
        http.Response(
          jsonEncode({
            'model': 'explicit-model-id',
            'status': 'completed',
            'output': [message('{"text":"stale answer","evidence":[]}')],
          }),
          200,
        ),
      );
      await pending;
      expect(c.turns.single.status, RunStatus.failed);
      expect(c.turns.single.reason, 'stale_context_retry');
      expect(c.turns.single.encodedAnswer, isEmpty);
      client.close();
    },
  );

  test(
    'desktop releases an explicit failure when discovery repeats the same action',
    () async {
      c.configure(
        SessionProvider(
          LiveProvider.openai,
          'explicit-model-id',
          'OFFLINE-ONLY-SECRET',
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        final n = requests++;
        final tools = (jsonDecode(request.body) as Map)['tools'] as List<dynamic>;
        expect(requests, lessThanOrEqualTo(5));
        return http.Response(
          jsonEncode({
            'model': 'explicit-model-id',
            'status': 'completed',
            'output': [
              n == 0
                  ? call('memory_search', {'query': 'Investigate'}, 'delegate')
                  : tools.isEmpty
                  ? message('{"investigate":"Try the missing term once more."}')
                  : call('agp_search_passages', {
                      'query': 'missing',
                    }, 'find-$n'),
            ],
          }),
          200,
        );
      });
      await c.ask('Investigate', client: client);
      expect(requests, 5);
      expect(c.turns.single.status, RunStatus.failed);
      expect(c.turns.single.reason, 'child_investigation_repeated_action');
      expect(c.turns.single.encodedAnswer, isEmpty);
      expect(c.canContinueInvestigation(c.turns.single.runId), isTrue);
      client.close();
    },
  );

  test('exit cancels in-flight generation before releasing stores', () async {
    c.configure(
      SessionProvider(
        LiveProvider.openai,
        'explicit-model-id',
        'OFFLINE-ONLY-SECRET',
      ),
    );
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((_) {
      entered.complete();
      return response.future;
    });
    final pending = c.ask('In flight', client: client);
    await entered.future;
    await c.close();
    await pending;
    response.complete(http.Response('{}', 200));
    client.close();
    c = await DesktopController.open(dir);
    expect(c.turns.single.status, RunStatus.cancelled);
  });

  testWidgets('transcript import dialog persists a long paste and closes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.tap(find.text('Import text'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Meeting title'),
      'UI synthetic import',
    );
    final text =
        'SYNTHETIC UI-import evidence. Launch remains undecided.\n' * 300;
    await tester.enterText(
      find.widgetWithText(TextField, 'Transcript text'),
      text,
    );
    // Await the form's actual async submit handler under real I/O scheduling.
    final submit = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Import'))
        .onPressed!;
    await tester.runAsync(() async {
      await (Function.apply(submit, const []) as Future<void>);
    });
    await tester.pumpAndSettle();
    expect(c.meetings.single.title, 'UI synthetic import');
    expect(c.selectedSource!.input.content == text, isTrue);
    expect(find.text('Import transcript text'), findsNothing);
    expect(find.text('Meetings library'), findsOneWidget);
    expect(find.text('UI synthetic import'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('provider UI connects and disconnects without any request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.tap(find.text('Choose a model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connection settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add connection'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<LiveProvider>, 'Service'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI · direct').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Connection name'),
      'Synthetic account',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'API key'),
      'OFFLINE-ONLY-SECRET',
    );
    final save = find.text('Save connection');
    await tester.ensureVisible(save);
    await tester.tap(save);
    for (
      var attempt = 0;
      (c.changingProvider || c.providerProfiles.isEmpty) && attempt < 200;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Model ID'),
      'offline-openai',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save model'));
    await tester.tap(find.text('Save model'));
    for (
      var attempt = 0;
      c.providerProfiles.single.models.isEmpty && attempt < 200;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(c.readyRoutes(ProviderRole.chat).map((route) => route.model), [
      'offline-openai',
    ]);
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic account · offline-openai'));
    for (var attempt = 0; c.configuration == null && attempt < 200; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(c.configuration!.modelId, 'offline-openai');
    expect(c.providerRoute(ProviderRole.chat)?.model, 'offline-openai');
    expect(c.turns, isEmpty);
    expect(c.backgroundSynthesisEnabled, isFalse);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(c.configuration, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('narrow dark reply footer copies and exposes model counts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final common = {
      'text': 'Example reply',
      'provider': 'openai',
      'modelCalls': 2,
      'sourceSequence': 0,
      'evidence': <Object?>[],
    };
    c.turns = [
      SavedTurn('current', 'Current question')
        ..status = RunStatus.succeeded
        ..encodedAnswer = jsonEncode({
          ...common,
          'version': 2,
          'model': 'current-offline-model-with-a-long-identifier',
          'toolCalls': 3,
          'internalOperations': 8,
        }),
      SavedTurn('legacy', 'Legacy question')
        ..status = RunStatus.succeeded
        ..encodedAnswer = jsonEncode({
          ...common,
          'version': 1,
          'model': 'legacy-model',
          'toolCalls': 11,
        }),
    ];
    // Saved-answer fixtures seed the same ordered projection as refresh().
    c.timeline = [...c.turns];
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.pumpAndSettle();
    final copy = find.byTooltip('Copy answer').first;
    expect(find.byTooltip('Bookmark answer'), findsNWidgets(2));
    expect(find.textContaining('Sources ('), findsNothing);
    expect(find.text('Answer details'), findsNothing);
    await tester.tap(copy);
    expect(copied, 'Example reply');

    final legacy = find.text('legacy-model');
    final current = find.text('current-offline-model-with-a-long-identifier');
    expect(Theme.of(tester.element(legacy)).brightness, Brightness.dark);
    const legacyDetails =
        'openai / legacy-model\n2 model calls\n11 total operations';
    const currentDetails =
        'openai / current-offline-model-with-a-long-identifier'
        '\n2 model calls\n3 model tool calls\n8 internal operations';
    expect(find.text(legacyDetails), findsNothing);
    await tester.ensureVisible(legacy);
    await tester.tap(legacy);
    await tester.pumpAndSettle();
    expect(find.text(legacyDetails), findsOneWidget);
    Tooltip.dismissAllToolTips();
    await tester.pumpAndSettle();

    await tester.ensureVisible(current);
    Focus.of(tester.element(current)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(currentDetails), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'sources sheet opens distinct pinned spans and legacy originals',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const prefix = 'Other discussion.\n';
      const excerpt = '  🎙️ Jon volunteered.\nApproval is pending.  ';
      const lastExcerpt = 'Other business.';
      const transcript = '$prefix$excerpt\n$lastExcerpt';
      final wholeSource = SourceRef(sourceId: planningSource, revision: 2);
      final ref = SourceRef(
        sourceId: planningSource,
        revision: 2,
        startUtf16: prefix.length,
        endUtf16: prefix.length + excerpt.length,
      );
      final lastRef = SourceRef(
        sourceId: planningSource,
        revision: 2,
        startUtf16: transcript.length - lastExcerpt.length,
        endUtf16: transcript.length,
      );
      await tester.runAsync(() async {
        await c.seedSynthetic();
        await c.importTranscript(
          meeting: c.meetings.single,
          sourceId: planningSource,
          revision: 2,
          text: transcript,
          reason: 'Record the complete planning discussion',
        );
        await c.importTranscript(
          meeting: c.meetings.single,
          sourceId: planningSource,
          revision: 3,
          text: 'Jon did not volunteer.',
          reason: 'Correct the planning transcript',
        );
      });
      c.turns = [
        SavedTurn('past-investigation', 'Who volunteered?')
          ..status = RunStatus.succeeded
          ..encodedAnswer = jsonEncode({
            'version': 2,
            'text': 'Jon volunteered.',
            'provider': 'openai',
            'model': 'offline-model',
            'modelCalls': 4,
            'toolCalls': 2,
            'internalOperations': 14,
            'sourceSequence': 2,
            'evidence': [
              ref.toJson(),
              lastRef.toJson(),
              wholeSource.toJson(),
              for (var i = 1; i <= 10; i++)
                SourceRef(
                  sourceId: planningSource,
                  revision: 2,
                  startUtf16: 0,
                  endUtf16: i,
                ).toJson(),
            ],
          }),
      ];
      c.timeline = [...c.turns];
      await tester.pumpWidget(AgpApp(controller: c));
      final sheet = find.byType(BottomSheet);
      final dialog = find.byType(AlertDialog);
      final excerptText = find.descendant(
        of: dialog,
        matching: find.byType(SelectableText),
      );

      Future<void> waitFor(Finder target) async {
        for (var attempt = 0; attempt < 200; attempt++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (target.evaluate().isNotEmpty) return;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(target, findsWidgets);
      }

      Future<void> openSources({bool keyboard = false}) async {
        final button = find.text('Sources (13)');
        if (keyboard) {
          Focus.of(tester.element(button)).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(button);
        }
        await waitFor(
          find.descendant(of: sheet, matching: find.byType(ListTile)),
        );
        await tester.pumpAndSettle();
        expect(sheet, findsOneWidget);
        expect(find.textContaining(planningSource), findsNothing);
      }

      Future<void> selectCitation(String label, String expected) async {
        await openSources();
        await tester.tap(find.text(label).hitTestable());
        await waitFor(dialog);
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(tester.widget<SelectableText>(excerptText).data, expected);
        expect(
          find.textContaining('A newer source revision exists'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(TextButton, 'Close'));
        await tester.pumpAndSettle();
      }

      await openSources(keyboard: true);
      expect(find.text(c.meetings.single.title), findsAtLeastNWidgets(3));
      final sourceList = find.descendant(
        of: sheet,
        matching: find.byType(ListView),
      );
      expect(find.text('Excerpt 13').hitTestable(), findsNothing);
      await tester.drag(sourceList, const Offset(0, -780));
      await tester.pumpAndSettle();
      expect(find.text('Excerpt 13').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);

      await selectCitation('Excerpt 1', excerpt);
      await selectCitation('Excerpt 2', lastExcerpt);
      await selectCitation('Full transcript 3', transcript);
      await tester.runAsync(() async {
        await c.memory.excludeSource(
          planningSource,
          operationId: 'hide-source',
        );
        await expectLater(readSavedExcerpt(c.memory, ref), throwsStateError);
      });
      await openSources();
      expect(find.text('Transcript passage unavailable'), findsWidgets);
      await tester.tap(find.text('Excerpt 1'));
      await waitFor(find.byType(SnackBar));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not complete the action'),
        findsOneWidget,
      );
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'profile detail stays in Settings across sections and compact navigation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(
        () => c.saveProviderProfile(
          name: 'Office',
          provider: LiveProvider.openai,
          model: 'saved-model',
          keyChange: ProfileKeyChange.keep,
          key: '',
        ),
      );
      await tester.pumpWidget(AgpApp(controller: c));
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Settings');
      await tap('Connections');
      await tap('Edit');
      expect(find.byType(AlertDialog), findsNothing);
      final field = find.widgetWithText(TextField, 'Connection name');
      await tester.enterText(field, 'Draft office');
      await tap('Advanced');
      expect(find.text('Background synthesis'), findsOneWidget);
      tester.view.physicalSize = const Size(390, 640);
      await tester.pumpAndSettle();
      await tap('Connections');
      expect(find.text('Draft office'), findsOneWidget);
      await tap('Meetings');
      await tap('Settings');
      expect(find.text('Draft office'), findsOneWidget);
      await tap('Cancel');
      expect(find.text('Office'), findsOneWidget);
      expect(c.providerProfiles.single.modelId, 'saved-model');
      expect(c.configuration, isNull);
      await tap('Chat');
      expect(find.text('Ask a question or follow up'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'chat is home and keyboard navigation preserves a draft through resize',
    (tester) async {
      tester.view.physicalSize = const Size(360, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(c.seedSynthetic);
      await tester.pumpWidget(AgpApp(controller: c));
      await tester.pumpAndSettle();

      final composer = find.widgetWithText(
        TextField,
        'Ask a question or follow up',
      );
      expect(composer, findsOneWidget);
      expect(find.text('Meetings library'), findsNothing);
      expect(find.text('Import text'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Meetings library'), findsOneWidget);
      expect(composer, findsNothing);
      await tester.tap(find.text(c.meetings.single.title).first);
      await tester.pumpAndSettle();
      final titleSearch = find.widgetWithText(
        TextField,
        'Search meeting titles',
      );
      await tester.enterText(titleSearch, 'missing meeting');
      await tester.pumpAndSettle();
      expect(find.text('No matching meeting titles.'), findsOneWidget);
      await tester.enterText(titleSearch, c.meetings.single.title);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(ListTile, c.meetings.single.title),
        ),
      );
      await tester.pumpAndSettle();
      // SQLite runs on a real isolate. Let its reply pass through the widget
      // clock before navigating away and closing the workspace.
      for (var i = 0; i < 100 && c.selectedSource == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
      expect(c.selectedSource?.input.sourceId, 'synthetic-planning-transcript');
      expect(titleSearch, findsNothing);
      final transcript = find.textContaining('SYNTHETIC EXPLORATION FIXTURE');
      await tester.scrollUntilVisible(
        transcript,
        100,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(transcript, findsWidgets);
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      await tester.enterText(composer, 'Who owns the room booking?');

      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      expect(find.text('Who owns the room booking?'), findsOneWidget);
      expect(find.text('Meetings library'), findsNothing);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workspace settings'), findsOneWidget);
      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add connection'));
      await tester.pumpAndSettle();
      final name = find.widgetWithText(TextField, 'Connection name');
      await tester.enterText(name, 'Work draft');
      await tester.tap(find.text('Memory & notes'));
      await tester.pumpAndSettle();
      expect(find.text('Learn and recall in this session'), findsOneWidget);
      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      expect(find.text('Work draft'), findsOneWidget);
      await tester.tap(name);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Workspace settings'), findsNothing);
      expect(find.text('Who owns the room booking?'), findsOneWidget);

      await tester.tap(find.text('Meetings'));
      await tester.pumpAndSettle();
      expect(titleSearch, findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Who owns the room booking?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
