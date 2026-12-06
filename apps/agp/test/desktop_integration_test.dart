import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/ui/meetings/meetings_workspace.dart';
import 'package:agp/desktop_agent_actions.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/find/find_palette.dart';
import 'package:agp/ui/settings/settings_overlay.dart';
import 'package:agp/ui/shell/agp_sidebar.dart';
import 'package:agp/transcript_limits.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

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

class _NoAudioCapture implements CaptureBackend {
  @override
  Future<CaptureDiscovery> discover() async =>
      const CaptureDiscovery(true, [], []);

  @override
  Future<CaptureRecording> startRolling({
    required MediaLibrary library,
    required CaptureTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    int startFrame = 0,
    CapturePcmTap? onPcm,
    String epochId = 'initial',
  }) => throw UnsupportedError('No audio route is chosen in this test.');
}

void main() {
  late Directory dir;
  late DesktopController c;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-desktop-test-');
    c = await DesktopController.open(dir);
    // These tests let the assistant write without the approval card.
    await c.agentActions.setMode(AgentActionMode.auto);
  });
  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });

  test('an unavailable selected meeting cannot become a global installed-agent request', () async {
    await c.seedSynthetic();
    c.configure(SessionProvider(LiveProvider.codex, 'agent-default', ''));
    await c.ask(
      'Read this meeting',
      scopedMeetingId: 'missing-meeting',
      useExplicitScope: true,
    );
    expect(c.turns.single.reason, 'evidence_withdrawn');
    expect(c.turns.single.answer, isNull);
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

  testWidgets('the empty Meetings page offers Record through the app', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final capture = (await tester.runAsync(
      () => DesktopCaptureHost.open(
        dir,
        capture: _NoAudioCapture(),
        companionWindowSupported: false,
      ),
    ))!;
    addTearDown(capture.close);
    expect(capture.controls.canStart, isFalse);
    await tester.pumpWidget(AgpApp(controller: c, capture: capture));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meetings'));
    await tester.pumpAndSettle();
    expect(find.text('No meetings yet'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(MeetingsWorkspace),
        matching: find.text('Record'),
      ),
    );
    await tester.pump();
    await tester.pump();
    // Record opens the audio choice by itself when no audio is chosen yet.
    expect(find.text('Start recording'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    // The app started the capture poll; stop it inside the test clock.
    await tester.runAsync(capture.close);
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
    // The row shows the speaker and m:ss; the meta line names them too.
    expect(find.text('Speaker 1'), findsOneWidget);
    expect(find.text('0:04'), findsOneWidget);
    // Open the menu in real async so its dialog's database work runs there.
    await tester.runAsync(
      () => tester.tap(find.byTooltip('Transcript segment actions')),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('Edit text')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Transcript text'),
      'We will meet on Tuesday.',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Reason (optional)'),
      'Correct the day.',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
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
      find.text('Save'),
      () => c.selectedSource?.input.revision == 2,
    );
    // The new revision lands before the save finishes; let it close the
    // inline editor, which keeps the row's actions disabled until then.
    for (
      var attempt = 0;
      attempt < 200 &&
          find
              .widgetWithText(TextField, 'Transcript text')
              .evaluate()
              .isNotEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.widgetWithText(TextField, 'Transcript text'), findsNothing);
    expect(c.selectedSource!.input.startMs, source.startMs);
    expect(c.selectedSource!.input.endMs, source.endMs);
    expect(find.text('We will meet on Tuesday.'), findsOneWidget);
    // Open the menu in real async so its dialog's database work runs there.
    await tester.runAsync(
      () => tester.tap(find.byTooltip('Transcript segment actions')),
    );
    await tester.pumpAndSettle();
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
    // Open the menu in real async so its dialog's database work runs there.
    await tester.runAsync(() => tester.tap(find.byTooltip('More actions')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('Delete meeting')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Delete meeting'));
      final limit = DateTime.now().add(const Duration(seconds: 5));
      while (!(c.deletedMeetings.contains(meeting.id) && !c.deletingMeeting) &&
          DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(c.deletedMeetings, contains(meeting.id));
    // With the list in the sidebar there is no "choose a meeting" page, so
    // the newest meeting opens. Its transcript loads on SQLite's isolate.
    for (
      var attempt = 0;
      attempt < 200 &&
          (c.selectedMeeting?.id != syntheticMeetingId ||
              c.selectedSource == null);
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(c.selectedMeeting?.id, syntheticMeetingId);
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
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      expect(list().controller!.offset, closeTo(offset, 0.01));
      await tester.tap(find.text('Latest'));
      await tester.pumpAndSettle();
      expect(list().controller!.offset, 0);
      expect(find.text('History question 86'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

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
            'version': 2,
            'automaticContext': true,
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
          final turns = [
            for (final item in body['input'] as List)
              if (item['role'] == 'user' || item['role'] == 'assistant')
                (item['role'] as String, item['content'] as String),
          ];
          expect(turns.last, ('user', 'Does that still stand?'));
          if (change == 'deleted turn') {
            expect(turns, hasLength(1));
          } else {
            expect(turns.first, ('user', 'What was the plan?'));
            // A prior answer whose evidence changed is withheld from context.
            final priorAnswer = turns.where((t) => t.$1 == 'assistant');
            if (change == 'historical') {
              expect(priorAnswer.single.$2, 'Prior evidence-based answer');
            } else {
              expect(priorAnswer, isEmpty);
            }
          }
          expect(request.body, isNot(contains('prior-model')));
          return openAiResponse(
            message(
              '{"answer":"I can check the current records.","citations":[]}',
            ),
          );
        });
        addTearDown(client.close);
        await c.ask('Does that still stand?', client: client);
        expect(requests, 1);
        expect(c.turns.last.status, RunStatus.succeeded);
      },
    );
  }

  test('terminal chat publication holds the archive mutation fence', () async {
    c.configure(offlineProvider());
    Future<void>? concurrentWrite;
    var writeFinished = false;
    var publicationChecked = false;
    c.beforeAnswerCommit = () async {
      // An archive mutation started from outside the publication waits for
      // it: the store is the archive's single writer and the publication
      // holds its write transaction.
      concurrentWrite = Zone.root.run(
        () => c.memory
            .deleteMeeting('fence-probe')
            .then((_) => writeFinished = true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(writeFinished, isFalse);
      publicationChecked = true;
    };
    final client = MockClient(
      (_) async =>
          openAiResponse(message('{"answer":"A reply","citations":[]}')),
    );
    addTearDown(client.close);
    await c.ask('Hello', client: client);
    expect(publicationChecked, isTrue);
    expect(c.turns.single.status, RunStatus.succeeded);
    await concurrentWrite;
    expect(writeFinished, isTrue);
    // No other connection can write to the archive while the app has it open.
    final externalArchive = sqlite3.open('${dir.path}/memory.sqlite');
    addTearDown(externalArchive.close);
    expect(
      () => externalArchive.execute('BEGIN IMMEDIATE'),
      throwsA(
        isA<SqliteException>().having((e) => e.resultCode, 'SQLite code', 5),
      ),
    );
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
      expect(await c.chat.attempts('queued-run'), isEmpty);
      c.configure(offlineProvider());
      final client = MockClient(
        (_) async =>
            openAiResponse(message('{"answer":"Recovered.","citations":[]}')),
      );
      addTearDown(client.close);
      await c.retry('queued-run', client: client);
      expect((await c.chat.attempts('queued-run')).single.number, 1);
      expect(c.turns.last.status, RunStatus.succeeded);
      expect(c.turns.last.answer!['text'], 'Recovered.');
    },
  );

  test(
    'a correction during generation keeps an answer that does not cite it',
    () async {
      await c.seedSynthetic();
      c.configure(offlineProvider());
      final entered = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((_) {
        entered.complete();
        return response.future;
      });
      final pending = c.ask('How are you?', client: client);
      await entered.future;
      await c.memory.ingestMeetingSource(
        c.meetings.single,
        SourceInput(
          eventId: 'external-correction',
          sourceId: planningSource,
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
        openAiResponse(message('{"answer":"I am well.","citations":[]}')),
      );
      await pending;
      expect(
        c.turns.single.status,
        RunStatus.succeeded,
        reason: c.turns.single.reason,
      );
      expect(c.turns.single.answer!['text'], 'I am well.');
    },
  );

  test(
    'deleting a cited source during generation withholds the answer',
    () async {
      await c.seedSynthetic();
      c.configure(offlineProvider());
      final second = Completer<void>();
      final release = Completer<void>();
      var requests = 0;
      String? cite;
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map;
        if (requests++ == 0) {
          return openAiResponse(
            call('agp_search', {'query': 'telescope room'}, 'search'),
          );
        }
        final output = (body['input'] as List).lastWhere(
          (item) => item['type'] == 'function_call_output',
        );
        cite =
            ((jsonDecode(output['output'] as String) as Map)['passages']
                        as List)
                    .first['cite']
                as String;
        second.complete();
        await release.future;
        return openAiResponse(
          message(
            jsonEncode({
              'answer': 'Jon books the room.',
              'citations': [cite],
            }),
          ),
        );
      });
      final pending = c.ask('Who books the telescope room?', client: client);
      await second.future;
      await c.memory.deleteSource(planningSource, operationId: 'privacy');
      release.complete();
      await pending;
      expect(cite, 'S1');
      expect(c.turns.single.status, RunStatus.failed);
      expect(c.turns.single.reason, 'evidence_withdrawn');
      expect(c.turns.single.encodedAnswer, isEmpty);
    },
  );

  test('a sourced answer stays in the history of the next question', () async {
    await c.seedSynthetic();
    c.configure(offlineProvider());
    var requests = 0;
    List<(String, String)>? followUp;
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map;
      final input = body['input'] as List;
      switch (requests++) {
        case 0:
          return openAiResponse(
            call('agp_search', {'query': 'telescope room'}, 'search'),
          );
        case 1:
          final output = input.lastWhere(
            (item) => item['type'] == 'function_call_output',
          );
          final cite =
              ((jsonDecode(output['output'] as String) as Map)['passages']
                      as List)
                  .first['cite'];
          return openAiResponse(
            message(
              jsonEncode({
                'answer': 'Jon books the room.',
                'citations': [cite],
              }),
            ),
          );
        default:
          followUp = [
            for (final item in input)
              if (item['role'] == 'user' || item['role'] == 'assistant')
                (item['role'] as String, item['content'] as String),
          ];
          return openAiResponse(
            message('{"answer":"Yes, still Jon.","citations":[]}'),
          );
      }
    });
    addTearDown(client.close);
    await c.ask('Who books the telescope room?', client: client);
    expect(c.turns.single.status, RunStatus.succeeded);
    await c.ask('Is that still the case?', client: client);
    expect(followUp, contains(('assistant', 'Jon books the room.')));
  });

  test(
    'a follow-up is withheld when its earlier evidence is deleted meanwhile',
    () async {
      await c.seedSynthetic();
      c.configure(offlineProvider());
      var requests = 0;
      final client = MockClient((request) async {
        final input = (jsonDecode(request.body) as Map)['input'] as List;
        switch (requests++) {
          case 0:
            return openAiResponse(
              call('agp_search', {'query': 'telescope room'}, 'search'),
            );
          case 1:
            final output = input.lastWhere(
              (item) => item['type'] == 'function_call_output',
            );
            final cite =
                ((jsonDecode(output['output'] as String) as Map)['passages']
                        as List)
                    .first['cite'];
            return openAiResponse(
              message(
                jsonEncode({
                  'answer': 'Jon books the room.',
                  'citations': [cite],
                }),
              ),
            );
          default:
            // The source behind the earlier answer disappears while the
            // follow-up is being generated; the follow-up cites nothing new.
            await c.memory.deleteSource(planningSource, operationId: 'gone');
            return openAiResponse(
              message('{"answer":"Yes, still Jon.","citations":[]}'),
            );
        }
      });
      addTearDown(client.close);
      await c.ask('Who books the telescope room?', client: client);
      await c.ask('Is that still the case?', client: client);
      expect(c.turns.last.status, RunStatus.failed);
      expect(c.turns.last.encodedAnswer, isEmpty);
    },
  );

  test('deleting a source withholds an uncited follow-up paraphrase from later context', () async {
    await c.seedSynthetic();
    c.configure(offlineProvider());
    var requests = 0;
    List<(String, String)>? afterDelete;
    final client = MockClient((request) async {
      final input = (jsonDecode(request.body) as Map)['input'] as List;
      switch (requests++) {
        case 0:
          return openAiResponse(
            call('agp_search', {'query': 'telescope room'}, 'search'),
          );
        case 1:
          final output = input.lastWhere(
            (item) => item['type'] == 'function_call_output',
          );
          final cite =
              ((jsonDecode(output['output'] as String) as Map)['passages']
                      as List)
                  .first['cite'];
          return openAiResponse(
            message(
              jsonEncode({
                'answer': 'Jon books the room.',
                'citations': [cite],
              }),
            ),
          );
        case 2:
          // Paraphrases the earlier sourced answer without citing new spans.
          return openAiResponse(
            message('{"answer":"Still Jon.","citations":[]}'),
          );
        default:
          afterDelete = [
            for (final item in input)
              if (item['role'] == 'user' || item['role'] == 'assistant')
                (item['role'] as String, item['content'] as String),
          ];
          return openAiResponse(
            message('{"answer":"I have no record of that.","citations":[]}'),
          );
      }
    });
    addTearDown(client.close);
    await c.ask('Who books the telescope room?', client: client);
    await c.ask('Who was that again?', client: client);
    expect(c.turns.last.status, RunStatus.succeeded);
    expect(c.turns.last.answer!['evidence'], isEmpty);
    await c.memory.deleteSource(planningSource, operationId: 'deleted');
    await c.ask('Remind me one more time.', client: client);
    expect(c.turns.last.status, RunStatus.succeeded);
    expect(afterDelete, isNot(contains(('assistant', 'Jon books the room.'))));
    expect(afterDelete, isNot(contains(('assistant', 'Still Jon.'))));
  });

  test(
    'an unanchored note is readable, and editing it mid-answer stops it',
    () async {
      await c.seedSynthetic();
      c.configure(offlineProvider());
      final meeting = c.meetings.single.id;
      final link = c.notes.applyCorrection(
        runId: 'manual-note',
        meetingId: meeting,
        text: 'Ask Jon about the projector.',
      );
      var requests = 0;
      String? noteText;
      final client = MockClient((request) async {
        final input = (jsonDecode(request.body) as Map)['input'] as List;
        switch (requests++) {
          case 0:
            return openAiResponse(
              call('agp_user_notes', {'meeting_id': meeting}, 'n'),
            );
          default:
            final output = input.lastWhere(
              (item) => item['type'] == 'function_call_output',
            );
            noteText =
                ((jsonDecode(output['output'] as String) as Map)['notes']
                            as List)
                        .first['text']
                    as String;
            // The user edits the note in the dialog while the answer runs.
            c.notes.edit(meeting, link.noteId, 'Ask Mia about the projector.');
            return openAiResponse(
              message('{"answer":"Ask Jon.","citations":["N1"]}'),
            );
        }
      });
      addTearDown(client.close);
      await c.ask('What did I note for this meeting?', client: client);
      expect(noteText, 'Ask Jon about the projector.');
      expect(c.turns.last.status, RunStatus.failed);
      expect(c.turns.last.reason, 'note_changed');
      expect(c.turns.last.encodedAnswer, isEmpty);
    },
  );

  test('editing a note on an unread page does not abort the answer', () async {
    await c.seedSynthetic();
    c.configure(offlineProvider());
    final meeting = c.meetings.single.id;
    c.notes.addUser(meeting, 'note-1', 'First page note ${'a' * 6000}');
    c.notes.addUser(meeting, 'note-2', 'Second page note ${'b' * 6000}');
    final ordered = c.notes.list(meeting);
    expect(ordered, hasLength(2));
    final unread = ordered.last;
    var requests = 0;
    Map<String, dynamic>? page;
    final client = MockClient((request) async {
      final input = (jsonDecode(request.body) as Map)['input'] as List;
      switch (requests++) {
        case 0:
          return openAiResponse(
            call('agp_user_notes', {'meeting_id': meeting}, 'n'),
          );
        default:
          final output = input.lastWhere(
            (item) => item['type'] == 'function_call_output',
          );
          page = jsonDecode(output['output'] as String) as Map<String, dynamic>;
          // Edit the note on page 2, which was not returned to the model.
          c.notes.edit(meeting, unread.id, 'Edited unread note.');
          return openAiResponse(
            message('{"answer":"Read the first note.","citations":["N1"]}'),
          );
      }
    });
    addTearDown(client.close);
    await c.ask('What is my latest note?', client: client);
    expect(page!['notes'], hasLength(1));
    expect(page!['next_offset'], 1);
    expect(
      c.turns.last.status,
      RunStatus.succeeded,
      reason: c.turns.last.reason,
    );
    expect(c.turns.last.answer!['text'], 'Read the first note.');
  });

  test('a revise never overwrites a note the user edited meanwhile', () async {
    await c.seedSynthetic();
    c.configure(offlineProvider());
    final meeting = c.meetings.single.id;
    final link = c.notes.applyCorrection(
      runId: 'manual-note-2',
      meetingId: meeting,
      text: 'Ask Jon about the projector.',
    );
    var requests = 0;
    final client = MockClient((request) async {
      switch (requests++) {
        case 0:
          return openAiResponse(
            call('agp_user_notes', {'meeting_id': meeting}, 'n'),
          );
        case 1:
          // The user edits the note while the model proposes a revision.
          c.notes.edit(meeting, link.noteId, 'Ask Mia about the projector.');
          return openAiResponse(
            call('agp_note_revise', {
              'note': 'N1',
              'text': 'Ask Sam about the projector.',
            }, 'r'),
          );
        default:
          return openAiResponse(message('{"answer":"Done.","citations":[]}'));
      }
    });
    addTearDown(client.close);
    await c.ask('Change my note to Sam.', client: client);
    expect(c.notes.readNote(link)!.text, 'Ask Mia about the projector.');
  });

  test(
    'a failed turn that persisted a note write cannot be retried in place',
    () async {
      await c.seedSynthetic();
      c.configure(offlineProvider());
      final meeting = c.meetings.single.id;
      var requests = 0;
      final client = MockClient((request) async {
        if (requests++ == 0) {
          return openAiResponse(
            call('agp_note_add', {
              'meeting_id': meeting,
              'text': 'The open evening is Saturday.',
            }, 'add'),
          );
        }
        return http.Response('upstream error', 500);
      });
      addTearDown(client.close);
      await c.ask('Note that the open evening is Saturday.', client: client);
      final runId = c.turns.single.runId;
      expect(c.turns.single.status, RunStatus.failed);
      expect(
        c.notes.list(meeting).single.text,
        'The open evening is Saturday.',
      );
      expect(c.canRetry(runId), isFalse);
      var retryRequests = 0;
      final retryClient = MockClient((_) async {
        retryRequests++;
        return openAiResponse(message('{"answer":"Done.","citations":[]}'));
      });
      addTearDown(retryClient.close);
      await c.retry(runId, client: retryClient);
      expect(retryRequests, 0);
      expect(await c.chat.attempts(runId), hasLength(1));
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.canRetry(runId), isFalse);
    },
  );

  for (final forget in [true, false]) {
    test(
      'a failed personal ${forget ? "forget" : "save"} cannot repeat after restart',
      () async {
        c.configure(offlineProvider());
        c.setPersonalMemoryEnabled(true);
        final first = c.personalMemory.save(statement: 'Travel by train.');
        final last = c.personalMemory.save(statement: 'Travel by bus.');
        var requests = 0;
        final client = MockClient((_) async {
          if (requests++ == 0) {
            return openAiResponse(
              call('agp_personal_search', {'query': 'travel'}, 'search'),
            );
          }
          if (requests == 2) {
            return openAiResponse(
              forget
                  ? call('agp_personal_forget', {'id': last.id}, 'forget')
                  : call('agp_personal_save', {
                      'statement': 'Travel by boat.',
                    }, 'save'),
            );
          }
          return http.Response('upstream unavailable', 503);
        });
        addTearDown(client.close);
        await c.ask(
          forget
              ? 'Forget my latest travel preference.'
              : 'Remember I travel by boat.',
          client: client,
        );
        final run = c.turns.single;
        expect(run.status, RunStatus.failed);
        expect(c.personalMemory.entries(), hasLength(forget ? 1 : 3));
        if (!forget) {
          // Settings can remove the saved entry. The turn still wrote it.
          c.forgetPersonalMemory(c.personalMemory.entries().first.id);
        }
        await c.close();
        c = await DesktopController.open(dir);
        c.configure(offlineProvider());
        c.setPersonalMemoryEnabled(true);
        expect(c.canRetry(run.runId), isFalse);
        await c.retry(run.runId, client: client);
        expect(requests, 3);
        expect(await c.chat.attempts(run.runId), hasLength(1));
        expect(c.personalMemory.entry(first.id), isNotNull);
      },
    );
  }

  test('a read-only retry offers search and no mutation tools', () async {
    c.configure(offlineProvider());
    c.setPersonalMemoryEnabled(true);
    final fail = MockClient((_) async => http.Response('unavailable', 503));
    addTearDown(fail.close);
    await c.ask('Read my notes and travel preferences.', client: fail);
    final runId = c.turns.single.runId;
    final offered = <String>{};
    final retry = MockClient((request) async {
      final body = jsonDecode(request.body) as Map;
      for (final tool in body['tools'] as List) {
        offered.add(tool['name'] as String);
      }
      return openAiResponse(message('{"answer":"Read only.","citations":[]}'));
    });
    addTearDown(retry.close);
    await c.retry(runId, client: retry);
    expect(c.turns.single.status, RunStatus.succeeded);
    expect(offered, containsAll(['agp_personal_search', 'agp_user_notes']));
    expect(
      offered.intersection({
        'agp_personal_save',
        'agp_personal_forget',
        'agp_note_add',
        'agp_note_revise',
      }),
      isEmpty,
    );
  });

  testWidgets('a failed turn links every saved correction note', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await c.seedSynthetic();
      c.configure(offlineProvider());
      final meeting = c.meetings.single.id;
      final texts = [
        'Book the room on Thursday.',
        'Ask Jon to send invitations.',
      ];
      var requests = 0;
      final client = MockClient((_) async {
        if (requests == texts.length) return http.Response('unavailable', 503);
        final index = requests++;
        return openAiResponse(
          call('agp_note_add', {
            'meeting_id': meeting,
            'text': texts[index],
          }, 'add-$index'),
        );
      });
      addTearDown(client.close);
      await c.ask(
        'Note that we need to book the room on Thursday and ask Jon to send invitations.',
        client: client,
      );
      expect(c.turns.single.status, RunStatus.failed);
      expect(c.notes.list(meeting), hasLength(2));
    });
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.pumpAndSettle();
    expect(find.text('Open correction note'), findsNWidgets(2));
    expect(find.text('Try again'), findsNothing);
  });

  test('active recording identity is given to the assistant and accepted by the note writer', () async {
    await c.seedSynthetic();
    c.configure(offlineProvider());
    final startedAt = DateTime.utc(2032, 6, 21, 14, 40);
    final captureId = 'capture-${startedAt.microsecondsSinceEpoch}-bb';
    c.notes.startCapture(captureId, startedAt);
    var requests = 0;
    String? systemText;
    Map<String, dynamic>? toolResult;
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final input = body['input'] as List;
      if (requests++ == 0) {
        systemText =
            (input.firstWhere((item) => item['role'] == 'system')
                    as Map)['content']
                as String?;
        return openAiResponse(
          call('agp_note_add', {
            'meeting_id': captureId,
            'text': 'Check the mic level.',
          }, 'add-recording-note'),
        );
      }
      final output = input.lastWhere(
        (item) => item['type'] == 'function_call_output',
      );
      toolResult =
          jsonDecode(output['output'] as String) as Map<String, dynamic>;
      return openAiResponse(
        message(
          '{"answer":"Added your note to this recording.","citations":[]}',
        ),
      );
    });
    addTearDown(client.close);
    await c.ask(
      'Add a note to this recording: check the mic level.',
      activeRecordingId: captureId,
      client: client,
    );
    expect(
      systemText,
      contains(
        'Active recording right now ("this recording"): {"id":"$captureId"',
      ),
    );
    expect(
      systemText,
      contains(
        'Currently open meeting ("this meeting"): {"id":"synthetic-planning"',
      ),
    );
    expect(toolResult, contains('saved'));
    expect(c.turns.last.status, RunStatus.succeeded);
    expect(c.notes.list(captureId).single.text, 'Check the mic level.');
    expect(c.turns.last.noteLinks.single.meetingId, captureId);
  });

  test('personal memory edited while answering withholds the answer', () async {
    c.configure(offlineProvider());
    c.setPersonalMemoryEnabled(true);
    final entry = c.personalMemory.save(statement: 'I prefer short answers.');
    var requests = 0;
    final client = MockClient((request) async {
      switch (requests++) {
        case 0:
          return openAiResponse(
            call('agp_personal_search', {'query': 'answers'}, 'p'),
          );
        default:
          c.personalMemory.edit(entry.id, statement: 'I prefer long answers.');
          return openAiResponse(
            message('{"answer":"You like short answers.","citations":["P1"]}'),
          );
      }
    });
    addTearDown(client.close);
    await c.ask('How do I like my answers?', client: client);
    expect(c.turns.last.status, RunStatus.failed);
    expect(c.turns.last.reason, 'personal_memory_changed');
    expect(c.turns.last.encodedAnswer, isEmpty);
  });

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
    await tester.pumpAndSettle();
    // Import text lives in the Meetings header.
    await tester.tap(find.text('Meetings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import a meeting'));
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
    // The import sheet closed; the sidebar's add menu now offers Import.
    expect(find.widgetWithText(TextField, 'Transcript text'), findsNothing);
    expect(find.byKey(SidebarMeetingList.addMenuKey), findsOneWidget);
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
    // With no model, the composer chip opens the connect sheet; its link
    // leads on to Settings › AI models.
    await tester.tap(find.text('Connect a model to ask'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(find.text('More in Settings › AI models'));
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
    // Settings is a modal over the whole window: close it to reach Ask.
    await tester.tap(find.byKey(SettingsOverlayHost.closeButtonKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask'));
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
    // Settings reopens where it was scrolled; bring the button into view.
    await tester.ensureVisible(find.text('Disconnect'));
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
          'recoveredErrors': 1,
        }),
      SavedTurn('earlier', 'Earlier question')
        ..status = RunStatus.succeeded
        ..encodedAnswer = jsonEncode({
          ...common,
          'version': 2,
          'model': 'earlier-model',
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

    const earlierDetails =
        'openai / earlier-model\n2 model calls\n11 tool calls';
    const currentDetails =
        'openai / current-offline-model-with-a-long-identifier'
        '\n2 model calls\n3 tool calls\n1 recovered mistake';
    // The raw model id lives only in the details tooltip now.
    expect(find.text('earlier-model'), findsNothing);
    Finder detailsIcon(String details) => find.descendant(
      of: find.byTooltip(details),
      matching: find.byIcon(Icons.info_outline_rounded),
    );
    final earlier = detailsIcon(earlierDetails);
    final current = detailsIcon(currentDetails);
    expect(Theme.of(tester.element(earlier)).brightness, Brightness.dark);
    expect(find.text(earlierDetails), findsNothing);
    await tester.ensureVisible(earlier);
    await tester.tap(earlier);
    await tester.pumpAndSettle();
    expect(find.text(earlierDetails), findsOneWidget);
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
    'sources sheet opens distinct pinned spans and whole-source originals',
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
        // Settings opens on AI models, so its page title can match too.
        final target = find.text(label).first;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('Settings');
      await tap('AI models');
      await tap('Edit');
      expect(find.byType(AlertDialog), findsNothing);
      final field = find.widgetWithText(TextField, 'Connection name');
      await tester.enterText(field, 'Draft office');
      await tap('Privacy & data');
      expect(find.text('Background synthesis'), findsOneWidget);
      tester.view.physicalSize = const Size(390, 640);
      await tester.pumpAndSettle();
      await tap('AI models');
      expect(find.text('Draft office'), findsOneWidget);
      await tester.tap(find.byKey(SettingsOverlayHost.closeButtonKey));
      await tester.pumpAndSettle();
      await tap('Meetings');
      await tap('Settings');
      expect(find.text('Draft office'), findsOneWidget);
      await tap('Cancel');
      expect(find.text('Office'), findsOneWidget);
      expect(c.providerProfiles.single.modelId, 'saved-model');
      expect(c.configuration, isNull);
      await tester.tap(find.byKey(SettingsOverlayHost.closeButtonKey));
      await tester.pumpAndSettle();
      await tap('Ask');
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
      expect(find.text('Find exact words across transcripts'), findsNothing);
      // Import text moved out of the sidebar to the Meetings header.
      expect(find.text('Import a meeting'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Find exact words across transcripts'), findsOneWidget);
      expect(composer, findsNothing);
      // Narrow: the open meeting shows with a way back to the list.
      await tester.tap(find.text('All meetings'));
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
      await tester.tap(find.text(c.meetings.single.title).last);
      // The transcript shows Duo loading until SQLite replies, so pump
      // instead of settling.
      await tester.pump();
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
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      await tester.enterText(composer, 'Who owns the room booking?');

      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      expect(find.text('Who owns the room booking?'), findsOneWidget);
      expect(find.text('Find exact words across transcripts'), findsNothing);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workspace settings'), findsOneWidget);
      await tester.tap(find.text('AI models').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add connection'));
      await tester.pumpAndSettle();
      final name = find.widgetWithText(TextField, 'Connection name');
      await tester.enterText(name, 'Work draft');
      await tester.tap(find.text('Privacy & data'));
      await tester.pumpAndSettle();
      // Personal memory toggles live on the Memory page; Settings links there.
      expect(find.text('Personal memory'), findsOneWidget);
      expect(find.text('Remember what I tell you'), findsNothing);
      await tester.tap(find.text('AI models').first);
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
      // Wide: the expanded sidebar lists the meetings, and title search lives
      // in its show menu.
      expect(titleSearch, findsNothing);
      expect(find.byKey(SidebarMeetingList.showMenuKey), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      // Ctrl+K opens Find; choosing Ask returns to the kept draft.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(FindPalette), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(FindPalette),
          matching: find.text('Ask'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FindPalette), findsNothing);
      expect(find.text('Who owns the room booking?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
