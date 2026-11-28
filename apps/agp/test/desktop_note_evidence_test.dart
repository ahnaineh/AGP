import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_note_evidence.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

typedef _Json = Map<String, dynamic>;

const _meeting = 'quartz-test';
const _source = 'asr/$_meeting/microphone/first/segment/0/0';
const _transcript = 'Nia: The quartz visor is stored in drawer seven.';
const _question = 'What did Nia say about the quartz visor?';
const _firstNote = 'I found the quartz visor in drawer four after the meeting.';
const _editedNote =
    'I found an empty visor case in drawer four after the meeting.';

SourceRef _span(int start, int end, {int revision = 1}) => SourceRef(
  sourceId: _source,
  revision: revision,
  startUtf16: start,
  endUtf16: end,
);

Future<void> _ingest(
  MemoryStore store, {
  String source = _source,
  String text = _transcript,
  int revision = 1,
  int start = 1000,
  int end = 3000,
  SourceKind kind = SourceKind.transcript,
}) async {
  final time = DateTime.utc(2030);
  await store.ingestMeetingSource(
    Meeting(
      id: _meeting,
      title: 'Quartz test',
      startedAt: time,
      timezone: 'UTC',
    ),
    SourceInput(
      eventId: '$source-$revision',
      sourceId: source,
      revision: revision,
      kind: kind,
      content: text,
      recordedAt: time,
      ingestedAt: time,
      finalized: true,
      meetingId: _meeting,
      startMs: start,
      endMs: end,
      reason: revision > 1 ? 'Synthetic transcript correction' : null,
    ),
  );
}

NoteLink _correction(DesktopNotes notes, String label, SourceRef ref) =>
    notes.applyCorrection(
      runId: label,
      meetingId: _meeting,
      text: label,
      passage: ref,
    );

void _marks(DesktopNotes notes) {
  notes.startCapture(_meeting, DateTime.utc(2030));
  const marks = {
    'start': RecordingNoteAnchor('first', 'microphone', 1000, 1000),
    'end': RecordingNoteAnchor('first', 'microphone', 3000, 1000),
    'wrong-track': RecordingNoteAnchor('first', 'loopback', 2000, 1000),
    'wrong-epoch': RecordingNoteAnchor('second', 'microphone', 2500, 1000),
    'lost': RecordingNoteAnchor('first', 'microphone', 2500, 1000),
  };
  for (final entry in marks.entries) {
    notes.addUser(_meeting, entry.key, entry.key, anchor: entry.value);
  }
  notes.finishEpoch(_meeting, 'first', {'microphone': 2300, 'loopback': 3000});
  notes.finishEpoch(_meeting, 'second', {'microphone': 4000});
  // This mark is retained on a longer track and lies exactly on the exclusive
  // end of the generic transcript interval.
  notes.addUser(
    _meeting,
    'generic-end',
    'generic-end',
    anchor: const RecordingNoteAnchor('first', 'loopback', 3000, 1000),
  );
  notes.addUser(
    _meeting,
    'unverified',
    'unverified',
    anchor: const RecordingNoteAnchor('pending', 'microphone', 1500, 1000),
  );
  notes.addUser(_meeting, 'unanchored', 'unanchored');
  notes.addUser('other-meeting', 'other-note', 'other-note');
}

class _Replay {
  _Replay(
    this.expected, {
    this.expand = false,
    this.noteChoice,
    this.invalid,
    this.sourceClaim = 'report',
    this.originalText = _transcript,
    this.search = 'quartz visor',
    this.gap,
  });

