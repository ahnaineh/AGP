import 'package:drift/drift.dart';

import 'chunking.dart';

part 'database.g.dart';

@DriftDatabase(include: {'store.drift'})
class MemoryDatabase extends _$MemoryDatabase {
  MemoryDatabase(super.executor);

  /// Brings derived indexes up to date before the first query; set by the
  /// owning store.
  Future<void> Function()? maintainDerivedIndexes;

  @override
  int get schemaVersion => 1;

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
    onUpgrade: (m, from, to) async =>
        throw StateError('No migration exists from schema $from to $to'),
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
      // Archives created before derived-index versioning lack this table;
      // its missing row then triggers a full rebuild.
      await createMigrator().createTable(derivedIndexes);
      await maintainDerivedIndexes?.call();
    },
  );

  Future<void> writeChunks(
    String sourceId,
    int revision,
    List<SourceChunk> chunks, {
    required bool indexed,
  }) async {
    for (final c in chunks) {
      await customStatement(
        'INSERT OR REPLACE INTO source_chunks VALUES (?,?,?,?,?,?,?,?,?,?)',
        [
          sourceId,
          revision,
          c.index,
          c.startChar,
          c.endChar,
          c.offsetStartMs,
          c.offsetEndMs,
          c.openEnd ? 1 : 0,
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

  /// Recreates the embedding chunk table in the current layout. Only valid
  /// while it holds no rows that must be kept (its manifests were cleared).
  Future<void> recreateEmbeddingChunks() async {
    await customStatement('DROP TABLE IF EXISTS embedding_chunks');
    await createMigrator().createTable(embeddingChunks);
  }
}
