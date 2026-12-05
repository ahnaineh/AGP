import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final _when = DateTime.utc(2026, 12, 1, 12);

Meeting _meeting(String id) =>
    Meeting(id: id, title: id, startedAt: _when, timezone: 'UTC');

SourceInput _turn(
  String id,
  String meeting, {
  String? label = 'Speaker 2',
  String text = 'The budget increased by twelve percent.',
  int revision = 1,
  bool timed = true,
}) => SourceInput(
  eventId: '$id/$revision',
  sourceId: id,
  revision: revision,
  kind: SourceKind.transcript,
  content: text,
  recordedAt: _when,
  ingestedAt: _when,
  finalized: true,
  meetingId: meeting,
  speakerLabel: label,
  startMs: timed ? 1000 : null,
  endMs: timed ? 2000 : null,
  reason: revision == 1 ? null : 'Corrected the transcript.',
  replaces: revision == 1
      ? []
      : [SourceRef(sourceId: id, revision: revision - 1)],
);

void main() {
  test(
    'set, reset and reopen keep revisions, timestamps and exact evidence',
    () async {
      final dir = Directory.systemTemp.createTempSync('agp-speaker-names-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/memory.sqlite');
      var now = _when;
      final store = MemoryStore.open(file, clock: () => now);
      final source = _turn('turn', 'm');
      try {
        await store.ingestMeetingSource(_meeting('m'), source);
        final before = (await store.searchChunks(
          ChunkSearchRequest(query: 'budget'),
        )).passages.single;
        final evidence = (await store.readCitedPassage(before.ref))!.toJson();
        expect(
          (await store.searchChunks(
            ChunkSearchRequest(query: 'Sara'),
          )).passages,
          isEmpty,
        );
        expect(await store.findSources('Sara'), isEmpty);
        expect(
          (await store.findSources('Speaker 2')).single.input.sourceId,
          'turn',
        );
        await store.setSpeakerName(
          'm',
          importedTranscriptTrack,
          ' SPEAKER 2 ',
          '  Sara  ',
        );
        expect(
          (await store.speakerNames(
            'm',
          )).forTrack(importedTranscriptTrack).nameFor('speaker 2'),
          'Sara',
        );
        final after = (await store.searchChunks(
          ChunkSearchRequest(
            query: 'what did Sara say about the budget?',
            speakers: {' sara '},
          ),
        )).passages.single;
        expect(after.speakers, ['Sara (Speaker 2)']);
        for (final speaker in ['Speaker 2', 'Sara (Speaker 2)']) {
          final filtered = (await store.searchChunks(
            ChunkSearchRequest(query: 'budget', speakers: {speaker}),
          )).passages.single;
          expect(filtered.ref.toJson(), before.ref.toJson());
        }
        expect(after.ref.toJson(), before.ref.toJson());
        expect(after.text, before.text);
        expect((await store.readCitedPassage(after.ref))!.toJson(), evidence);
        expect(
          (await store.readSource('turn'))!.input.toJson(),
          source.toJson(),
        );
        expect((await store.findSources('SaRa')).single.input.sourceId, 'turn');
        now = now.add(const Duration(seconds: 1));
        await store.setSpeakerName(
          'm',
          importedTranscriptTrack,
          'Speaker 2',
          null,
        );
        expect((await store.speakerNames('m')).isEmpty, isTrue);
        expect(
          (await store.searchChunks(
            ChunkSearchRequest(query: 'Sara'),
          )).passages,
          isEmpty,
        );
        expect(await store.findSources('Sara'), isEmpty);
        expect(
          (await store.findSources('Speaker 2')).single.input.sourceId,
          'turn',
        );
        expect(
          (await store.searchChunks(
            ChunkSearchRequest(query: 'budget'),
          )).passages.single.speakers,
          before.speakers,
        );
      } finally {
        await store.close();
      }

      final db = sqlite3.open(file.path);
      try {
        final row = db.select('SELECT * FROM meeting_speaker_names').single;
        expect(row['display_name'], isNull);
        expect(row['revision'], 2);
        expect(row['created_at'], _when.microsecondsSinceEpoch);
        expect(row['updated_at'], now.microsecondsSinceEpoch);
      } finally {
        db.close();
      }

      final reopened = MemoryStore.open(file);
      try {
        await reopened.setSpeakerName(
          'm',
          importedTranscriptTrack,
          'Speaker 2',
          'Sara',
        );
        await reopened.deleteMeeting('m', byRetention: true);
        expect((await reopened.speakerNames('m')).isEmpty, isTrue);
        expect(await reopened.speakerNameSuggestions('other', ''), isEmpty);
      } finally {
        await reopened.close();
      }
      final check = sqlite3.open(file.path);
      try {
        expect(check.select('SELECT * FROM meeting_speaker_names'), isEmpty);
      } finally {
        check.close();
      }
    },
  );

  test(
    'suggestions deduplicate names and omit this meeting and withdrawn meetings',
    () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      for (final (id, name) in [
        ('a', 'Sara'),
        ('b', 'sara'),
        ('c', 'Caroline'),
        ('hidden', 'Samantha'),
        ('current', 'Sam'),
      ]) {
        await store.ingestMeetingSource(_meeting(id), _turn(id, id));
        await store.setSpeakerName(
          id,
          importedTranscriptTrack,
          'Speaker 2',
          ' $name ',
        );
      }
      await store.excludeSource('hidden', operationId: 'exclude');
      expect((await store.speakerNames('hidden')).isEmpty, isTrue);
      final suggestions = await store.speakerNameSuggestions('current', ' SA ');
      expect(suggestions.map((name) => name.toLowerCase()), ['sara']);
      await expectLater(
        store.setSpeakerName(
          'hidden',
          importedTranscriptTrack,
          'Speaker 2',
          'Zoe',
        ),
        throwsA(isA<MemoryException>()),
      );
      for (final name in ['', '  ', 'a' * 81, 'Sara\u0000', 'Sara\n']) {
        await expectLater(
          store.setSpeakerName('a', importedTranscriptTrack, 'Speaker 2', name),
          throwsArgumentError,
        );
      }
    },
  );

  test('microphone names never rename the same playback label', () async {
    final store = MemoryStore.inMemory();
    addTearDown(store.close);
    const mic = 'asr/m/microphone/initial/live/mono/0-0';
    const micAfterResume = 'asr/m/microphone/resumed/live/mono/1-0';
    const playback = 'asr/m/playbackStream/initial/live/mono/0-0';
    for (final source in [mic, micAfterResume, playback]) {
      await store.ingestMeetingSource(
        _meeting('m'),
        _turn(source, 'm', label: 'Speaker 1'),
      );
    }
    await store.setSpeakerName('m', 'microphone', 'Speaker 1', 'Sara');
    final hits = (await store.searchChunks(
      ChunkSearchRequest(query: 'Sara'),
    )).passages;
    expect(
      hits.map((hit) => hit.ref.sourceId),
      unorderedEquals([mic, micAfterResume]),
    );
    expect(
      hits.every((hit) => hit.speakers.single == 'Sara (Speaker 1)'),
      isTrue,
    );
    final original = (await store.searchChunks(
      ChunkSearchRequest(query: 'budget'),
    )).passages.singleWhere((hit) => hit.ref.sourceId == playback);
    expect(original.speakers, ['Speaker 1']);
    expect(
      (await store.findSources('Sara')).map((source) => source.input.sourceId),
      unorderedEquals([mic, micAfterResume]),
    );
    expect(
      (await store.meetingSummaries()).single.speakers,
      unorderedEquals(['Sara (Speaker 1)', 'Speaker 1']),
    );
    expect((await store.speakerNameSuggestions('another-meeting', 'Sa')), [
      'Sara',
    ]);
  });

  test('untimed plain text keeps its literal speaker prefixes', () async {
    final store = MemoryStore.inMemory();
    addTearDown(store.close);
    final plain = _turn(
      'plain',
      'm',
      label: null,
      timed: false,
      text: '[00:00:04] Speaker 2: Plain import text.',
    );
    await store.ingestMeetingSource(_meeting('m'), plain);
    await store.ingest(_turn('timed', 'm'));
    await store.setSpeakerName(
      'm',
      importedTranscriptTrack,
      'Speaker 2',
      'Sara',
    );

    final names = await store.speakerNames('m');
    expect(names.transcript(plain, plain.content), plain.content);
    final plainHit = (await store.searchChunks(
      ChunkSearchRequest(query: 'plain'),
    )).passages.single;
    expect(plainHit.displayText, plain.content);
    expect(plainHit.speakers, isNot(contains('Sara (Speaker 2)')));
    expect((await store.findSources('Sara')).single.input.sourceId, 'timed');
  });

  test(
    'imported labels and new revisions update keyword and speaker searches',
    () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      await store.ingestMeetingSource(
        _meeting('m'),
        _turn(
          'import',
          'm',
          label: null,
          text: '  Élodie: The budget stays flat.\nPat: I heard Élodie say so.',
        ),
      );
      await store.setSpeakerName('m', importedTranscriptTrack, 'ÉLODIE', 'Zoë');
      final hit = (await store.searchChunks(
        ChunkSearchRequest(query: 'Zoë', speakers: {'ZOË'}),
      )).passages.single;
      expect(hit.displayText, contains('Zoë (Élodie): The budget stays flat.'));
      expect(hit.displayText, contains('I heard Élodie say so.'));
      expect(
        (await store.meetingSummaries()).single.speakers,
        contains('Zoë (Élodie)'),
      );
      expect((await store.findSources('ZOË')).single.input.sourceId, 'import');
      await store.ingest(
        _turn(
          'import',
          'm',
          label: null,
          revision: 2,
          text: 'Élodie: The budget was revised.',
        ),
      );
      expect(
        (await store.searchChunks(
          ChunkSearchRequest(query: 'Zoë'),
        )).passages.single.ref.revision,
        2,
      );
    },
  );
}
