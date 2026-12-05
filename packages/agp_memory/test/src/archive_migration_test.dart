import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _sourceId = 'migration-transcript';
const _oldText = '🔭 Reserve the observatory for Monday.';
const _currentText = '🔭 Reserve the observatory for Thursday.';

void main() {
  late File file;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('agp-archive-migration-');
    addTearDown(() => dir.deleteSync(recursive: true));
    file = File('${dir.path}/memory.sqlite');
  });

  for (final format in [1, 2, 3, 4]) {
    test('opens a notebook written in format $format', () async {
      final original = sqlite3.open(file.path);
      late final int originalSequence;
      try {
        original.execute(
          File('test/fixtures/migration_format$format.sql').readAsStringSync(),
        );
        expect(
          original.select('PRAGMA user_version').single['user_version'],
          format,
        );
        originalSequence =
            original
                    .select('SELECT sequence FROM store_meta')
                    .single['sequence']
                as int;
      } finally {
        original.close();
      }

      final store = MemoryStore.open(file);
      late final SourceRef citation;
      late final int openedSequence;
      try {
        openedSequence = await store.sequence;
        expect(
          openedSequence,
          originalSequence + (format < archiveFormatVersion ? 1 : 0),
        );
        for (final (revision, text) in [(1, _oldText), (2, _currentText)]) {
          final transcript = (await store.readSource(
            _sourceId,
            revision: revision,
          ))!.input;
          expect(transcript.content, text);
          expect(transcript.meetingId, 'migration-meeting');
          expect(transcript.speakerLabel, 'Maya');
          expect((transcript.startMs, transcript.endMs), (4500, 8700));
        }
        final hits = await store.searchChunks(
          ChunkSearchRequest(query: 'observatory Thursday'),
        );
        final hit = hits.passages.single;
        expect(hit.ref.sourceId, _sourceId);
        expect(hit.ref.revision, 2);
        expect(hit.text, _currentText);
        expect(
          await store.readCitedPassage(hit.ref),
          isA<SourcePassage>().having(
            (span) => span.text,
            'text',
            _currentText,
          ),
        );
        expect(
          (await store.searchChunks(
            ChunkSearchRequest(query: 'Monday'),
          )).passages,
          isEmpty,
        );

        const quote = 'observatory for Thursday';
        final start = _currentText.indexOf(quote);
        citation = SourceRef(
          sourceId: _sourceId,
          revision: 2,
          startUtf16: start,
          endUtf16: start + quote.length,
        );
        expect((await store.readCitedPassage(citation))?.text, quote);
      } finally {
        await store.close();
      }

      final upgraded = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        expect(
          upgraded.select('PRAGMA user_version').single['user_version'],
          archiveFormatVersion,
        );
        expect(
          upgraded
              .select(
                "SELECT version FROM derived_indexes WHERE name = 'format'",
              )
              .single['version'],
          '$archiveFormatVersion',
        );
        expect(
          upgraded.select(
            "SELECT name FROM sqlite_schema WHERE name IN "
            "('source_chunks', 'chunk_fts', 'embedding_manifests', 'embedding_chunks')",
          ),
          isEmpty,
        );
      } finally {
        upgraded.close();
      }

      final reopened = MemoryStore.open(file);
      try {
        expect(await reopened.sequence, openedSequence);
        final passage = await reopened.readCitedPassage(citation);
        expect(passage?.source.toJson(), citation.toJson());
        expect(passage?.text, 'observatory for Thursday');
      } finally {
        await reopened.close();
      }
    });
  }

  test('format 5 adds names without rebuilding the existing indexes', () async {
    final initial = sqlite3.open(file.path);
    try {
      initial.execute(
        File('test/fixtures/migration_format4.sql').readAsStringSync(),
      );
    } finally {
      initial.close();
    }
    final original = MemoryStore.open(file);
    final sequence = await original.sequence;
    await original.close();
    final raw = sqlite3.open(file.path);
    try {
      raw.execute("""
        DROP TABLE meeting_speaker_names;
        ALTER TABLE retrieval_chunks DROP COLUMN speaker_names;
        UPDATE derived_indexes SET version='5' WHERE name='format';
        PRAGMA user_version = 5;
      """);
    } finally {
      raw.close();
    }

    final migrated = MemoryStore.open(file);
    try {
      expect(await migrated.sequence, sequence);
      final before = (await migrated.searchChunks(
        ChunkSearchRequest(query: 'observatory'),
      )).passages.single;
      await migrated.setSpeakerName(
        'migration-meeting',
        importedTranscriptTrack,
        'Maya',
        'Sara',
      );
      final after = (await migrated.searchChunks(
        ChunkSearchRequest(query: 'Sara'),
      )).passages.single;
      expect(after.ref.toJson(), before.ref.toJson());
      expect(after.speakers, ['Sara (Maya)']);
    } finally {
      await migrated.close();
    }
  });

  test(
    'read-only opening leaves an older notebook available for migration',
    () async {
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          File('test/fixtures/migration_format3.sql').readAsStringSync(),
        );
      } finally {
        raw.close();
      }
      final before = file.readAsBytesSync();
      final reader = MemoryStore.withExecutor(
        NativeDatabase.opened(
          sqlite3.open(file.path, mode: OpenMode.readOnly),
          enableMigrations: false,
        ),
        readOnly: true,
      );
      try {
        await expectLater(
          reader.sequence,
          throwsA(
            isA<MemoryException>().having(
              (error) => error.code,
              'code',
              'archive_read_only',
            ),
          ),
        );
      } finally {
        await reader.close();
      }
      expect(file.readAsBytesSync(), before);
    },
  );
}
