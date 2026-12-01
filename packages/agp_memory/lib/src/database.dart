import 'dart:convert';

import 'package:drift/drift.dart';

import 'chunking.dart';

part 'database.g.dart';

@DriftDatabase(include: {'store.drift'})
class MemoryDatabase extends _$MemoryDatabase {
  MemoryDatabase(super.executor);

  @override
  int get schemaVersion => 8;

  Future<void> _initializeArchiveIdentity() => customStatement(
    'INSERT INTO archive_identity VALUES (1, lower(hex(randomblob(16))))',
  );

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('INSERT INTO store_meta (id) VALUES (1)');
      await _initializeArchiveIdentity();
    },
    onUpgrade: (m, from, to) async {
      if (from >= 1 && from < 8 && to == 8) {
        if (from == 1) {
          await m.createTable(embeddingProfiles);
          await m.createTable(embeddingGenerations);
          await m.createTable(embeddingVectors);
          await m.createTable(embeddingActive);
          await m.createIndex(embeddingVectorsBySource);
        }
        if (from < 3) {
          await m.createTable(embeddingManifests);
          await m.createTable(embeddingChunks);
          await m.createIndex(embeddingManifestsBySource);
        }
        if (from < 4) await m.createTable(synthesisState);
        if (from < 5) await m.createTable(synthesisProgress);
        if (from < 6) {
          await m.createTable(archiveIdentity);
          await _initializeArchiveIdentity();
        }
        if (from < 7) await m.createTable(synthesisStageAdmissions);
        await m.createTable(sourceChunks);
        await m.create(chunkFts);
        await backfillChunks();
      } else {
        throw StateError('No migration exists from schema $from to $to');
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );

  /// Chunk every retained source revision; index the current active ones.
  Future<void> backfillChunks() async {
    final rows = await customSelect(
      'SELECT v.source_id, v.revision, v.payload, h.revision AS head, h.state '
      'FROM source_versions v JOIN source_heads h ON h.id = v.source_id',
    ).get();
    for (final row in rows) {
      final payload = jsonDecode(row.read<String>('payload')) as Map;
      await writeChunks(
        row.read<String>('source_id'),
        row.read<int>('revision'),
        chunkSource(
          payload['content'] as String,
          speakerLabel: payload['speaker_label'] as String?,
          baseOffsetMs: payload['start_ms'] as int?,
          baseEndMs: payload['end_ms'] as int?,
        ),
        indexed:
            row.read<String>('state') == 'active' &&
            row.read<int>('head') == row.read<int>('revision'),
      );
    }
  }

  Future<void> writeChunks(
    String sourceId,
    int revision,
    List<SourceChunk> chunks, {
    required bool indexed,
  }) async {
    for (final c in chunks) {
      await customStatement(
        'INSERT OR REPLACE INTO source_chunks VALUES (?,?,?,?,?,?,?,?,?)',
        [
          sourceId,
          revision,
          c.index,
          c.startChar,
          c.endChar,
          c.offsetStartMs,
          c.offsetEndMs,
          encodeSpeakers(c.speakers),
          c.text,
        ],
      );
      if (indexed) {
        await customStatement(
          'INSERT INTO chunk_fts(body,speakers,source_id,revision,chunk_index) VALUES (?,?,?,?,?)',
          [c.text, c.speakers.join(' '), sourceId, revision, c.index],
        );
      }
    }
  }
}