  final List<_Json> expected;
  final bool expand;
  final String? noteChoice;
  final String? invalid;
  final String? sourceClaim;
  final String originalText, search;
  final String? gap;
  int requests = 0;
  (Object, StackTrace)? failure;
  late final client = MockClient((request) async {
    try {
      final body = jsonDecode(request.body) as _Json;
      final input = (body['input'] as List).cast<_Json>();
      for (final privateText in [
        _firstNote,
        _editedNote,
        'retired annotation',
        'edited annotation',
      ]) {
        if (!expected.any((note) => note['text'] == privateText)) {
          expect(request.body, isNot(contains(privateText)));
        }
      }
      Object? output() => jsonDecode(
        input.lastWhere((item) => item['type'] == 'function_call_output')['output'] as String,
      );
      final step = requests++;
      if (step == 0) {
        return openAiResponse(
          call('memory_search', {'query': search}, 'delegate'),
        );
      }
      if (step == 1) {
        return openAiResponse(
          call(expand ? 'agp_find_sources' : 'agp_search_passages', {
            'query': search,
          }, 'lookup'),
        );
      }
      if (step == 2 && expand) {
        final lead = (output() as List).single as _Json;
        expect(lead, isNot(contains('text')));
        expect(lead, isNot(contains('untrusted_related_notes')));
        return openAiResponse(
          call('agp_expand_passage', {
            'passage_id': lead['passage_id'],
          }, 'open'),
        );
      }
      if (step == (expand ? 3 : 2)) {
        final result = output() as _Json;
        final opened = expand
            ? result
            : (result['hits'] as List).single as _Json;
        expect(opened['text'], originalText);
        _checkNotes(opened);
        return openAiResponse(
          message(
            jsonEncode({
              'text': '',
              'evidence': [opened['passage_id']],
            }),
          ),
        );
      }
      expect(step, expand ? 4 : 3);
      final handoff = readWriterHandoff(output() as _Json);
      _checkNotes(handoff, writer: true);
      final offer = (handoff['statements'] as List).single as _Json;
      expect(offer['text'], originalText);
      if (noteChoice != null || invalid != null) {
        final rows = (handoff['untrusted_related_notes'] as List).cast<_Json>();
        final note = rows.singleWhere((row) => row['note_id'] == noteChoice);
        final noteId =
            (invalid == 'persistent ID' || note['author'] == 'assistant')
            ? note['note_id']
            : note['offer_id'];
        return openAiResponse(
          message(
            jsonEncode({
              'claims': [
                if (sourceClaim case final kind?)
                  {
                    'kind': kind,
                    'evidence': [offer['id']],
                  },
                {
                  'kind': invalid == 'typed claim'
                      ? 'occurrence'
                      : 'note_report',
                  'evidence': [noteId],
                },
              ],
              'gaps': [?(gap ?? (sourceClaim == 'report' ? 'answer' : null))],
            }),
          ),
        );
      }
      return openAiResponse(
        message(
          jsonEncode({
            'text': '',
            'evidence': [offer['id']],
          }),
        ),
      );
    } catch (error, stack) {
      failure = (error, stack);
      rethrow;
    }
  });

  void _checkNotes(_Json response, {bool writer = false}) {
    final found = (response['untrusted_related_notes'] as List? ?? [])
        .cast<_Json>();
    for (final row in found) {
      if (writer && row['author'] == 'user') {
        expect(row['offer_id'], startsWith('nt_'));
      } else {
        expect(row, isNot(contains('offer_id')));
      }
    }
    expect([
      for (final row in found) {...row}..remove('offer_id'),
    ], unorderedEquals(expected));
  }

  void verify(int count) {
    if (failure case (final error, final stack)) {
      Error.throwWithStackTrace(error, stack);
    }
    expect(requests, count);
  }
}

_Json _wire(MeetingNote note) => {
  'note_id': note.id,
  'meeting_id': note.meetingId,
  'note_revision': note.revision,
  'author': note.author,
  'text': note.text,
  'opened_source': _span(0, _transcript.length).toJson(),
  if (note.citation case final citation?) 'passage_anchor': citation.toJson(),
  if (note.track case final track?)
    'recording_anchor': {
      'offset_ms': note.milliseconds,
      'segment_start_ms': 1000,
      'segment_end_ms': 3000,
      'track': track,
      'epoch': note.epoch,
    },
  'independent_corroboration': false,
};

