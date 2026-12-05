import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';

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
/// - Format 6: meeting-scoped speaker names.
///
/// Opening an archive with a format newer than [archiveFormatVersion] fails
/// closed so older binaries never overwrite or erase newer archives. Opening
/// an archive from before format 5 rebuilds the derived tables from
/// canonical source text. The format 5 upgrade only adds the name storage.
const archiveFormatVersion = 6;

/// Current derived-index marker version for [archiveFormatVersion].
const derivedIndexVersion =
    '$chunkingVersion;embedding-parts-v1;arabic-fold-v1;passage-languages-v1';

/// Derived tables of earlier formats, in drop order.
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
  Future<void> Function(bool needsUpgrade)? maintainDerivedIndexes;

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
    onUpgrade: (_, from, to) async {
      if (from > to) throw newerArchiveFormat();
      // The rebuild in beforeOpen publishes the indexes and format together.
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await maintainDerivedIndexes?.call(details.hadUpgrade);
    },
  );

  /// Creates the canonical name table when opening an older archive.
  Future<void> ensureSpeakerNamesTable({bool addChunkColumn = false}) async {
    final migrator = createMigrator();
    final table = await customSelect(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='meeting_speaker_names'",
    ).getSingleOrNull();
    if (table == null) await migrator.createTable(meetingSpeakerNames);
    if (addChunkColumn) {
      await migrator.addColumn(retrievalChunks, retrievalChunks.speakerNames);
    }
  }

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

  /// Drops every derived table and recreates the current ones in the
  /// rebuild transaction.
  Future<void> recreateDerivedTables() async {
    final current = derivedTables.reversed
        .whereType<TableInfo<Table, Object?>>();
    for (final table in [
      ..._legacyDerivedTables,
      for (final entity in current) entity.actualTableName,
    ]) {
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
        'INSERT OR REPLACE INTO retrieval_chunks '
        '(source_id,revision,chunk_index,start_char,end_char,offset_start_ms,offset_end_ms,open_end,speakers,body,languages) '
        'VALUES (?,?,?,?,?,?,?,?,?,?,?)',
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
///
/// The connection runs on its own background isolate. Closing the executor
/// completes only after that isolate has exited, so the SQLite handle and its
/// exclusive lock are gone when `close()` returns. Drift's
/// `NativeDatabase.createInBackground` answers a close request before its
/// isolate closes the file, which leaves the archive open for a moment after
/// the store reports it closed. On Windows, a reopen or a delete in that
/// window meets a locked file.
QueryExecutor archiveExecutor(File file, {DatabaseSetup? setup}) =>
    DatabaseConnection.delayed(
      _spawnArchive(file.absolute.path, setup, enableMigrations: false),
    );

Future<DatabaseConnection> _spawnArchive(
  String path,
  DatabaseSetup? setup, {
  required bool enableMigrations,
}) async {
  final ready = ReceivePort('agp archive ready');
  final exited = ReceivePort('agp archive exit');
  final exit = exited.first;
  try {
    await Isolate.spawn(
      _serveArchive,
      (path, setup, enableMigrations, ready.sendPort),
      onExit: exited.sendPort,
      debugName: 'AGP archive $path',
    );
    final server = await ready.first as DriftIsolate;
    final connection = await server.connect(singleClientMode: true);
    return connection.withExecutor(
      connection.executor.interceptWith(_AwaitIsolateExit(exit)),
    );
  } catch (_) {
    ready.close();
    exited.close();
    rethrow;
  }
}

void _serveArchive((String, DatabaseSetup?, bool, SendPort) startup) {
  final (path, setup, enableMigrations, ready) = startup;
  ready.send(
    DriftIsolate.inCurrent(
      () => DatabaseConnection(
        NativeDatabase(
          File(path),
          enableMigrations: enableMigrations,
          setup: setup,
        ),
      ),
      // Drift kills this isolate only after the SQLite connection closed.
      shutdownAfterLastDisconnect: true,
      killIsolateWhenDone: true,
    ),
  );
}

final class _AwaitIsolateExit extends QueryInterceptor {
  _AwaitIsolateExit(this._exit);
  final Future<Object?> _exit;

  @override
  Future<void> close(QueryExecutor inner) async {
    await inner.close();
    await _exit;
  }
}

/// Opens the archive for its single writer: sets the busy timeout and takes
/// an exclusive SQLite lock before anything reads the file, then reads the
/// header under that lock so a concurrent creator cannot race migration.
/// A read-only opener takes no lock and makes the connection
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
    final version = rows.single.values.single as int;
    if (version > schemaVersion) throw newerArchiveFormat();
    if (readOnly && version < schemaVersion) {
      throw MemoryException(
        code: 'archive_read_only',
        message: version == 0
            ? 'Archive needs initialization; open it for writing first'
            : 'Archive needs an upgrade; open it for writing first',
      );
    }
    return _inner.beforeOpen(
      executor,
      OpeningDetails(version == 0 ? null : version, schemaVersion),
    );
  }
}

MemoryException newerArchiveFormat() => MemoryException(
  code: 'unsupported_archive_format',
  message:
      'This notebook was created by a newer version of AGP. '
      'Update AGP to open it.',
);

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
