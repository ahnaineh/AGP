import 'dart:io';

import 'package:agp/desktop_notes.dart';
import 'package:agp/desktop_notes_actions.dart';
import 'package:agp/desktop_notes_timeline.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late DesktopNotes notes;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('agp-notes-');
    notes = DesktopNotes.open(root);
  });
  tearDown(() async {
    notes.close();
    await root.delete(recursive: true);
  });

  test('repeating an addition conflicts after the user edits the note', () {
    final original = notes.applyCorrection(
      runId: 'original#0',
      meetingId: 'planning',
      text: 'Thursday',
    );
    notes.edit('planning', original.noteId, 'Friday');
    for (final id in ['repeat#0', 'original#0']) {
      expect(
        () => notes.applyCorrection(
          runId: id,
          meetingId: 'planning',
          text: 'Thursday',
        ),
        throwsStateError,
      );
    }
    expect(notes.list('planning').single.text, 'Friday');
    expect(notes.hasCorrectionsFromTurn('repeat'), isFalse);
  });

  test('first frame anchor survives edits and pause while an unretained tail does not', () {
    notes.startCapture('capture-one', DateTime.utc(2026));
    notes.addUser(
      'capture-one',
      'first',
      'First note',
      anchor: const RecordingNoteAnchor('initial', 'microphone', 96000, 48000),
    );
    notes.finishEpoch('capture-one', 'initial', {'microphone': 120000});
    notes.addUser('capture-one', 'paused', 'While paused');
    notes.addUser(
      'capture-one',
      'late',
      'Late',
      anchor: const RecordingNoteAnchor(
        'resume-1',
        'microphone',
        264000,
        48000,
      ),
    );
    notes.finishEpoch('capture-one', 'resume-1', {'microphone': 240000});
    notes.endCapture('capture-one', 2, 5000, interrupted: true);
    notes.edit('capture-one', 'first', 'Edited note');
    notes.addUser(
      'capture-one',
      'first',
      'First note',
      anchor: const RecordingNoteAnchor('initial', 'microphone', 96000, 48000),
    );
    notes.close();
    notes = DesktopNotes.open(root);
    final byId = {for (final note in notes.list('capture-one')) note.id: note};
    expect(byId['first']!.text, 'Edited note');
    expect(byId['first']!.milliseconds, 2000);
    expect(byId['paused']!.milliseconds, isNull);
    expect(byId['paused']!.anchorUnavailable, isFalse);
    expect(byId['late']!.milliseconds, isNull);
    expect(byId['late']!.anchorUnavailable, isTrue);
    expect(
      () => notes.edit('capture-two', 'first', 'Wrong meeting'),
      throwsStateError,
    );
  });

  test(
    'interrupted recovery and lifecycle append retry are idempotent',
    () async {
      notes.startCapture('capture-one', DateTime.utc(2026));
      notes.addUser(
        'capture-one',
        'unsettled',
        'Before interruption',
        anchor: const RecordingNoteAnchor(
          'initial',
          'microphone',
          96000,
          48000,
        ),
      );
      notes.recoverInterruptedCaptures();
      notes.recoverInterruptedCaptures();
      expect(notes.list('capture-one').single.anchorUnavailable, isTrue);
      final store = ChatStore.open(File('${root.path}/chat.sqlite'));
      addTearDown(store.close);
      final writer = await store.acquireWriter('test');
      await store.createConversation(
        writer,
        conversationId: 'chat',
        branchId: 'main',
        title: 'Chat',
      );
      final first = notes.pendingEvents().first;
      await store.recordMeetingActivity(
        writer,
        branchId: 'main',
        activity: MeetingActivity(
          eventId: 'capture-one-started',
          meetingId: first.meetingId,
          kind: MeetingActivityKind.recordingStarted,
          occurredAt: DateTime.parse(first.occurredAt),
          recordingText: first.text,
        ),
      );
      await flushRecordingTimeline(notes, store, writer, 'main');
      await flushRecordingTimeline(notes, store, writer, 'main');
      final activities = (await store.replay(branchId: 'main'))
          .map((event) => event.data)
          .whereType<MeetingActivity>()
          .toList();
      expect(activities.map((item) => item.kind), [
        MeetingActivityKind.recordingStarted,
        MeetingActivityKind.recordingEnded,
        MeetingActivityKind.recordingRecap,
      ]);
      expect(activities[1].recordingText, contains('end time is unavailable'));
      expect(notes.pendingEvents(), isEmpty);
    },
  );

  test('assistant note follows the current citation meeting and dedupes exact passage', () async {
    final store = MemoryStore.open(File('${root.path}/memory.sqlite'));
    addTearDown(store.close);
    final time = DateTime.utc(2026);
    await store.ingestMeetingSource(
      Meeting(
        id: 'actual',
        startedAt: time,
        title: 'Actual meeting',
        timezone: 'UTC',
      ),
      SourceInput(
        eventId: 'ingest',
        sourceId: 'source',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'The example is ready.',
        recordedAt: time,
        ingestedAt: time,
        finalized: true,
        meetingId: 'actual',
        startMs: 3000,
        endMs: 6000,
      ),
    );
    final ref = SourceRef(
      sourceId: 'source',
      revision: 1,
      startUtf16: 0,
      endUtf16: 21,
    );
    Future<void> save() => saveCitedAssistantNote(
      notes: notes,
      memory: store,
      runId: 'run-1',
      answer: 'Example ready.',
      ref: ref,
    );
    await save();
    await save();
    expect(notes.list('actual').single.author, 'assistant');
    expect(notes.list('actual').single.milliseconds, 3000);
    expect(notes.list('actual').single.citation!.endUtf16, 21);
    expect(notes.list('other'), isEmpty);

    notes.startCapture('live', time);
    notes.addAssistant(
      'live',
      'run-1',
      'Example ready.',
      anchor: const RecordingNoteAnchor('initial', 'microphone', 4800, 48000),
    );
    notes.addAssistant(
      'live',
      'run-1',
      'Example ready.',
      anchor: const RecordingNoteAnchor('initial', 'microphone', 9600, 48000),
    );
    expect(notes.list('live').single.milliseconds, 100);
  });
}
