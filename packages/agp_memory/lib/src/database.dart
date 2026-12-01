import 'package:drift/drift.dart';

import 'chunking.dart';

part 'database.g.dart';

@DriftDatabase(include: {'store.drift'})
class MemoryDatabase extends _$MemoryDatabase {
  MemoryDatabase(super.executor);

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
}
