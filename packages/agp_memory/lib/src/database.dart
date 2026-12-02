import 'package:drift/drift.dart';

import 'chunking.dart';
import 'models.dart';

part 'database.g.dart';

/// Monotonic archive format number stored in SQLite `PRAGMA user_version` and
/// mirrored in `derived_indexes` (`name = 'format'`).
///
/// - Format 1: pre-unification archives (`turn-window-v2` chunks, no
///   `derived_indexes`, `embedding_chunks` without `part`).
/// - Format 2: unified `unified-turn-v4` chunks, `derived_indexes`, and
///   multi-part `embedding_chunks`.
///
/// Opening an archive with a format newer than [archiveFormatVersion] fails
/// closed so older binaries never overwrite or erase newer archives.
const archiveFormatVersion = 2;

/// Current derived-index marker version for [archiveFormatVersion].
const derivedIndexVersion = '$chunkingVersion;embedding-parts-v1';

@DriftDatabase(include: {'store.drift'})
class MemoryDatabase extends _$MemoryDatabase {
  MemoryDatabase(super.executor);

  /// Brings derived indexes up to date before the first query; set by the
  /// owning store.
  Future<void> Function(OpeningDetails details)? maintainDerivedIndexes;

  @override
  int get schemaVersion => archiveFormatVersion;

  Future<void> _initializeArchiveIdentity() => customStatement(
    'INSERT INTO archive_identity VALUES (1, lower(hex(randomblob(16))))',
  );

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('INSERT INTO store_meta (id) VALUES (1)');
      await _initializeArchiveIdentity();
      await customStatement(
        'INSERT INTO derived_indexes (name, version) VALUES (?, ?)',
        ['format', '$archiveFormatVersion'],
      );
      await customStatement(
        'INSERT INTO derived_indexes (name, version) VALUES (?, ?)',
        ['retrieval', derivedIndexVersion],
      );
    },
    onUpgrade: (m, from, to) async {
      if (from > to) {
        throw MemoryException(
          code: 'unsupported_archive_format',
          message:
              'Archive format $from is newer than this build supports ($to)',
        );
      }
      if (from != 1 || to != archiveFormatVersion) {
        throw MemoryException(
          code: 'unsupported_archive_format',
          message: 'Unsupported archive format transition from $from to $to',
        );
      }
      // Recognized older format (1 -> 2): defer writes to beforeOpen's batched
      // rebuild and atomic publish so no partial state is persisted here.
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
      await maintainDerivedIndexes?.call(details);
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
