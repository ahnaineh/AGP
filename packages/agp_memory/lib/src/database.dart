import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;

import 'arabic_search.dart';
import 'chunking.dart';
import 'models.dart';

part 'database.g.dart';

/// Monotonic archive format number stored in SQLite `PRAGMA user_version` and
/// mirrored in `derived_indexes` (`name = 'format'`). This store owns the
/// header: it is written only inside the transaction that creates or rebuilds
/// the archive, never by drift's migration runner.
///
/// - Format 1: pre-unification archives (`turn-window-v2` chunks).
/// - Format 2: unified chunks in `source_chunks`, `chunk_fts`,
///   `embedding_manifests` and `embedding_chunks`.
/// - Format 3: the same layout under new physical names (see
///   [MemoryDatabase.derivedTables]), with every derived table rebuilt.
/// - Format 4: Arabic spelling folded in keyword index bodies and speakers.
/// - Format 5: known languages on every retrieval chunk.
///
/// Opening an archive with a format newer than [archiveFormatVersion] fails
/// closed so older binaries never overwrite or erase newer archives. Opening
/// an older one drops every derived table, including older diagnostics, and
/// rebuilds them from the canonical source text.
const archiveFormatVersion = 5;

/// Current derived-index marker version for [archiveFormatVersion].
const derivedIndexVersion =
    '$chunkingVersion;embedding-parts-v1;arabic-fold-v1;passage-languages-v1';

/// Derived tables of earlier formats. Dropped whenever derived data is
/// rebuilt, so nothing an older layout recorded (including diagnostics) can
/// outlive the migration, and a still-connected older writer finds no table
/// to write into.
const _legacyDerivedTables = [
  'embedding_chunks',
  'embedding_manifests',
  'chunk_fts',
  'source_chunks',
];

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
      await writeDerivedMarkers();
    }),
    onUpgrade: (m, from, to) async {
      if (from > to) {
        throw MemoryException(
          code: 'unsupported_archive_format',
          message:
              'Archive format $from is newer than this build supports ($to)',
        );
      }
      // Recognized older format: the rebuild in beforeOpen publishes the new
      // header together with the rebuilt indexes.
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await maintainDerivedIndexes?.call(details);
    },
  );

  /// Every table and index rebuilt from canonical sources, in creation order.
  List<DatabaseSchemaEntity> get derivedTables => [
    retrievalChunks,
    retrievalFts,
    embeddingPlans,
    embeddingPlansBySource,
    embeddingSpans,
    derivedIndexes,
    derivedIndexSkips,
  ];

  /// Drops every derived table of this and earlier formats and creates the
  /// current ones empty. Only valid inside the rebuild transaction.
  Future<void> recreateDerivedTables() async {
    final drop = [
      ..._legacyDerivedTables,
      for (final entity in derivedTables.reversed)
        if (entity is TableInfo) entity.actualTableName,
    ];
    for (final table in drop) {
      await customStatement('DROP TABLE IF EXISTS $table');
    }
    final migrator = createMigrator();
    for (final entity in derivedTables) {
      await migrator.create(entity);
    }
  }

  /// Writes the header and both derived-index markers.
  Future<void> writeDerivedMarkers() async {
    await customStatement(
      'INSERT OR REPLACE INTO derived_indexes (name, version) VALUES (?, ?)',
      ['format', '$archiveFormatVersion'],
    );
    await customStatement(
      'INSERT OR REPLACE INTO derived_indexes (name, version) VALUES (?, ?)',
      ['retrieval', derivedIndexVersion],
    );
    await customStatement('PRAGMA user_version = $archiveFormatVersion');
  }

  /// Stored form of a passage's known languages, each by its primary
  /// subtag ("en-US" is "en") and once; null when unknown.
  static String? encodeLanguages(List<String> languages) {
    final primary = decodeLanguages(languages.join('|'));
    return primary.isEmpty ? null : '|${primary.join('|')}|';
  }

  /// The distinct primary language subtags in a stored or joined list.
  static List<String> decodeLanguages(String stored) => {
    for (final tag in stored.split('|'))
      if (tag.isNotEmpty) tag.split('-').first.toLowerCase(),
  }.toList();

  Future<void> writeChunks(
    String sourceId,
    int revision,
    List<SourceChunk> chunks, {
    required bool indexed,
    List<String> languages = const [],
  }) async {
    for (final c in chunks) {
      await customStatement(
        'INSERT OR REPLACE INTO retrieval_chunks VALUES (?,?,?,?,?,?,?,?,?,?,?)',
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
          encodeLanguages(languages),
        ],
      );
      if (indexed) {
        await customStatement(
          'INSERT INTO retrieval_fts(body,speakers,source_id,revision,chunk_index) VALUES (?,?,?,?,?)',
          [
            foldArabicForSearch(c.text),
            foldArabicForSearch(c.speakers.join(' ')),
            sourceId,
            revision,
            c.index,
          ],
        );
      }
    }
  }
}

/// The executor for an archive file. Drift's migration runner is disabled:
/// it would read `user_version` before the busy timeout is set and write it
/// again after the rebuild transaction committed. [ArchiveOpener] reads the
/// header under the lock and the store writes it inside its own transaction.
/// Hosts that pass their own executor to `MemoryStore.withExecutor` should
/// likewise set `enableMigrations: false`. [setup] runs on the background
/// isolate (for example, to install an SQL trace in tests).
QueryExecutor archiveExecutor(File file, {DatabaseSetup? setup}) =>
    NativeDatabase.createInBackground(
      file,
      enableMigrations: false,
      setup: setup,
    );

/// Opens the archive for its single writer: sets the busy timeout and takes
/// an exclusive SQLite lock before anything reads the file, then reads the
/// header under that lock so a concurrent creator cannot race the migration
/// decision. A read-only opener takes no lock and makes the connection
/// `query_only`, so nothing it runs can write. Every open failure is reported
/// to [onFailure] as a [MemoryException] before it propagates, because
/// drift's isolate channel reduces errors raised while opening to their text.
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
    // The busy timeout precedes every statement that touches the file.
    await executor.runCustom('PRAGMA busy_timeout = $_lockWaitMs');
    if (readOnly) {
      await executor.runCustom('PRAGMA query_only = ON');
    } else {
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