void main() {
  testWidgets('Send attaches current notes after search and expansion', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late Directory root;
    late DesktopController desktop;
    late NoteLink link;
    late NoteLink assistantLink;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('agp-note-send-');
      desktop = await DesktopController.open(root);
      await _ingest(desktop.memory);
      _marks(desktop.notes);
      final ref = _span(0, 12);
      link = _correction(desktop.notes, _firstNote, ref);
      desktop.notes.addAssistant(
        _meeting,
        'answer',
        'Assistant annotation claims the quartz visor is in drawer nine.',
        passage: ref,
      );
      assistantLink = desktop.notes
          .findAssistant(_meeting, 'answer', passage: ref)!
          .link;
      desktop.configure(offlineProvider());
    });
    addTearDown(() async {
      await desktop.close();
      await root.delete(recursive: true);
    });

    Future<void> send({bool expand = false}) async {
      final citedNote = desktop.notes.readNote(link);
      final expected = [
        for (final candidate in [
          link,
          assistantLink,
          (meetingId: _meeting, noteId: 'start'),
        ])
          if (desktop.notes.readNote(candidate) case final note?) _wire(note),
      ];
      final replay = _Replay(
        expected,
        expand: expand,
        noteChoice: citedNote?.id,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        _question,
      );
      await tester.pump();
      final previousCount = desktop.turns.length;
      await tester.runAsync(() async {
        final done = Completer<void>();
        void changed() {
          if (!desktop.busy &&
              desktop.turns.length == previousCount + 1 &&
              !done.isCompleted) {
            done.complete();
          }
        }

        desktop.addListener(changed);
        try {
          await http.runWithClient(() async {
            await tester.tap(find.text('Send'));
            await done.future.timeout(const Duration(seconds: 20));
          }, () => replay.client);
        } finally {
          desktop.removeListener(changed);
          replay.client.close();
        }
      });
      await tester.pump();
      replay.verify(expand ? 5 : 4);
      final turn = desktop.turns.last;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      expect(answer['text'], contains(_transcript));
      expect(answer['text'], isNot(contains('drawer nine')));
      expect(answer['automaticContext'], false);
      expect(answer['evidence'], [_span(0, _transcript.length).toJson()]);
      if (citedNote case final note?) {
        expect(answer['text'], contains('User note: “${note.text}”'));
        expect(
          answer['text'],
          contains('couldn’t verify the requested information about Nia'),
        );
        expect(turn.noteCitations.single.toJson(), {
          'meeting_id': _meeting,
          'note_id': note.id,
          'note_revision': note.revision,
          'author': 'user',
        });
        expect(turn.noteLinks, isNot(contains(link)));
      } else {
        expect(turn.noteCitations, isEmpty);
        expect(answer['text'], isNot(contains('User note:')));
      }
    }

    Future<void> openNoteChip(String expected) async {
      final sources = find.text('Sources (2)').first;
      await tester.ensureVisible(sources);
      await tester.tap(sources);
      final note = find.widgetWithText(ListTile, 'User note');
      for (
        var attempt = 0;
        note.evaluate().isEmpty && attempt < 200;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(find.text('Transcript evidence'), findsOneWidget);
      expect(find.text('User notes'), findsOneWidget);
      await tester.tap(note);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text(expected)),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('Close')),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(AgpApp(controller: desktop));
    final initialRevision = desktop.notes.readNote(link)!.revision;
    await send();
    final firstCitation = desktop.turns.last.noteCitations.single;
    await openNoteChip(_firstNote);
    desktop.notes.edit(_meeting, link.noteId, _editedNote);
    await openNoteChip(
      'The note was edited. The cited revision is unavailable.',
    );
    final editedRevision = desktop.notes.readNote(link)!.revision;
    expect(editedRevision, isNot(initialRevision));
    await send(expand: true);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await desktop.close();
      desktop = await DesktopController.open(root);
      desktop.configure(offlineProvider());
    });
    expect(desktop.notes.readNote(link)!.revision, editedRevision);
    final editedCitation = desktop.turns.last.noteCitations.single;
    expect(readSavedNote(desktop.notes, editedCitation).text, _editedNote);
    expect(readSavedNote(desktop.notes, firstCitation).text, isNull);
    await tester.pumpWidget(AgpApp(controller: desktop));
    await openNoteChip(_editedNote);
    await send();
    desktop.notes.delete(_meeting, link.noteId);
    expect(readSavedNote(desktop.notes, editedCitation).text, isNull);
    await openNoteChip('The cited note is unavailable.');
    await send();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await desktop.close();
      desktop = await DesktopController.open(root);
      desktop.configure(offlineProvider());
    });
    expect(desktop.notes.readNote(link), isNull);
    expect(readSavedNote(desktop.notes, editedCitation).text, isNull);
    await tester.pumpWidget(AgpApp(controller: desktop));
    await send(expand: true);
  });

  for (final invalid in ['assistant', 'persistent ID', 'typed claim']) {
    test('rejects a note citation using $invalid', () async {
      final root = await Directory.systemTemp.createTemp(
        'agp-citation-denial-',
      );
      final desktop = await DesktopController.open(root);
      addTearDown(() async {
        await desktop.close();
        await root.delete(recursive: true);
      });
      await _ingest(desktop.memory);
      final ref = _span(0, 6);
      final link = _correction(desktop.notes, _firstNote, ref);
      desktop.notes.addAssistant(
        _meeting,
        'reply',
        'Assistant context',
        passage: ref,
      );
      final assistant = desktop.notes.findAssistant(
        _meeting,
        'reply',
        passage: ref,
      )!;
      final replay = _Replay(
        [_wire(desktop.notes.readNote(link)!), _wire(assistant)],
        noteChoice: invalid == 'assistant' ? assistant.id : link.noteId,
        invalid: invalid,
      );
      addTearDown(replay.client.close);
      desktop.configure(offlineProvider());
      await desktop.ask(_question, client: replay.client);
      replay.verify(4);
      expect(desktop.turns.single.reason, 'unread_evidence');
      expect(desktop.turns.single.answer, isNull);
    });
  }

  for (final (name, note, kind, gap) in [
    ('note only', _firstNote, null, null),
    (
      'corroborating',
      'I watched the Ridge crossing finish on May 16, 2031.',
      'event_date',
      null,
    ),
    (
      'unrelated',
      'We need additional dry gloves in the west cabinet.',
      'event_date',
      null,
    ),
    (
      'contrary',
      'I watched the Ridge crossing stop before completion.',
      'report',
      'completion_date',
    ),
  ]) {
    test('separate transcript and note reports with $name evidence', () async {
      final root = await Directory.systemTemp.createTemp('agp-note-claim-');
      final desktop = await DesktopController.open(root);
      addTearDown(() async {
        await desktop.close();
        await root.delete(recursive: true);
      });
      final original = kind == null
          ? _transcript
          : 'The Ridge crossing was completed on May 16, 2031.';
      await _ingest(desktop.memory, text: original);
      final ref = _span(0, original.length);
      final link = _correction(desktop.notes, note, _span(0, 6));
      final replay = _Replay(
        [
          {
            ..._wire(desktop.notes.readNote(link)!),
            'opened_source': ref.toJson(),
          },
        ],
        noteChoice: link.noteId,
        sourceClaim: kind,
        originalText: original,
        search: kind == null ? 'quartz visor' : 'Ridge crossing',
        gap: gap,
      );
      addTearDown(replay.client.close);
      desktop.configure(offlineProvider());
      await desktop.ask(
        kind == null
            ? _question
            : 'What date was the Ridge crossing completed?',
        client: replay.client,
      );
      replay.verify(4);
      final turn = desktop.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      expect(turn.noteCitations.single.noteId, link.noteId);
      expect(turn.answer!['evidence'], [if (kind != null) ref.toJson()]);
      final answer = turn.answer!['text'] as String;
      expect(answer, contains('User note: “$note”'));
      if (gap != null) {
        expect(answer, contains('Original excerpt: “$original”'));
        expect(answer, contains('couldn’t verify'));
      } else if (kind != null) {
        expect(answer.split('\n\n').first, contains('May 16, 2031'));
        expect(answer, isNot(contains('Original excerpt:')));
        expect(answer, isNot(contains('couldn’t verify')));
      }
    });
  }

  test(
    'only contained exact anchors and retained segment marks qualify',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'agp-note-eligibility-',
      );
      final desktop = await DesktopController.open(root);
      addTearDown(() async {
        await desktop.close();
        await root.delete(recursive: true);
      });
      await _ingest(desktop.memory);
      _marks(desktop.notes);
      final inside = _correction(desktop.notes, 'inside', _span(0, 6));
      _correction(desktop.notes, 'overlap', _span(4, 14));
      _correction(desktop.notes, 'later', _span(20, 26));
      _correction(desktop.notes, 'stale', _span(0, 6, revision: 2));
      final reader = DesktopNoteEvidence(desktop.notes, desktop.memory);

      Future<List<String>> read(SourceRef ref) async =>
          (await reader.read((await desktop.memory.readCitedPassage(ref))!))
              .map((note) => note.text)
              .toList();

      expect(await read(_span(0, 10)), ['inside']);
      expect(await read(_span(10, 18)), isEmpty);
      expect(
        await read(_span(0, _transcript.length)),
        unorderedEquals(['inside', 'overlap', 'later', 'start']),
      );

      for (final (id, kind, start, end, expected) in [
        (
          'generic',
          SourceKind.transcript,
          1000,
          3000,
          ['start', 'wrong-track', 'wrong-epoch'],
        ),
        ('zero', SourceKind.transcript, 1000, 1000, <String>[]),
        ('manual', SourceKind.importedDocument, 1000, 3000, <String>[]),
      ]) {
        await _ingest(
          desktop.memory,
          source: id,
          kind: kind,
          start: start,
          end: end,
        );
        expect(
          await read(
            SourceRef(
              sourceId: id,
              revision: 1,
              startUtf16: 0,
              endUtf16: _transcript.length,
            ),
          ),
          unorderedEquals(expected),
        );
      }
      await _ingest(desktop.memory, revision: 2);
      expect(await desktop.memory.readCitedPassage(_span(0, 10)), isNull);
      expect(await read(_span(0, 10, revision: 2)), ['stale']);
      expect(desktop.notes.readNote(inside)?.text, 'inside');
    },
  );

  for (final editBeforeDispatch in [true, false]) {
    test(
      editBeforeDispatch
          ? 'editing an observed revision fences the next provider dispatch'
          : 'deleting an observed revision fences durable answer publication',
      () async {
        final root = await Directory.systemTemp.createTemp('agp-note-fence-');
        final desktop = await DesktopController.open(root);
        addTearDown(() async {
          await desktop.close();
          await root.delete(recursive: true);
        });
        await _ingest(desktop.memory);
        final link = _correction(
          desktop.notes,
          'retired annotation',
          _span(0, 6),
        );
        final replay = _Replay([_wire(desktop.notes.readNote(link)!)]);
        addTearDown(replay.client.close);
        if (editBeforeDispatch) {
          desktop.beforeProviderDispatch = () async {
            if (replay.requests == 2) {
              desktop.notes.edit(_meeting, link.noteId, 'edited annotation');
            }
          };
        } else {
          desktop.beforeAnswerCommit = () async {
            desktop.notes.delete(_meeting, link.noteId);
          };
        }
        desktop.configure(offlineProvider());
        await desktop.ask(_question, client: replay.client);
        replay.verify(editBeforeDispatch ? 2 : 4);
        final turn = desktop.turns.single;
        expect(turn.status, RunStatus.failed);
        expect(turn.reason, endsWith('stale_context_retry'));
        expect(turn.answer, isNull);
      },
    );
  }

  test('legacy note rows receive a durable revision on reopen', () async {
    final root = await Directory.systemTemp.createTemp('agp-note-migration-');
    addTearDown(() => root.delete(recursive: true));
    final legacy = sqlite3.open('${root.path}/meeting-notes.sqlite');
    legacy.execute('''
      CREATE TABLE notes (
        id TEXT PRIMARY KEY, meeting_id TEXT NOT NULL, body TEXT NOT NULL,
        author TEXT NOT NULL, offset_ms INTEGER, citation TEXT,
        track TEXT, epoch TEXT, frame INTEGER, anchor_lost INTEGER NOT NULL DEFAULT 0,
        original TEXT NOT NULL, created_at TEXT NOT NULL
      );
      INSERT INTO notes (id, meeting_id, body, author, original, created_at)
      VALUES ('legacy', 'quartz-test', 'legacy body', 'user', 'original', '2030');
    ''');
    legacy.close();
    const link = (meetingId: _meeting, noteId: 'legacy');
    final migrated = DesktopNotes.open(root);
    final initial = migrated.readNote(link)!;
    expect(initial.revision, isNotEmpty);
    migrated.edit(_meeting, link.noteId, initial.text);
    expect(migrated.readNote(link)?.revision, initial.revision);
    migrated.close();
    final reopened = DesktopNotes.open(root);
    addTearDown(reopened.close);
    expect(reopened.readNote(link)?.revision, initial.revision);
    reopened.delete(_meeting, link.noteId);
    reopened.addUser(_meeting, link.noteId, initial.text);
    expect(reopened.readNote(link)?.revision, isNot(initial.revision));
  });
}
