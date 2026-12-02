import 'package:drift/drift.dart';
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:sqlite3/common.dart' show SqliteException;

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

/// How long a writer waits for another connection to release the archive
/// before reporting `archive_in_use`.
const _lockWaitMs = 1000;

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
    onCreate: (m) => transaction(() async {
      // One transaction with the header: a crash leaves an empty file that
      // is created again, never a half-created schema.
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
      await customStatement('PRAGMA user_version = $archiveFormatVersion');
    }),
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
      // Recognized older format (1 -> 2): the rebuild publishes the new
      // header together with the rebuilt indexes in beforeOpen.
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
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

  /// Creates the derived-index bookkeeping tables a format 1 archive lacks.
  Future<void> createDerivedIndexTables() async {
    final migrator = createMigrator();
    await migrator.createTable(derivedIndexes);
    await migrator.createTable(derivedIndexSkips);
  }

  /// Recreates the embedding chunk table in the current layout. Only valid
  /// while it holds no rows that must be kept (its manifests were cleared).
  Future<void> recreateEmbeddingChunks() async {
    await customStatement('DROP TABLE IF EXISTS embedding_chunks');
    await createMigrator().createTable(embeddingChunks);
  }
}

/// Opens the archive for its single writer: takes an exclusive SQLite lock
/// before drift inspects or migrates anything, then re-reads the header under
/// that lock so a concurrent creator cannot race the migration decision.
/// A read-only opener takes no lock. Every open failure is reported to
/// [onFailure] as a [MemoryException] before it propagates, because drift's
/// isolate channel reduces errors raised while opening to their text.
final class ArchiveOpener implements QueryExecutorUser {
  ArchiveOpener(this._inner, {required this.readOnly, required this.onFailure});
  final QueryExecutorUser _inner;
  final bool readOnly;
  final void Function(MemoryException failure) onFailure;

  @override
  int get schemaVersion => _inner.schemaVersion;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {
    try {
      await _open(executor);
    } on MemoryException catch (failure) {
      onFailure(failure);
      rethrow;
    } on Object catch (error) {
      if (!isBusyError(error)) rethrow;
      final failure = archiveInUse();
      onFailure(failure);
      throw failure;
    }
  }

  Future<void> _open(QueryExecutor executor) async {
    final int version;
    await executor.ensureOpen(this);
    await executor.runCustom('PRAGMA busy_timeout = $_lockWaitMs');
    if (!readOnly) {
      // EXCLUSIVE locking mode keeps the lock until this connection closes.
      // Every other SQLite connection (other processes, old binaries, a
      // second store in this process) then fails instead of interleaving
      // its writes with this one's.
      await executor.runCustom('PRAGMA locking_mode = EXCLUSIVE');
      await executor.runCustom('BEGIN EXCLUSIVE');
      await executor.runCustom('COMMIT');
    }
    final rows = await executor.runSelect('PRAGMA user_version', const []);
    version = rows.single.values.single as int;
    if (readOnly && version != schemaVersion) {
      throw version > schemaVersion
          ? MemoryException(
              code: 'unsupported_archive_format',
              message:
                  'Archive format $version is newer than this build supports '
                  '($schemaVersion)',
            )
          : MemoryException(
              code: 'archive_read_only',
              message: 'Archive needs an upgrade; open it for writing first',
            );
    }
    return _inner.beforeOpen(
      executor,
      OpeningDetails(version == 0 ? null : version, schemaVersion),
    );
  }
}

MemoryException archiveInUse() => MemoryException(
  code: 'archive_in_use',
  message: 'The archive is open in another process or connection',
);

/// Whether [error] (possibly wrapped by drift's isolate channel) is SQLite
/// reporting that another connection holds the database lock.
bool isBusyError(Object error) {
  Object cause = error;
  while (cause is DriftRemoteException) {
    cause = cause.remoteCause;
  }
  if (cause is SqliteException) {
    final code = cause.resultCode & 0xff;
    return code == 5 || code == 6; // SQLITE_BUSY, SQLITE_LOCKED
  }
  final text = '$cause';
  return text.contains('database is locked') ||
      text.contains('database table is locked');
}
