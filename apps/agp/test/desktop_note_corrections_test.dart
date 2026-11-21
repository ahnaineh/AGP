import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_note_corrections.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'real Send revises, clarifies, links and deduplicates after reopening',
    (tester) async {
      final key = GlobalKey();
      final fixtureOutput = Platform.environment['AGP_CORRECTION_EVIDENCE_DIR'];
      late Directory root;
      late DesktopController controller;
      late String originalRecap;
      final time = DateTime.utc(2026, 11, 20);
      const recording = 'capture-test';
      const original = 'Delivery was Monday.';
      const revision = 'Fix note "$original" to Delivery was Tuesday.';
      const correction =
          'Correction for Orion review: We shipped on Tuesday, not Monday.';
      const noteLink = (meetingId: recording, noteId: 'delivery-note');

      await tester.runAsync(() async {
        if (fixtureOutput != null) {
          Future<void> loadFont(String family, List<String> paths) async {
            final loader = FontLoader(family);
            for (final path in paths) {
              loader.addFont(
                File(path).readAsBytes().then(ByteData.sublistView),
              );
            }
            await loader.load();
          }

          await loadFont('DejaVu Sans', [
            '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
            '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
          ]);
          await loadFont('MaterialIcons', [
            'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
          ]);
        }
        root = await Directory.systemTemp.createTemp('agp-correction-send-');
        controller = await DesktopController.open(root);
        await controller.memory.ingestMeetingSource(
          Meeting(
            id: 'orion',
            title: 'Orion review',
            startedAt: time,
            timezone: 'UTC',
          ),
          SourceInput(
            eventId: 'seed-original',
            sourceId: 'orion-transcript',
            revision: 1,
            kind: SourceKind.transcript,
            content: original,
            meetingId: 'orion',
            recordedAt: time,
            ingestedAt: time,
            finalized: true,
          ),
        );
        controller.notes.startCapture(recording, time);
        controller.notes.addUser(
          recording,
          noteLink.noteId,
          original,
          anchor: const RecordingNoteAnchor(
            'initial',
            'microphone',
            96000,
            48000,
          ),
        );
        controller.notes.finishEpoch(recording, 'initial', {
          'microphone': 144000,
        });
        controller.notes.endCapture(recording, 1, 3000, interrupted: false);
        originalRecap = controller.notes
            .pendingEvents()
            .singleWhere((event) => event.phase == 'recap')
            .text;
        await controller.refresh();
      });
      addTearDown(() async {
        await controller.close();
        await root.delete(recursive: true);
      });
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<void> mount() => tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: AgpApp(controller: controller),
        ),
      );
      await mount();

      Future<SavedTurn> send(String message) async {
        final count = controller.turns.length;
        await tester.enterText(find.byType(TextField), message);
        await tester.pump();
        final send = find.widgetWithText(FilledButton, 'Send');
        expect(send, findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(send);
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (controller.busy || controller.turns.length <= count) {
            if (DateTime.now().isAfter(deadline)) {
              throw StateError('Send did not finish: ${controller.error}');
            }
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        });
        await tester.pumpAndSettle();
        expect(controller.turns.last.status, RunStatus.succeeded);
        return controller.turns.last;
      }

      final clarification = await send(
        'Actually, delivery was Tuesday, not Monday.',
      );
      expect(clarification.answer!['text'], contains('Which meeting'));
      expect(controller.notes.correctionsFor(['orion', recording]), isEmpty);

      final revised = await send(revision);
      expect(revised.noteLinks.single, noteLink);
      final revisedNote = controller.notes.readNote(noteLink)!;
      expect(revisedNote.text, 'Delivery was Tuesday.');
      expect(revisedNote.milliseconds, 2000);
      expect(revisedNote.correctionRunId, revised.runId);
      expect(revisedNote.correctedAt, isNotNull);

      final saved = await send(correction);
      final factLink = saved.noteLinks.single;
      expect(factLink.meetingId, 'orion');
      final fact = controller.notes.readNote(factLink)!;
      expect(fact.author, 'user');
      expect(fact.correctedAt, isNotNull);
      expect(fact.correctionRunId, saved.runId);
      expect(fact.milliseconds, isNull);
      expect(fact.citation, isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await controller.close();
        controller = await DesktopController.open(root);
      });
      await mount();
      expect(
        controller.notes.readNote(noteLink)!.correctionRunId,
        revised.runId,
      );
      expect(controller.notes.readNote(factLink)!.correctionRunId, saved.runId);

      expect((await send(revision)).noteLinks.single, noteLink);
      expect((await send(correction)).noteLinks.single, factLink);
      expect(
        controller.notes.readNote(noteLink)!.correctedAt,
        revisedNote.correctedAt,
      );
      expect(
        controller.notes.readNote(factLink)!.correctedAt,
        fact.correctedAt,
      );
      expect(controller.notes.list('orion'), hasLength(1));
      expect(controller.notes.list(recording), hasLength(1));

      final discovered = await send('Show my corrections for Orion review');
      expect(discovered.noteLinks.single, factLink);
      expect(find.text('Your meeting corrections'), findsOneWidget);
      expect(find.text(fact.text), findsOneWidget);
      await tester.tap(find.text('Open correction note').first);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('Corrected by you in chat'), findsOneWidget);

      expect(find.text('Note ID ${factLink.noteId}'), findsOneWidget);
      if (fixtureOutput != null) {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$fixtureOutput/correction-note-from-send.png')
                .writeAsBytes(data!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
      await tester.tap(find.text('Close').last);
      await tester.pumpAndSettle();

      // The manual postmeeting editor uses the same workspace and note links.
      await tester.tap(find.text('Open correction note').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Add a meeting note'),
        'Manual follow-up.',
      );
      await tester.tap(find.text('Save note'));
      await tester.pumpAndSettle();
      expect(controller.notes.list('orion').first.text, 'Manual follow-up.');
      expect(controller.notes.list('orion').first.milliseconds, isNull);

      await tester.runAsync(() async {
        expect(
          (await controller.memory.readSource('orion-transcript'))!
              .input
              .content,
          original,
        );
        final activities = await controller.chat.replay(
          branchId: DesktopController.branch,
        );
        final recordingEvents = activities
            .map((event) => event.data)
            .whereType<MeetingActivity>();
        expect(recordingEvents, hasLength(3));
        expect(
          recordingEvents
              .singleWhere(
                (activity) =>
                    activity.kind == MeetingActivityKind.recordingRecap,
              )
              .recordingText,
          originalRecap,
        );
        expect(controller.configuration, isNull);
        final db = sqlite3.open(
          '${root.path}/chat.sqlite',
          mode: OpenMode.readOnly,
        );
        try {
          expect(
            db
                .select(
                  'SELECT count(*) AS count FROM runs WHERE withhold_context=1',
                )
                .single['count'],
            6,
          );
        } finally {
          db.close();
        }
        expect(
          root.listSync().where((file) => file.path.contains('/request-')),
          isEmpty,
        );
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('precise passage correction uses its validated source and can appear with an answer', () async {
    final root = await Directory.systemTemp.createTemp(
      'agp-correction-passage-',
    );
    final notes = DesktopNotes.open(root);
    final memory = MemoryStore.open(File('${root.path}/memory.sqlite'));
    addTearDown(() async {
      notes.close();
      await memory.close();
      await root.delete(recursive: true);
    });
    final date = DateTime.utc(2026, 11, 20);
    final meeting = Meeting(
      id: 'orion',
      title: 'Orion review',
      startedAt: date,
      timezone: 'UTC',
    );
    const original = 'We shipped Monday.';
    await memory.ingestMeetingSource(
      meeting,
      SourceInput(
        eventId: 'seed',
        sourceId: 'section',
        revision: 1,
        kind: SourceKind.transcript,
        content: original,
        meetingId: meeting.id,
        recordedAt: date,
        ingestedAt: date,
        finalized: true,
        startMs: 9000,
        endMs: 11000,
      ),
    );
    final ref = SourceRef(
      sourceId: 'section',
      revision: 1,
      startUtf16: 0,
      endUtf16: original.length,
    );
    final router = DesktopNoteCorrections(notes, memory, [meeting]);
    Future<NoteChatResponse> respond(String runId, List<SourceRef> evidence) =>
        router.respond(
          NoteChatRequest.parse(
            'Correction for this passage: We shipped Tuesday.',
          )!,
          runId: runId,
          selectedMeetingId: null,
          activeRecordingId: null,
          previousNote: null,
          retryNote: null,
          previousEvidence: evidence,
          isCancelled: () => false,
        );
    expect((await respond('ambiguous', [])).links, isEmpty);
    final saved = (await respond('origin', [ref])).links.single;
    expect((await respond('origin', [ref])).links.single, saved);
    final note = notes.readNote(saved)!;
    expect(note.milliseconds, 9000);
    expect(note.citation!.toJson(), ref.toJson());
    expect(await router.matchingAnswer('What did we decide?', [ref]), [saved]);
    expect(await router.matchingAnswer('What happened in Orion review?', []), [
      saved,
    ]);
    final recordingRequest = NoteChatRequest.parse(
      'Correction for this recording: We shipped Tuesday.',
    )!;
    final links = <NoteLink>[];
    for (final id in ['capture-1', 'capture-2']) {
      notes.startCapture(id, date);
      final response = await router.respond(
        recordingRequest,
        runId: id,
        selectedMeetingId: null,
        activeRecordingId: id,
        previousNote: null,
        retryNote: null,
        previousEvidence: [],
        isCancelled: () => false,
      );
      links.add(response.links.single);
    }
    expect(links.map((link) => link.meetingId), ['capture-1', 'capture-2']);
    expect(links.map((link) => link.noteId).toSet(), hasLength(2));
    expect(
      links.map(notes.readNote).every((note) => note!.milliseconds == null),
      isTrue,
    );
  });
}
