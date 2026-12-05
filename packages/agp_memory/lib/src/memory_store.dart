import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'arabic_search.dart';
import 'chunk_search_models.dart';
import 'chunking.dart';
import 'database.dart';
import 'models.dart';
import 'speaker_names.dart';
import 'synthesis_windows.dart';

part 'capture_transcription.dart';
part 'embedding_index.dart';
part 'embedding_chunks.dart';
part 'cited_passage.dart';
part 'notebook_search.dart';
part 'chunk_search.dart';
part 'synthesis_storage.dart';
part 'speaker_name_storage.dart';

const _meetingVisibility = '''
  AND (
    NOT EXISTS (SELECT 1 FROM source_heads WHERE meeting_id=m.id)
    OR EXISTS (SELECT 1 FROM source_heads WHERE meeting_id=m.id AND state='active')
  )
  ''';

/// Transactional application service shared by desktop hosts and replay tools.
/// Own one instance per database in a host; never expose it as a model SQL tool.
class MemoryStore {
  MemoryStore._(
    QueryExecutor executor,
    DateTime Function()? clock, {
    this._rebuildBatchSize = 64,
    this._readOnly = false,
  }) : _clock = clock ?? DateTime.now {
    if (_rebuildBatchSize < 1) {
      throw ArgumentError.value(_rebuildBatchSize, 'rebuildBatchSize');
    }
    _db = MemoryDatabase(executor.interceptWith(_ArchiveOpenInterceptor(this)));
    _db.maintainDerivedIndexes = _maintainDerivedIndexes;
  }

  factory MemoryStore.inMemory({DateTime Function()? clock}) => MemoryStore._(
    NativeDatabase.opened(sqlite3.openInMemory(), enableMigrations: false),
    clock,
  );

  /// Opens [file] as its only writer. The connection holds an exclusive
  /// SQLite lock until [close], so any other opener of the same archive
  /// (another process, an older build, a second store in this process) fails
  /// with `archive_in_use` instead of writing concurrently. [close] returns
  /// after the file is closed. [setup] runs on the archive's background
  /// isolate right after SQLite opens the file (for example, a trace).
  factory MemoryStore.open(
    File file, {
    DateTime Function()? clock,
    DatabaseSetup? setup,
  }) => MemoryStore._(archiveExecutor(file, setup: setup), clock);

  /// Host-supplied executor, also usable for SQL operation tracing in tests;
  /// see [archiveExecutor] for how to create one. With [readOnly], the store
  /// takes no lock, the connection is `query_only`, and every mutating call
  /// fails with `archive_read_only`, as does opening an archive that needs
  /// initialization, an upgrade, or index maintenance.
  factory MemoryStore.withExecutor(
    QueryExecutor executor, {
    int rebuildBatchSize = 64,
    bool readOnly = false,
  }) => MemoryStore._(
    executor,
    null,
    rebuildBatchSize: rebuildBatchSize,
    readOnly: readOnly,
  );

  final Expando<String> _verifiedEmbeddingInputs = Expando<String>();
  late final MemoryDatabase _db;
  final DateTime Function() _clock;
  final int _rebuildBatchSize;
  final bool _readOnly;
  final _transactionZone = Object();
  final _transactions = <Future<void>>{};
  Future<void>? _closeFuture;

  /// The structured reason the archive could not be opened. Drift's isolate
  /// channel flattens errors raised while opening into text; this keeps the
  /// [MemoryException] code for every later call.
  MemoryException? _openFailure;

  /// Atomically observe content and its fences. This host API deliberately uses
  /// a store-wide fence: any semantic mutation invalidates an active run.
  Future<RunObservation<T>> observeRun<T>(
    Future<T> Function() read, {
    int? expectedSequence,
    int? expectedPolicy,
    JobLease? lease,
  }) => _read(() async {
    if (lease != null) await _checkLease(lease);
    final meta = await _meta();
    final seq = meta.read<int>('sequence');
    final policy = meta.read<int>('policy_version');
    if (expectedPolicy != null && expectedPolicy != policy) {
      _fail('policy_denied', 'Processing policy changed');
    }
    if (expectedSequence != null && expectedSequence != seq) {
      _fail('context_conflict', 'Run context changed');
    }
    return RunObservation(await read(), seq, policy);
  });

  /// Hold the archive mutation fence while publishing an answer to another
  /// store. [publish] must not perform archive mutations or provider work.
  Future<T> withRunPublicationFence<T>(
    Future<T> Function() publish, {
    required int expectedSequence,
    required int expectedPolicy,
  }) => _write(
    () async => (await observeRun(
      publish,
      expectedSequence: expectedSequence,
      expectedPolicy: expectedPolicy,
    )).value,
  );

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    // Closing Drift's background connection with a transaction still open
    // can make its isolate attempt to roll back on an already-closed SQLite
    // handle. Wait for admitted archive operations to commit or roll back.
    await Future.wait(_transactions);
    await _db.close();
  }

  Future<int> get sequence async => (await _meta()).read<int>('sequence');

  /// Notifies consumers when a committed mutation advances the archive.
  Stream<void> watchChanges() =>
      _db.tableUpdates(TableUpdateQuery.onTable(_db.storeMeta)).map((_) {});

  Future<int> get policyVersion async =>
      (await _meta()).read<int>('policy_version');

  Future<QueryRow> _meta() async =>
      (await _rows('SELECT * FROM store_meta WHERE id = 1')).single;

  Future<List<QueryRow>> _rows(String sql, [List<Object> args = const []]) =>
      _db.customSelect(sql, variables: args.map(_variable).toList()).get();

  static Variable _variable(Object value) => switch (value) {
    String v => Variable<String>(v),
    int v => Variable<int>(v),
    _ => throw ArgumentError('Unsupported SQL parameter'),
  };

  Future<void> _sql(String sql, [List<Object?> args = const []]) =>
      _db.customStatement(sql, args);

  // Take the write lock before reading optimistic versions. The archive has a
  // single writing connection; this orders this store's own concurrent calls.
  Future<T> _write<T>(Future<T> Function() body) {
    if (_readOnly) {
      return Future.error(
        MemoryException(
          code: 'archive_read_only',
          message: 'The archive is open read-only',
        ),
      );
    }
    return _transaction(() async {
      await _sql('UPDATE store_meta SET sequence = sequence WHERE id = 1');
      return body();
    });
  }

  /// A consistent multi-statement read. A read-only connection cannot begin
  /// drift's transactions (they take the write lock), and it cannot be open
  /// while a writer is: the writer's exclusive lock refuses it. So its reads
  /// run statement by statement.
  Future<T> _read<T>(Future<T> Function() body) => _transaction(body);

  Future<T> _transaction<T>(Future<T> Function() body) async {
    Future<T> run() => _readOnly ? body() : _db.transaction(body);
    // Operations already inside a transaction may need nested work to finish.
    if (_transactions.contains(Zone.current[_transactionZone])) return run();
    if (_closeFuture != null) throw StateError('The archive is closing.');
    final done = Completer<void>();
    _transactions.add(done.future);
    try {
      return await runZoned(run, zoneValues: {_transactionZone: done.future});
    } finally {
      _transactions.remove(done.future);
      done.complete();
    }
  }

  Future<int> _advance() async {
    await _db.customUpdate(
      'UPDATE store_meta SET sequence = sequence + 1 WHERE id = 1',
      updates: {_db.storeMeta},
    );
    return sequence;
  }

  /// Source revisions left out of the derived indexes because their stored
  /// payload does not read back (found by the last rebuild or by embedding
  /// work), as `{source_id, revision, code}`. Only a diagnostic code is kept,
  /// never source text; the table is recreated with every rebuild and an
  /// entry disappears when its source is excluded or deleted.
  Future<List<Map<String, Object?>>> skippedDerivedIndexRevisions() async =>
      List.unmodifiable([
        for (final row in await _rows(
          'SELECT source_id, revision, code FROM derived_index_skips '
          'ORDER BY source_id, revision',
        ))
          Map<String, Object?>.unmodifiable(row.data),
      ]);

  /// Checks derived-index markers after the opener has validated the header.
  /// Older archives are rebuilt from the canonical sources, including their
  /// historical retrieval markers. A newer format marker always fails closed.
  Future<_DerivedIndexState> _inspectDerivedIndexState(
    bool needsUpgrade,
  ) async {
    final tables = await _rows(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='derived_indexes'",
    );
    if (tables.isEmpty) return _DerivedIndexState.rebuild;
    final markers = {
      for (final row in await _rows(
        'SELECT name, version FROM derived_indexes',
      ))
        row.read<String>('name'): row.read<String>('version'),
    };
    final formatRaw = markers['format'];
    final retrieval = markers['retrieval'];
    final format = formatRaw == null ? null : int.tryParse(formatRaw);
    if (format != null && format > archiveFormatVersion) {
      throw newerArchiveFormat();
    }
    if (needsUpgrade) {
      return format == 5 && retrieval == derivedIndexVersion
          ? _DerivedIndexState.addSpeakerNames
          : _DerivedIndexState.rebuild;
    }
    if (formatRaw != null && (format == null || format < 1)) {
      _fail(
        'unsupported_archive_format',
        'Unrecognized archive format marker: $formatRaw',
      );
    }
    if (retrieval != null && retrieval != derivedIndexVersion) {
      _fail(
        'unsupported_archive_format',
        'Unrecognized retrieval index version "$retrieval"',
      );
    }
    return format == archiveFormatVersion && retrieval != null
        ? _DerivedIndexState.upToDate
        : _DerivedIndexState.rebuild;
  }

  Future<bool> _hasUnreadableActiveOrStagingProfiles() async {
    for (final row in await _rows(
      "SELECT p.id, p.payload FROM embedding_generations g "
      "JOIN embedding_profiles p ON p.id=g.profile_id "
      "WHERE g.state IN ('staging','active')",
    )) {
      final payload = row.read<String>('payload');
      if (_readProfile(payload, row.read<String>('id')) == null) return true;
    }
    return false;
  }

  Future<String?> _activeGenerationId() async => (await _rows(
    'SELECT generation_id FROM embedding_active WHERE id=1',
  )).singleOrNull?.read<String>('generation_id');

  /// Cancels generations whose profile this build cannot read or whose
  /// payload does not hash to its id. True when the serving one was removed.
  Future<bool> _cancelUnreadableGenerations(String? activeId) async {
    var activeRemoved = false;
    for (final row in await _rows(
      "SELECT g.id,g.profile_id,p.payload FROM embedding_generations g "
      "JOIN embedding_profiles p ON p.id=g.profile_id "
      "WHERE g.state IN ('staging','active')",
    )) {
      final payload = row.read<String>('payload');
      if (_readProfile(payload, row.read<String>('profile_id')) != null) {
        continue;
      }
      final id = row.read<String>('id');
      if (id == activeId) activeRemoved = true;
      await _sql('DELETE FROM embedding_active WHERE generation_id=?', [id]);
      await _sql(
        "UPDATE embedding_generations SET state='cancelled' WHERE id=?",
        [id],
      );
      await _sql('DELETE FROM embedding_vectors WHERE generation_id=?', [id]);
      await _sql('DELETE FROM embedding_plans WHERE generation_id=?', [id]);
    }
    return activeRemoved;
  }

  /// Runs once when the database opens, after [MemoryDatabase] took the
  /// single-writer lock. An up-to-date archive is only read. Otherwise every
  /// derived index is rebuilt from stored source text: revisions are read in
  /// bounded keyset pages and staged in TEMP tables, then the new indexes,
  /// both format markers and the header are published in one transaction.
  /// Any storage failure aborts before publication, keeping the previous
  /// indexes and markers, so the next open retries.
  Future<void> _maintainDerivedIndexes(bool needsUpgrade) async {
    final state = await _inspectDerivedIndexState(needsUpgrade);
    final staleProfiles =
        state == _DerivedIndexState.upToDate &&
        await _hasUnreadableActiveOrStagingProfiles();
    if (state == _DerivedIndexState.upToDate && !staleProfiles) return;
    if (_readOnly) {
      _fail(
        'archive_read_only',
        'Archive indexes need maintenance; open it for writing first',
      );
    }
    if (state == _DerivedIndexState.upToDate) {
      await _write(() async {
        if (await _cancelUnreadableGenerations(await _activeGenerationId())) {
          await _advance();
        }
      });
      return;
    }
    try {
      if (state == _DerivedIndexState.addSpeakerNames) {
        await _write(() async {
          await _db.ensureSpeakerNamesTable(addChunkColumn: true);
          await _db.writeDerivedMarkers();
        });
      } else {
        await _rebuildDerivedIndexes();
      }
    } on MemoryException {
      rethrow;
    } on Object catch (error) {
      if (isBusyError(error)) rethrow;
      // SQLite errors can quote statement parameters (source text), so the
      // cause is not repeated. Nothing was published; the next open retries.
      throw MemoryException(
        code: 'archive_rebuild_failed',
        message:
            'Rebuilding the search indexes failed (for example, storage is '
            'full). The archive was left unchanged; reopen to retry.',
      );
    }
  }

  Future<void> _rebuildDerivedIndexes() async {
    await _dropRebuildStaging();
    await _sql('''
      CREATE TEMP TABLE _rebuild_chunks (
        source_id TEXT NOT NULL,
        revision INTEGER NOT NULL,
        chunk_index INTEGER NOT NULL,
        start_char INTEGER NOT NULL,
        end_char INTEGER NOT NULL,
        offset_start_ms INTEGER,
        offset_end_ms INTEGER,
        open_end INTEGER NOT NULL,
        speakers TEXT NOT NULL,
        body TEXT NOT NULL,
        languages TEXT,
        folded_speakers TEXT,
        folded_body TEXT,
        PRIMARY KEY (source_id, revision, chunk_index)
      )
    ''');
    await _sql('''
      CREATE TEMP TABLE _rebuild_skips (
        source_id TEXT NOT NULL,
        revision INTEGER NOT NULL,
        code TEXT NOT NULL,
        PRIMARY KEY (source_id, revision)
      )
    ''');
    try {
      String? lastSourceId;
      var lastRevision = 0;
      while (true) {
        // Keyset paging: each page seeks past the previous one by primary key.
        final batch = await _rows(
          "SELECT v.source_id, v.revision, v.payload, h.kind, h.meeting_id, "
          "$_contentMatches "
          "FROM source_versions v "
          "JOIN source_heads h ON h.id = v.source_id "
          "WHERE h.state = 'active' AND (v.source_id, v.revision) > (?, ?) "
          "ORDER BY v.source_id, v.revision LIMIT ?",
          [lastSourceId ?? '', lastRevision, _rebuildBatchSize],
        );
        if (batch.isEmpty) break;
        await _read(() async {
          for (final row in batch) {
            await _stageRebuiltRevision(row);
          }
        });
        lastSourceId = batch.last.read<String>('source_id');
        lastRevision = batch.last.read<int>('revision');
        if (batch.length < _rebuildBatchSize) break;
      }
      await _write(_publishRebuild);
    } finally {
      try {
        await _dropRebuildStaging();
      } on Object {
        // Ignore cleanup failure so the original error propagates.
      }
    }
  }

  Future<void> _dropRebuildStaging() async {
    await _sql('DROP TABLE IF EXISTS temp._rebuild_chunks');
    await _sql('DROP TABLE IF EXISTS temp._rebuild_skips');
  }

  /// Stages one revision. Only a stored payload that does not read back as
  /// its row ([_verifiedInput]) is skipped, with a diagnostic code, never its
  /// text; any storage error propagates and aborts the whole rebuild before
  /// anything is published.
  Future<void> _stageRebuiltRevision(QueryRow row) async {
    final sourceId = row.read<String>('source_id');
    final revision = row.read<int>('revision');
    final input = _verifiedInput(sourceId, row);
    List<SourceChunk>? chunks;
    try {
      if (input != null) chunks = ChunkSearch.chunksFor(input);
    } on Object {
      chunks = null;
    }
    if (chunks == null) {
      await _sql('INSERT INTO temp._rebuild_skips VALUES (?,?,?)', [
        sourceId,
        revision,
        'unreadable_source',
      ]);
      return;
    }
    for (final c in chunks) {
      final speakers = encodeSpeakers(c.speakers);
      final foldedSpeakers = foldArabicForSearch(speakers);
      final foldedBody = foldArabicForSearch(c.text);
      await _sql(
        'INSERT INTO temp._rebuild_chunks VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          sourceId,
          revision,
          c.index,
          c.startChar,
          c.endChar,
          c.offsetStartMs,
          c.offsetEndMs,
          c.openEnd ? 1 : 0,
          speakers,
          c.text,
          MemoryDatabase.encodeLanguages(input!.passageLanguages),
          // Reuse the original strings when the fold left them unchanged.
          foldedSpeakers == speakers ? null : foldedSpeakers,
          foldedBody == c.text ? null : foldedBody,
        ],
      );
    }
  }

  /// Replaces every derived table with the staged rows and writes the header
  /// and both markers, all in the caller's single write transaction. The
  /// derived tables of this and every earlier format are dropped first, so
  /// nothing an older layout derived (chunks, plans, diagnostics) survives.
  /// Always advances the sequence: lexical results may differ, so a run
  /// observed before the rebuild must not publish against it.
  Future<void> _publishRebuild() async {
    await _db.ensureSpeakerNamesTable();
    // Generations stay; a current-profile generation catches up against the
    // new chunks.
    await _db.recreateDerivedTables();
    await _sql('''
      INSERT INTO retrieval_chunks
          (source_id,revision,chunk_index,start_char,end_char,offset_start_ms,
           offset_end_ms,open_end,speakers,body,languages)
      SELECT source_id, revision, chunk_index, start_char, end_char,
             offset_start_ms, offset_end_ms, open_end, speakers, body, languages
      FROM temp._rebuild_chunks
      ORDER BY source_id, revision, chunk_index
    ''');
    await _sql('''
      INSERT INTO retrieval_fts(body, speakers, source_id, revision, chunk_index)
      SELECT coalesce(c.folded_body, c.body),
             replace(trim(coalesce(c.folded_speakers, c.speakers), '|'), '|', ' '),
             c.source_id, c.revision, c.chunk_index
      FROM temp._rebuild_chunks c
      JOIN source_heads h ON h.id = c.source_id AND h.revision = c.revision
      WHERE h.state = 'active'
    ''');
    await _sql(
      'INSERT INTO derived_index_skips SELECT * FROM temp._rebuild_skips',
    );
    for (final row in await _rows(
      'SELECT DISTINCT meeting_id FROM meeting_speaker_names WHERE display_name IS NOT NULL',
    )) {
      final id = row.read<String>('meeting_id');
      await _updateSpeakerIndex(id, await speakerNames(id));
    }
    await _db.writeDerivedMarkers();
    await _cancelUnreadableGenerations(await _activeGenerationId());
    await _advance();
  }

  Never _fail(String code, String message) =>
      throw MemoryException(code: code, message: message);

  // A null payload permanently reserves the ID without retaining the title,
  // date or timezone. Source-head foreign keys continue to point to it.
  Future<bool> isMeetingDeleted(String id) async => (await _rows(
    "SELECT 1 FROM meeting_records WHERE id=? AND payload='null'",
    [id],
  )).isNotEmpty;

  Future<bool> hasMeetingId(String id) async => (await _rows(
    'SELECT 1 FROM meeting_records WHERE id=?',
    [id],
  )).isNotEmpty;

  Future<Meeting?> rebuiltMeetingForRecording(String recordingId) async {
    final row = (await _rows(
      "SELECT payload FROM meeting_records WHERE json_extract(payload,'\$.recording_id')=? ORDER BY id LIMIT 1",
      [recordingId],
    )).firstOrNull;
    return row == null
        ? null
        : Meeting.fromJson(_decode(row.read<String>('payload')));
  }

  Future<String> deletedMeetingRecordingId(String id) async {
    if ((await _rows(
      "SELECT 1 FROM sqlite_master WHERE name='deleted_meeting_recordings'",
    )).isEmpty) {
      return id;
    }
    return (await _rows(
          'SELECT recording_id FROM deleted_meeting_recordings WHERE id=?',
          [id],
        )).firstOrNull?.read<String>('recording_id') ??
        id;
  }

  Future<Set<String>> deletedMeetingIds() async => {
    for (final row in await _rows(
      "SELECT id FROM meeting_records WHERE payload='null'",
    ))
      row.read<String>('id'),
  };

  Future<int> liveMeetingSourceCount() async => (await _rows(
    "SELECT count(*) AS n FROM source_heads "
    "WHERE (meeting_id IS NOT NULL OR kind='transcript') AND state<>'deleted'",
  )).single.read<int>('n');

  Future<void> deleteUnassignedTranscripts() => _write(() async {
    for (final row in await _rows(
      "SELECT id FROM source_heads WHERE kind='transcript' "
      "AND meeting_id IS NULL AND state<>'deleted'",
    )) {
      final id = row.read<String>('id');
      await deleteSource(id, operationId: _hash(['reset-transcript', id]));
    }
  });

  Future<Set<String>> meetingsWithRetainedAudio() async {
    if (!await _hasMeetingDeletionReasons()) return {};
    return {
      for (final row in await _rows('SELECT id FROM meeting_deletion_reasons'))
        row.read<String>('id'),
    };
  }

  Future<bool> audioKeptByMeetingReset(String id) async {
    if (!await _hasMeetingDeletionReasons()) return false;
    return (await _rows(
      "SELECT 1 FROM meeting_deletion_reasons WHERE id=? AND reason='reset'",
      [id],
    )).isNotEmpty;
  }

  Future<String?> sourceMeetingId(String id) async => (await _rows(
    'SELECT meeting_id FROM source_heads WHERE id=?',
    [id],
  )).firstOrNull?.readNullable<String>('meeting_id');

  Future<bool> sourceDeletedByRetention(String id) async {
    if (!await _hasMeetingDeletionReasons()) return false;
    return (await _rows(
      "SELECT 1 FROM source_heads h JOIN meeting_deletion_reasons d "
      "ON d.id=h.meeting_id WHERE h.id=? AND d.reason='retention'",
      [id],
    )).isNotEmpty;
  }

  Future<bool> meetingDeletedByRetention(String id) async {
    if (!await _hasMeetingDeletionReasons()) return false;
    return (await _rows(
      "SELECT 1 FROM meeting_deletion_reasons WHERE id=? AND reason='retention'",
      [id],
    )).isNotEmpty;
  }

  Future<bool> recordingWasReset(String id) async {
    if (await audioKeptByMeetingReset(id)) return true;
    if ((await _rows(
          "SELECT 1 FROM sqlite_master WHERE name='capture_transcription_resets'",
        )).isNotEmpty &&
        (await _rows(
          'SELECT 1 FROM capture_transcription_resets WHERE recording_id=?',
          [id],
        )).isNotEmpty) {
      return true;
    }
    if (!(await _rows(
          "SELECT 1 FROM sqlite_master WHERE name='deleted_meeting_recordings'",
        )).isNotEmpty ||
        !await _hasMeetingDeletionReasons()) {
      return false;
    }
    return (await _rows(
      "SELECT 1 FROM deleted_meeting_recordings d JOIN meeting_deletion_reasons r ON r.id=d.id "
      "WHERE d.recording_id=? AND r.reason='reset'",
      [id],
    )).isNotEmpty;
  }

  Future<bool> _hasMeetingDeletionReasons() async => (await _rows(
    "SELECT 1 FROM sqlite_master WHERE name='meeting_deletion_reasons' AND type='table'",
  )).isNotEmpty;

  Future<void> _requireLiveMeeting(String id) async {
    if (await isMeetingDeleted(id)) {
      _fail('meeting_deleted', 'This meeting was permanently deleted');
    }
  }

  /// Queues one fresh pass over a meeting's existing account, for example
  /// when the user picks another summary template. The pass still runs only
  /// when the user or background synthesis claims it, under the usual lease
  /// and citation checks. Returns false when the meeting has no account yet:
  /// its source jobs already cover the first build.
  Future<bool> requestAccountRebuild(String meetingId) => _write(() async {
    if (await isMeetingDeleted(meetingId)) return false;
    final id = 'meeting-account:$meetingId';
    final heads = await _rows('SELECT revision FROM page_heads WHERE id=?', [
      id,
    ]);
    if (heads.isEmpty) return false;
    final revision = heads.single.read<int>('revision');
    // A saved multi-window checkpoint belongs to its job, and claims skip
    // other jobs for the meeting while it exists. Keep that job so the next
    // step resumes it, rather than orphaning the checkpoint.
    final checkpoint = await _rows(
      'SELECT 1 FROM synthesis_progress WHERE meeting_id=?',
      [meetingId],
    );
    if (checkpoint.isNotEmpty) return true;
    final waiting = await _rows(
      "SELECT 1 FROM outbox_jobs WHERE kind='repair_page' AND target_id=? "
      "AND target_revision=? AND status='pending'",
      [id, revision],
    );
    if (waiting.isNotEmpty) return true;
    // A pass already leased by background synthesis keeps running.
    await _sql(
      "UPDATE outbox_jobs SET status='cancelled',lease_until=NULL "
      "WHERE target_id=? AND kind='repair_page' AND status='pending'",
      [id],
    );
    await _enqueue('repair_page', id, revision, await _advance());
    return true;
  });

  Future<void> deleteMeeting(
    String id, {
    bool byRetention = false,
    bool keepAudio = false,
  }) => _write(() async {
    if (id.trim().isEmpty) throw ArgumentError('Meeting ID is empty');
    if (await isMeetingDeleted(id)) return;
    await _sql('DELETE FROM meeting_speaker_names WHERE meeting_id=?', [id]);
    final linkedRecording = (await _rows(
      "SELECT json_extract(payload,'\$.recording_id') AS recording_id FROM meeting_records WHERE id=?",
      [id],
    )).firstOrNull?.readNullable<String>('recording_id');
    await _sql(
      "INSERT INTO meeting_records (id,payload) VALUES (?,'null') "
      "ON CONFLICT(id) DO UPDATE SET payload='null'",
      [id],
    );
    if (linkedRecording != null) {
      await _sql('''
        CREATE TABLE IF NOT EXISTS deleted_meeting_recordings (
          id TEXT PRIMARY KEY REFERENCES meeting_records(id),
          recording_id TEXT NOT NULL
        )
      ''');
      await _sql('INSERT INTO deleted_meeting_recordings VALUES (?,?)', [
        id,
        linkedRecording,
      ]);
    }
    if (byRetention || keepAudio) {
      await _sql('''
        CREATE TABLE IF NOT EXISTS meeting_deletion_reasons (
          id TEXT PRIMARY KEY REFERENCES meeting_records(id),
          reason TEXT NOT NULL
        )
      ''');
      await _sql('INSERT INTO meeting_deletion_reasons VALUES (?,?)', [
        id,
        byRetention ? 'retention' : 'reset',
      ]);
    }
    final sequence = await _advance();
    final sources = await _rows(
      "SELECT id FROM source_heads WHERE meeting_id=? AND state<>'deleted'",
      [id],
    );
    for (final source in sources) {
      final sourceId = source.read<String>('id');
      await _lifecycle(
        sourceId,
        _hash(['meeting-delete', id, sequence, sourceId]),
        purge: true,
      );
    }
    final account = 'meeting-account:$id';
    await _sql(
      "UPDATE page_versions SET payload=NULL,health='sourceRemoved' WHERE page_id=?",
      [account],
    );
    await _cancelJobs(account, ['repair_page', 'reindex_page']);
    await _clearSynthesisProgress(id);
    await _sql(
      "DELETE FROM synthesis_state WHERE job_id IN (SELECT id FROM outbox_jobs "
      "WHERE (kind='repair_page' AND target_id=?) OR "
      "(kind='synthesize_source' AND target_id IN "
      "(SELECT id FROM source_heads WHERE meeting_id=?)))",
      [account, id],
    );
  });

  Future<void> putMeeting(Meeting meeting) => _write(() async {
    await _requireLiveMeeting(meeting.id);
    final rows = await _rows(
      'SELECT payload FROM meeting_records WHERE id = ?',
      [meeting.id],
    );
    final payload = _encode(meeting.toJson());
    if (rows.isNotEmpty) {
      if (rows.single.read<String>('payload') != payload) {
        _fail(
          'version_conflict',
          'Meeting metadata already exists with different values',
        );
      }
      return;
    }
    await _sql('INSERT INTO meeting_records (id,payload) VALUES (?,?)', [
      meeting.id,
      payload,
    ]);
  });

  /// Register locally recovered meeting metadata without rewriting an existing record.
  Future<void> putMeetingIfAbsent(Meeting meeting) => _write(() async {
    await _requireLiveMeeting(meeting.id);
    await _sql(
      'INSERT OR IGNORE INTO meeting_records (id,payload) VALUES (?,?)',
      [meeting.id, _encode(meeting.toJson())],
    );
  });

  /// Atomically import explicit meeting metadata and its canonical source.
  /// A rejected revision cannot leave a newly-created empty meeting behind.
  Future<CommitReceipt> ingestMeetingSource(
    Meeting meeting,
    SourceInput input,
  ) => ingestMeetingSources(meeting, [
    input,
  ]).then((receipts) => receipts.single);

  /// Atomically import a meeting and all of its transcript sources.
  Future<List<CommitReceipt>> ingestMeetingSources(
    Meeting meeting,
    List<SourceInput> inputs,
  ) {
    if (inputs.isEmpty) throw ArgumentError('At least one source is required');
    if (inputs.any((input) => input.meetingId != meeting.id)) {
      throw ArgumentError('Source must belong to the supplied meeting');
    }
    return _read(() async {
      await putMeeting(meeting);
      return [for (final input in inputs) await ingest(input)];
    });
  }

  /// The stored metadata for meeting [id], or null. With [includeWithdrawn]
  /// false, a meeting that has source heads needs at least one active head.
  Future<Meeting?> readMeeting(
    String id, {
    bool includeWithdrawn = true,
  }) async {
    final sourceFilter = includeWithdrawn ? '' : _meetingVisibility;
    final rows = await _rows(
      "SELECT m.payload FROM meeting_records m WHERE m.id=? AND m.payload<>'null' "
      '$sourceFilter',
      [id],
    );
    if (rows.isEmpty) return null;
    return Meeting.fromJson(_decode(rows.single.read<String>('payload')));
  }

  /// Host browser API. Metadata is stored with the canonical evidence, not a
  /// second app-owned manifest. Pagination is ordered by stable identity.
  Future<List<Meeting>> listMeetings({int offset = 0, int limit = 100}) async {
    if (offset < 0 || limit < 1 || limit > 100) throw ArgumentError('bounds');
    final rows = await _rows(
      "SELECT payload FROM meeting_records WHERE payload<>'null' ORDER BY id LIMIT ? OFFSET ?",
      [limit, offset],
    );
    return rows
        .map((r) => Meeting.fromJson(_decode(r.read<String>('payload'))))
        .toList();
  }

  Future<List<SourceSnapshot>> listSources({
    required String meetingId,
    int offset = 0,
    int limit = 100,
  }) => _read(() async {
    if (offset < 0 || limit < 1 || limit > 100) throw ArgumentError('bounds');
    final rows = await _rows(
      '''
      WITH transcript_order AS (
        SELECT h.id, v.recorded_at,
          CASE WHEN h.id LIKE 'asr/%' AND h.kind='transcript'
            THEN json_extract('[' || replace(json_quote(h.id), '/', '","') || ']', '\$[3]')
          END AS epoch,
          json_extract(v.payload,'\$.start_ms') AS start_ms
        FROM source_heads h JOIN source_versions v
          ON v.source_id=h.id AND v.revision=h.revision
        WHERE h.meeting_id=? AND h.state='active'
      )
      SELECT id FROM transcript_order
      ORDER BY recorded_at, CASE WHEN epoch IS NULL THEN -1
        WHEN epoch='initial' THEN 0 ELSE CAST(substr(epoch,instr(epoch,'-')+1) AS INTEGER)
      END, coalesce(start_ms,0), id LIMIT ? OFFSET ?
      ''',
      [meetingId, limit, offset],
    );
    return [
      for (final row in rows) ?(await readSource(row.read<String>('id'))),
    ];
  });

  Future<CommitReceipt?> inspectOperation(String id) async {
    final rows = await _rows(
      'SELECT receipt FROM operation_receipts WHERE operation_id = ?',
      [id],
    );
    return rows.isEmpty
        ? null
        : CommitReceipt.fromJson(_decode(rows.single.read<String>('receipt')));
  }

  Future<CommitReceipt?> _replay(String id, Object request) async {
    final rows = await _rows(
      'SELECT * FROM operation_receipts WHERE operation_id = ?',
      [id],
    );
    if (rows.isEmpty) return null;
    if (rows.single.read<String>('request_hash') != _hash(request)) {
      _fail(
        'idempotency_conflict',
        'Operation ID was used with a different request',
      );
    }
    return CommitReceipt.fromJson(_decode(rows.single.read<String>('receipt')));
  }

  Future<CommitReceipt> _receipt(CommitReceipt receipt, Object request) async {
    await _sql('INSERT INTO operation_receipts VALUES (?,?,?)', [
      receipt.operationId,
      _hash(request),
      _encode(receipt.toJson()),
    ]);
    return receipt;
  }

  Future<CommitReceipt> ingest(SourceInput input) => _write(() async {
    if (input.meetingId case final id?) await _requireLiveMeeting(id);
    final request = {'kind': 'ingest', 'input': input.toJson()};
    final replay = await _replay(input.eventId, request);
    if (replay != null) return replay;
    // Every stored revision must read back: an input whose metadata does not
    // survive its own encoding (e.g. a year after 9999) is rejected here
    // rather than becoming an unreadable revision later.
    try {
      SourceInput.fromJson(_decode(_encode(input.toJson())));
    } on Object {
      _fail('invalid_request', 'Source metadata cannot be stored exactly');
    }
    final heads = await _rows('SELECT * FROM source_heads WHERE id = ?', [
      input.sourceId,
    ]);
    final head = heads.isEmpty ? null : heads.single;
    if (head != null && head.read<String>('state') != 'active') {
      _fail('source_unavailable', 'Source is excluded or deleted');
    }
    if (head != null &&
        (head.read<String>('kind') != input.kind.name ||
            head.readNullable<String>('meeting_id') != input.meetingId)) {
      _fail(
        'version_conflict',
        'Source identity cannot change kind or meeting',
      );
    }
    if (input.meetingId != null &&
        (await _rows('SELECT id FROM meeting_records WHERE id = ?', [
          input.meetingId!,
        ])).isEmpty) {
      _fail('invalid_request', 'Meeting must exist before its transcript');
    }
    // Event identity is separate from the complete semantic revision payload.
    final semantic = Map<String, dynamic>.from(input.toJson())
      ..remove('event_id');
    final hash = _hash(semantic);
    final existing = await _rows(
      'SELECT * FROM source_versions WHERE source_id = ? AND revision = ?',
      [input.sourceId, input.revision],
    );
    if (existing.isNotEmpty) {
      if (existing.single.read<String>('payload_hash') != hash) {
        _fail(
          'idempotency_conflict',
          'Source revision has different content or metadata',
        );
      }
      return _receipt(
        CommitReceipt(
          operationId: input.eventId,
          sequence: existing.single.read<int>('commit_sequence'),
          kind: 'ingest',
          changedRevisions: {input.sourceId: input.revision},
        ),
        request,
      );
    }
    final previous = head?.read<int>('revision') ?? 0;
    if (input.revision != previous + 1) {
      _fail('version_conflict', 'Source revisions must be contiguous');
    }
    if (previous > 0 &&
        (input.reason == null || input.reason!.trim().isEmpty)) {
      _fail('invalid_request', 'A source correction requires a reason');
    }
    for (final ref in input.replaces) {
      if (ref.sourceId != input.sourceId ||
          ref.revision != previous ||
          previous == 0) {
        _fail(
          'invalid_request',
          'Only the same-source predecessor replacement is implemented',
        );
      }
    }
    final seq = await _advance();
    if (head == null) {
      await _sql('INSERT INTO source_heads VALUES (?,?,?,?,?,?)', [
        input.sourceId,
        input.kind.name,
        input.meetingId,
        input.revision,
        1,
        'active',
      ]);
    } else {
      await _sql(
        'UPDATE source_heads SET revision = ?, generation = generation + 1 WHERE id = ?',
        [input.revision, input.sourceId],
      );
    }
    await _sql('DELETE FROM embedding_vectors WHERE source_id=?', [
      input.sourceId,
    ]);
    await _sql('DELETE FROM embedding_plans WHERE source_id=?', [
      input.sourceId,
    ]);
    await _sql('INSERT INTO source_versions VALUES (?,?,?,?,?,?,?,?)', [
      input.sourceId,
      input.revision,
      _encode(input.toJson()),
      hash,
      input.content,
      input.recordedAt.microsecondsSinceEpoch,
      _clock().toUtc().microsecondsSinceEpoch,
      seq,
    ]);
    // Only the current revision is searchable; older chunks stay citable.
    await _sql('DELETE FROM retrieval_fts WHERE source_id=?', [input.sourceId]);
    await _db.writeChunks(
      input.sourceId,
      input.revision,
      ChunkSearch.chunksFor(input),
      indexed: true,
      languages: input.passageLanguages,
    );
    if (input.meetingId case final id?
        when input.kind == SourceKind.transcript) {
      await _updateSpeakerIndex(
        id,
        await speakerNames(id),
        sourceId: input.sourceId,
      );
    }
    final jobs = <String>[];
    if (previous > 0) {
      await _sql(
        'UPDATE retrieval_chunks SET speaker_names=NULL '
        'WHERE source_id=? AND revision=? AND speaker_names IS NOT NULL',
        [input.sourceId, previous],
      );
      jobs.addAll(await _invalidate(input.sourceId, seq, purge: false));
    }
    await _clearSynthesisProgress(input.meetingId);
    await _cancelJobs(input.sourceId, ['synthesize_source']);
    jobs.add(
      await _enqueue('synthesize_source', input.sourceId, input.revision, seq),
    );
    return _receipt(
      CommitReceipt(
        operationId: input.eventId,
        sequence: seq,
        kind: 'ingest',
        changedRevisions: {input.sourceId: input.revision},
        jobIds: jobs,
      ),
      request,
    );
  });

  /// The stored revision [revision] (default: the current one) of an active
  /// source, read together with its head in one statement, so an exclusion
  /// or deletion is entirely before or after it. Null when the source is
  /// missing, excluded or deleted, or the revision is not stored. The
  /// record's input is null when the stored payload does not read back as
  /// exactly this row (see [_verifiedInput]): such a revision is
  /// unavailable, never shown. Every read, reopen and release of source text
  /// goes through this check.
  Future<(QueryRow, SourceInput?)?> _storedRevision(
    String id, {
    int? revision,
  }) async {
    final rows = await _rows(
      'SELECT h.revision AS head_revision, h.generation, h.kind, '
      'h.meeting_id, v.revision, v.payload, v.recorded_at, '
      'v.commit_sequence, $_contentMatches '
      'FROM source_heads h JOIN source_versions v '
      'ON v.source_id = h.id '
      'AND v.revision = ${revision == null ? 'h.revision' : '?'} '
      "WHERE h.id = ? AND h.state = 'active'",
      [?revision, id],
    );
    if (rows.isEmpty) return null;
    return (rows.single, _verifiedInput(id, rows.single));
  }

  Future<SourceSnapshot?> readSource(String id, {int? revision}) async {
    final stored = await _storedRevision(id, revision: revision);
    final input = stored?.$2;
    if (stored == null || input == null) return null;
    return SourceSnapshot(
      input: input,
      generation: stored.$1.read<int>('generation'),
      state: SourceState.active,
      commitSequence: stored.$1.read<int>('commit_sequence'),
    );
  }

  /// Withdraws a current revision whose payload no longer reads back from
  /// every derived index and records why (a code, never its text), so
  /// search, embedding work and coverage agree that it is unavailable.
  Future<void> _withholdRevision(String sourceId, int revision) async {
    await _sql('DELETE FROM retrieval_fts WHERE source_id=? AND revision=?', [
      sourceId,
      revision,
    ]);
    await _sql(
      'DELETE FROM retrieval_chunks WHERE source_id=? AND revision=?',
      [sourceId, revision],
    );
    await _sql(
      'DELETE FROM embedding_plans WHERE source_id=? AND source_revision=?',
      [sourceId, revision],
    );
    await _sql(
      'DELETE FROM embedding_vectors WHERE source_id=? AND source_revision=?',
      [sourceId, revision],
    );
    await _sql('INSERT OR REPLACE INTO derived_index_skips VALUES (?,?,?)', [
      sourceId,
      revision,
      'unreadable_source',
    ]);
  }

  /// Exact substring lookup over eligible current originals; this is not RAG.
  Future<List<SourceSnapshot>> findSources(
    String text, {
    int limit = 20,
  }) => _read(() async {
    if (text.trim().isEmpty || limit < 1 || limit > 100) {
      _fail(
        'invalid_request',
        'Nonempty text and a limit from 1 to 100 required',
      );
    }
    final rows = await _rows(
      'SELECT v.source_id FROM source_versions v JOIN source_heads s '
      "ON s.id=v.source_id AND s.revision=v.revision WHERE s.state='active' "
      'AND (instr(lower(v.content),lower(?)) > 0 '
      'OR instr(lower($_speakerLabelSql),lower(?)) > 0 OR EXISTS ('
      'SELECT 1 FROM retrieval_chunks c JOIN json_each(c.speaker_names) n '
      'WHERE c.source_id=s.id AND c.revision=s.revision AND instr(n.value,?) > 0)) '
      'ORDER BY v.recorded_at,v.source_id LIMIT ?',
      [text, text.trim(), SpeakerNames.key(text), limit],
    );
    final results = <SourceSnapshot>[];
    for (final row in rows) {
      final source = await readSource(row.read<String>('source_id'));
      if (source != null) results.add(source);
    }
    return results;
  });

  /// Bounded literal search over current page titles, headings and prose.
  /// Metadata, links and unavailable pages are not searchable content.
  Future<List<PageSnapshot>> findPages(String text, {int limit = 20}) =>
      _read(() async {
        if (text.trim().isEmpty || limit < 1 || limit > 100) {
          _fail(
            'invalid_request',
            'Nonempty text and a limit from 1 to 100 required',
          );
        }
        final rows = await _rows(
          r'''
SELECT v.page_id FROM page_versions v
JOIN page_heads h ON h.id=v.page_id AND h.revision=v.revision
WHERE v.payload IS NOT NULL
AND NOT EXISTS (
  SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id=d.source_id
  WHERE d.page_id=v.page_id AND d.page_revision=v.revision AND s.state != 'active'
)
AND (
  instr(lower(json_extract(v.payload,'$.title')),lower(?)) > 0
  OR EXISTS (
    SELECT 1 FROM json_each(v.payload,'$.blocks') b
    WHERE instr(lower(json_extract(b.value,'$.heading')),lower(?)) > 0
       OR instr(lower(json_extract(b.value,'$.body')),lower(?)) > 0
  )
)
ORDER BY v.page_id LIMIT ?
''',
          [text, text, text, limit],
        );
        final results = <PageSnapshot>[];
        for (final row in rows) {
          final page = await readPage(row.read<String>('page_id'));
          if (page?.page != null) results.add(page!);
        }
        return List.unmodifiable(results);
      });

  Future<PageSnapshot?> readPage(String id, {int? revision}) => _read(() async {
    final heads = await _rows('SELECT revision FROM page_heads WHERE id = ?', [
      id,
    ]);
    if (heads.isEmpty) return null;
    final rev = revision ?? heads.single.read<int>('revision');
    final rows = await _rows(
      'SELECT * FROM page_versions WHERE page_id = ? AND revision = ?',
      [id, rev],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final blocked = await _rows(
      'SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id=d.source_id WHERE d.page_id=? AND d.page_revision=? AND s.state != \'active\' LIMIT 1',
      [id, rev],
    );
    final payload = row.readNullable<String>('payload');
    return PageSnapshot(
      page: payload == null || blocked.isNotEmpty
          ? null
          : PageDraft.fromJson(_decode(payload)),
      pageId: id,
      revision: rev,
      health: EvidenceHealth.values.byName(row.read<String>('health')),
      commitSequence: row.read<int>('commit_sequence'),
    );
  });

  Future<List<SourceRead>> pageReadSet(
    String id, {
    int? revision,
  }) => _read(() async {
    final snapshot = await readPage(id, revision: revision);
    if (snapshot == null || snapshot.page == null) {
      _fail('source_unavailable', 'Page content is unavailable');
    }
    final rows = await _rows(
      'SELECT DISTINCT s.id,s.revision,s.generation FROM source_dependencies d JOIN source_heads s ON s.id=d.source_id WHERE d.page_id=? AND d.page_revision=?',
      [id, snapshot.revision],
    );
    return rows
        .map(
          (r) => SourceRead(
            sourceId: r.read<String>('id'),
            revision: r.read<int>('revision'),
            generation: r.read<int>('generation'),
          ),
        )
        .toList(growable: false);
  });

  /// The exact source revisions a page revision was written from. Unlike
  /// [pageReadSet], which a writer revalidates against current heads, this is
  /// provenance: what text the page actually reflects.
  Future<List<SourceRef>> pageDependencies(
    String id, {
    int? revision,
  }) => _read(() async {
    final snapshot = await readPage(id, revision: revision);
    if (snapshot == null || snapshot.page == null) {
      _fail('source_unavailable', 'Page content is unavailable');
    }
    final rows = await _rows(
      'SELECT DISTINCT source_id,source_revision FROM source_dependencies WHERE page_id=? AND page_revision=?',
      [id, snapshot.revision],
    );
    return [
      for (final r in rows)
        SourceRef(
          sourceId: r.read<String>('source_id'),
          revision: r.read<int>('source_revision'),
        ),
    ];
  });

  Future<void> revalidate(List<SourceRead> reads) =>
      _read(() => _validateSources(reads));

  Future<void> _validateSources(List<SourceRead> reads) async {
    final seen = <String>{};
    for (final read in reads) {
      if (!seen.add(read.sourceId)) {
        _fail('invalid_request', 'Duplicate source read');
      }
      final rows = await _rows('SELECT * FROM source_heads WHERE id = ?', [
        read.sourceId,
      ]);
      if (rows.isEmpty || rows.single.read<String>('state') != 'active') {
        _fail('source_unavailable', 'A source is unavailable');
      }
      if (rows.single.read<int>('revision') != read.revision ||
          rows.single.read<int>('generation') != read.generation) {
        _fail('version_conflict', 'Source changed after it was read');
      }
    }
  }

  Future<CommitReceipt> commit(
    ChangeSet change, {
    bool rebuildUnavailable = false,
    MeetingManifest? synthesisManifest,
    bool synthesisAccountHeadOnly = false,
    void Function()? beforePublish,
  }) => _write(() async {
    final request = {
      'kind': 'commit',
      'change': change.toJson(),
      'rebuild_unavailable': rebuildUnavailable,
      if (synthesisManifest != null) 'manifest': synthesisManifest.toJson(),
      if (synthesisAccountHeadOnly) 'synthesis_account_head_only': true,
    };
    final replay = await _replay(change.operationId, request);
    if (replay != null) return replay;
    if (change.expectedSequence != null &&
        change.expectedSequence != await sequence) {
      _fail('context_conflict', 'Run context changed');
    }
    if (change.policyVersion != await policyVersion) {
      _fail('policy_denied', 'Processing policy changed');
    }
    if (change.lease != null) {
      final lease = change.lease!;
      await _checkLease(lease);
      switch (lease.kind) {
        case 'synthesize_source':
          if (synthesisManifest == null &&
              await _progressRow(lease.id) != null) {
            _fail(
              'invalid_request',
              'Windowed publication requires synthesis coverage',
            );
          }
          if (!change.sourceReads.any(
            (r) =>
                r.sourceId == lease.targetId &&
                r.revision == lease.targetRevision,
          )) {
            _fail(
              'lease_conflict',
              'Synthesis result must read its target source revision',
            );
          }
        case 'repair_page':
          if ((synthesisManifest == null &&
                  !change.pages.any((p) => p.id == lease.targetId)) ||
              change.expectedPageRevisions[lease.targetId] !=
                  lease.targetRevision) {
            _fail(
              'lease_conflict',
              'Repair result must update its target page revision',
            );
          }
        default:
          _fail('lease_conflict', 'This job kind cannot commit notebook pages');
      }
    }
    Map<String, dynamic>? synthesisCoverage;
    final account = synthesisManifest == null
        ? null
        : 'meeting-account:${synthesisManifest.meetingId}';
    final retireAccount =
        change.lease?.kind == 'repair_page' &&
        synthesisManifest?.sources.isEmpty == true &&
        change.pages.isEmpty;
    if (synthesisAccountHeadOnly && account == null) {
      _fail('invalid_request', 'Head-only account requires synthesis coverage');
    }
    if (synthesisManifest != null) {
      await _validateManifest(
        change,
        synthesisManifest,
        accountHeadOnly: synthesisAccountHeadOnly,
        retireAccount: retireAccount,
      );
      synthesisCoverage = await _synthesisCoverage(change, synthesisManifest);
    } else if (change.pages.isEmpty) {
      _fail('invalid_request', 'No-change requires synthesis coverage');
    }
    await _validateSources(change.sourceReads);
    final heads = await _rows('SELECT * FROM page_heads');
    final revisions = {
      for (final row in heads)
        row.read<String>('id'): row.read<int>('revision'),
    };
    final parents = {
      for (final row in heads)
        row.read<String>('id'): row.readNullable<String>('parent_id'),
    };
    for (final entry in change.expectedPageRevisions.entries) {
      if ((revisions[entry.key] ?? 0) != entry.value) {
        _fail('version_conflict', 'Page changed after it was read');
      }
    }
    final proposed = <String, PageDraft>{};
    final sourceReads = {
      for (final read in change.sourceReads) read.sourceId: read,
    };
    // Carry the provenance of every supplied primary/derived context forward.
    // This deliberately over-approximates dependencies at page granularity.
    final inherited = <(String, int)>{
      for (final read in change.sourceReads) (read.sourceId, read.revision),
    };
    for (final ref in change.observedSourceRefs) {
      if (!sourceReads.containsKey(ref.sourceId)) {
        _fail('invalid_request', 'Observed originals require a head fence');
      }
      if ((await _rows(
        'SELECT 1 FROM source_versions WHERE source_id=? AND revision=?',
        [ref.sourceId, ref.revision],
      )).isEmpty) {
        _fail(
          'source_unavailable',
          'Observed original revision is unavailable',
        );
      }
      inherited.add((ref.sourceId, ref.revision));
    }
    final contextPages = <(String, int)>{
      for (final entry in change.expectedPageRevisions.entries)
        if (entry.value > 0 &&
            !(synthesisAccountHeadOnly && entry.key == account))
          (entry.key, entry.value),
      for (final entry in change.pinnedPageRevisions.entries)
        for (final revision in entry.value) (entry.key, revision),
    };
    for (final contextPage in contextPages) {
      final entry = MapEntry(contextPage.$1, contextPage.$2);
      final versions = await _rows(
        'SELECT payload FROM page_versions WHERE page_id=? AND revision=?',
        [entry.key, entry.value],
      );
      if (versions.isEmpty) {
        _fail('source_unavailable', 'Context page revision is unavailable');
      }
      final version = versions.single;
      final blocked = await _rows(
        'SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id=d.source_id WHERE d.page_id=? AND d.page_revision=? AND s.state != \'active\' LIMIT 1',
        [entry.key, entry.value],
      );
      if (version.readNullable<String>('payload') == null ||
          blocked.isNotEmpty) {
        final replacements = change.pages.where((p) => p.id == entry.key);
        if (!rebuildUnavailable ||
            replacements.isEmpty ||
            change.sourceReads.isEmpty ||
            replacements.single.blocks.any(
              (b) => b.evidence.isEmpty || b.inference,
            )) {
          _fail(
            'source_unavailable',
            'Unavailable pages require explicit evidence-backed host rebuild',
          );
        }
        continue;
      }
      for (final dep in await _rows(
        'SELECT source_id,source_revision FROM source_dependencies WHERE page_id=? AND page_revision=?',
        [entry.key, entry.value],
      )) {
        final id = dep.read<String>('source_id');
        if (!sourceReads.containsKey(id)) {
          _fail(
            'invalid_request',
            'Derived page context requires its primary source read set',
          );
        }
        inherited.add((id, dep.read<int>('source_revision')));
      }
    }
    for (final page in change.pages) {
      if (proposed.containsKey(page.id)) {
        _fail('invalid_request', 'Duplicate page mutation');
      }
      proposed[page.id] = page;
      if (!change.expectedPageRevisions.containsKey(page.id)) {
        _fail(
          'invalid_request',
          'Every write requires an expected page revision',
        );
      }
      parents[page.id] = page.parentId;
      final blockIds = <String>{};
      for (final block in page.blocks) {
        if (!blockIds.add(block.id)) {
          _fail('invalid_request', 'Duplicate block ID');
        }
        for (final ref in block.evidence) {
          final read = sourceReads[ref.sourceId];
          if (read == null) {
            _fail(
              'invalid_request',
              'Evidence source is missing from read set',
            );
          }
          if (ref.revision != read.revision && !ref.historical) {
            _fail(
              'version_conflict',
              'Older evidence must be explicitly historical',
            );
          }
          final versions = await _rows(
            'SELECT ${ref.endUtf16 == null ? '1' : 'content'} FROM source_versions WHERE source_id=? AND revision=?',
            [ref.sourceId, ref.revision],
          );
          if (versions.isEmpty) {
            _fail('source_unavailable', 'Evidence revision does not exist');
          }
          if (ref.endUtf16 case final end?) {
            final text = versions.single.read<String>('content');
            bool splitsSurrogate(int offset) =>
                offset > 0 &&
                offset < text.length &&
                (text.codeUnitAt(offset - 1) & 0xfc00) == 0xd800 &&
                (text.codeUnitAt(offset) & 0xfc00) == 0xdc00;
            if (end > text.length ||
                splitsSurrogate(ref.startUtf16!) ||
                splitsSurrogate(end)) {
              _fail(
                'invalid_request',
                'Evidence span is outside the exact original',
              );
            }
          }
        }
      }
    }
    // Validate the final graph, including all pages in this transaction.
    for (final id in parents.keys) {
      final seen = <String>{};
      String? cursor = id;
      while (cursor != null) {
        if (!parents.containsKey(cursor)) {
          _fail('invalid_request', 'Parent page does not exist');
        }
        if (!seen.add(cursor)) _fail('invalid_request', 'Page parent cycle');
        cursor = parents[cursor];
      }
    }
    for (final page in change.pages) {
      for (final link in page.links) {
        if (link.fromBlockId != null &&
            !page.blocks.any((b) => b.id == link.fromBlockId)) {
          _fail('invalid_request', 'Link origin block does not exist');
        }
        final target = proposed[link.targetPageId];
        final newRevision = (revisions[link.targetPageId] ?? 0) + 1;
        PageDraft? targetPage;
        if (target != null &&
            (link.targetRevision == null ||
                link.targetRevision == newRevision)) {
          targetPage = target;
        } else {
          if (link.targetRevision == null &&
              !change.expectedPageRevisions.containsKey(link.targetPageId)) {
            _fail(
              'invalid_request',
              'Current link targets require a page read version',
            );
          }
          targetPage = (await readPage(
            link.targetPageId,
            revision: link.targetRevision,
          ))?.page;
        }
        if (targetPage == null) {
          _fail('invalid_request', 'Link target is unavailable');
        }
        if (link.targetBlockId != null &&
            !targetPage.blocks.any((b) => b.id == link.targetBlockId)) {
          _fail('invalid_request', 'Target block does not exist');
        }
      }
    }
    // Validation may take time. Fence expiration again before publishing writes.
    if (change.lease != null) await _checkLease(change.lease!);
    final synthesisDeadline = synthesisManifest == null
        ? null
        : (await _rows('SELECT lease_until FROM outbox_jobs WHERE id=?', [
            change.lease!.id,
          ])).single.read<int>('lease_until');
    beforePublish?.call();
    var dependenciesChanged = false;
    if (change.pages.isEmpty && account != null && !retireAccount) {
      final revision = change.expectedPageRevisions[account]!;
      for (final dependency in inherited) {
        if ((await _rows(
          'SELECT 1 FROM source_dependencies WHERE page_id=? AND page_revision=? AND source_id=? AND source_revision=?',
          [account, revision, dependency.$1, dependency.$2],
        )).isEmpty) {
          await _sql('INSERT INTO source_dependencies VALUES (?,?,?,?)', [
            account,
            revision,
            dependency.$1,
            dependency.$2,
          ]);
          dependenciesChanged = true;
        }
      }
    }
    final seq = change.pages.isEmpty && !dependenciesChanged && !retireAccount
        ? await sequence
        : await _advance();
    final changed = <String, int>{};
    final jobs = <String>[];
    if (retireAccount) {
      final revision = revisions[account]! + 1;
      changed[account!] = revision;
      await _sql(
        "INSERT INTO page_versions VALUES (?,?,NULL,'sourceRemoved',?)",
        [account, revision, seq],
      );
      await _sql('UPDATE page_heads SET revision=? WHERE id=?', [
        revision,
        account,
      ]);
    }
    for (final page in change.pages) {
      final revision = (revisions[page.id] ?? 0) + 1;
      changed[page.id] = revision;
      await _sql(
        'INSERT INTO page_heads(id,revision,parent_id) VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,parent_id=excluded.parent_id',
        [page.id, revision, page.parentId],
      );
      await _sql('INSERT INTO page_versions VALUES (?,?,?,?,?)', [
        page.id,
        revision,
        _encode(page.toJson()),
        'supported',
        seq,
      ]);
      for (final dependency in inherited) {
        await _sql(
          'INSERT OR IGNORE INTO source_dependencies VALUES (?,?,?,?)',
          [page.id, revision, dependency.$1, dependency.$2],
        );
      }
      for (final block in page.blocks) {
        for (final ref in block.evidence) {
          await _sql(
            'INSERT OR IGNORE INTO source_dependencies VALUES (?,?,?,?)',
            [page.id, revision, ref.sourceId, ref.revision],
          );
        }
      }
      await _cancelJobs(page.id, [
        'reindex_page',
        'repair_page',
      ], except: change.lease?.id);
      jobs.add(await _enqueue('reindex_page', page.id, revision, seq));
    }
    if (change.lease != null) {
      if (synthesisManifest != null) await _checkLease(change.lease!);
      // A page update may supersede its own repair job. Complete the validated
      // delivery here, atomically with its result, without re-dispatching it.
      await _sql(
        'UPDATE outbox_jobs SET status=\'succeeded\',lease_until=NULL WHERE id=?',
        [change.lease!.id],
      );
    }
    final receipt = await _receipt(
      CommitReceipt(
        operationId: change.operationId,
        sequence: seq,
        kind: 'commit',
        changedRevisions: changed,
        jobIds: jobs,
      ),
      request,
    );
    if (synthesisManifest != null) {
      await _retireCoveredSynthesisJobs(change.lease!, synthesisManifest);
      await _sql('INSERT OR REPLACE INTO synthesis_state VALUES (?,?,?,?,?)', [
        change.lease!.id,
        'completed',
        null,
        _encode(synthesisCoverage!),
        _encode(receipt.toJson()),
      ]);
      await _clearSynthesisProgress(synthesisManifest.meetingId);
      beforePublish?.call();
      if (synthesisDeadline! <= _clock().toUtc().microsecondsSinceEpoch) {
        _fail('lease_conflict', 'Synthesis lease expired during publication');
      }
    }
    return receipt;
  });

  Future<CommitReceipt> excludeSource(
    String id, {
    required String operationId,
  }) => _lifecycle(id, operationId, purge: false);

  Future<CommitReceipt> deleteSource(
    String id, {
    required String operationId,
    int? expectedRevision,
  }) => _lifecycle(
    id,
    operationId,
    purge: true,
    expectedRevision: expectedRevision,
  );

  Future<CommitReceipt> _lifecycle(
    String id,
    String operationId, {
    required bool purge,
    int? expectedRevision,
  }) => _write(() async {
    if (id.trim().isEmpty || operationId.trim().isEmpty) {
      _fail('invalid_request', 'IDs must not be empty');
    }
    final request = {
      'kind': purge ? 'delete' : 'exclude',
      'source_id': id,
      'expected_revision': ?expectedRevision,
    };
    final replay = await _replay(operationId, request);
    if (replay != null) return replay;
    final rows = await _rows('SELECT * FROM source_heads WHERE id=?', [id]);
    if (rows.isEmpty) _fail('source_unavailable', 'Source does not exist');
    final head = rows.single;
    if (expectedRevision != null &&
        head.read<int>('revision') != expectedRevision) {
      _fail('version_conflict', 'Source revision changed');
    }
    final state = purge ? 'deleted' : 'excluded';
    if (head.read<String>('state') == 'deleted' ||
        head.read<String>('state') == state) {
      return _receipt(
        CommitReceipt(
          operationId: operationId,
          sequence: await sequence,
          kind: state,
        ),
        request,
      );
    }
    final meetingId = head.readNullable<String>('meeting_id');
    final seq = await _advance();
    final generation = head.read<int>('generation') + 1;
    await _sql('UPDATE source_heads SET state=?,generation=? WHERE id=?', [
      state,
      generation,
      id,
    ]);
    await _sql('DELETE FROM embedding_vectors WHERE source_id=?', [id]);
    await _sql('DELETE FROM embedding_plans WHERE source_id=?', [id]);
    await _sql('DELETE FROM retrieval_fts WHERE source_id=?', [id]);
    await _sql('DELETE FROM retrieval_chunks WHERE source_id=?', [id]);
    await _sql('DELETE FROM derived_index_skips WHERE source_id=?', [id]);
    final jobs = await _invalidate(id, seq, purge: purge);
    await _clearSynthesisProgress(meetingId);
    await _cancelJobs(id, ['synthesize_source']);
    if (purge) {
      await _sql('DELETE FROM source_versions WHERE source_id=?', [id]);
    }
    await _sql('INSERT INTO lifecycle_events VALUES (?,?,?,?,?)', [
      operationId,
      id,
      generation,
      state,
      seq,
    ]);
    return _receipt(
      CommitReceipt(
        operationId: operationId,
        sequence: seq,
        kind: state,
        jobIds: jobs,
      ),
      request,
    );
  });

  Future<List<String>> _invalidate(
    String sourceId,
    int seq, {
    required bool purge,
  }) async {
    final dependencies = await _rows(
      'SELECT DISTINCT page_id,page_revision FROM source_dependencies WHERE source_id=?',
      [sourceId],
    );
    final pages = <String>{};
    for (final dep in dependencies) {
      final id = dep.read<String>('page_id');
      pages.add(id);
      await _sql(
        purge
            ? 'UPDATE page_versions SET payload=NULL,health=\'sourceRemoved\' WHERE page_id=? AND revision=?'
            : 'UPDATE page_versions SET health=\'stale\' WHERE page_id=? AND revision=? AND payload IS NOT NULL',
        [id, dep.read<int>('page_revision')],
      );
    }
    final jobs = <String>[];
    for (final id in pages) {
      final oldRevision = (await _rows(
        'SELECT revision FROM page_heads WHERE id=?',
        [id],
      )).single.read<int>('revision');
      if (!dependencies.any(
        (d) =>
            d.read<String>('page_id') == id &&
            d.read<int>('page_revision') == oldRevision,
      )) {
        continue;
      }
      jobs.add(await _queuePageRepair(id, oldRevision, seq));
    }
    return jobs;
  }

  Future<String> _queuePageRepair(String id, int oldRevision, int seq) async {
    final revision = oldRevision + 1;
    // Invalidations are visible revisions too: a proposal based on the old
    // page cannot remove its citations and accidentally resurrect its prose.
    await _sql(
      'INSERT INTO page_versions(page_id,revision,payload,health,commit_sequence) SELECT page_id,?,payload,health,? FROM page_versions WHERE page_id=? AND revision=?',
      [revision, seq, id, oldRevision],
    );
    await _sql(
      'INSERT INTO source_dependencies SELECT page_id,?,source_id,source_revision FROM source_dependencies WHERE page_id=? AND page_revision=?',
      [revision, id, oldRevision],
    );
    await _sql('UPDATE page_heads SET revision=? WHERE id=?', [revision, id]);
    await _cancelJobs(id, ['repair_page', 'reindex_page']);
    return _enqueue('repair_page', id, revision, seq);
  }

  Future<void> _cancelJobs(
    String target,
    List<String> kinds, {
    String? except,
  }) async {
    for (final kind in kinds) {
      await _sql(
        'UPDATE outbox_jobs SET status=\'cancelled\',lease_until=NULL WHERE target_id=? AND kind=? AND status IN (\'pending\',\'leased\')'
        "${except == null ? '' : ' AND id<>?'}",
        [target, kind, ?except],
      );
    }
  }

  Future<String> _enqueue(
    String kind,
    String target,
    int revision,
    int seq,
  ) async {
    final id = _hash([kind, target, revision, seq]);
    await _sql(
      'INSERT INTO outbox_jobs(id,kind,target_id,target_revision,commit_sequence) VALUES (?,?,?,?,?)',
      [id, kind, target, revision, seq],
    );
    return id;
  }

  Future<List<Map<String, Object?>>> inspectJobs() async =>
      (await _rows('SELECT * FROM outbox_jobs ORDER BY commit_sequence,id'))
          .map((r) => Map<String, Object?>.unmodifiable(r.data))
          .toList(growable: false);

  /// An optional meeting scope restricts the claim to its synthesis jobs.
  /// Automatic claims select the newest trigger or resume a safe checkpoint.
  Future<JobLease?> claimJob({
    Duration leaseDuration = const Duration(minutes: 1),
    Set<String>? supportedKinds,
    String? synthesisMeetingId,
    bool includeAccountRepairs = false,
    bool longSynthesis = false,
    bool backgroundSynthesis = false,
    String? backgroundWindowExecutor,
  }) => _write(() async {
    if (leaseDuration.inMicroseconds <= 0 ||
        (longSynthesis && !backgroundSynthesis && synthesisMeetingId == null) ||
        (backgroundSynthesis &&
            ((!includeAccountRepairs &&
                    supportedKinds?.singleOrNull != 'synthesize_source') ||
                longSynthesis != (backgroundWindowExecutor != null))) ||
        (includeAccountRepairs &&
            (supportedKinds?.length != 2 ||
                !supportedKinds!.containsAll({
                  'synthesize_source',
                  'repair_page',
                }))) ||
        (!backgroundSynthesis && backgroundWindowExecutor != null)) {
      _fail(
        'invalid_request',
        'Invalid job lease duration or synthesis claim scope',
      );
    }
    if (supportedKinds != null && supportedKinds.isEmpty) return null;
    final now = _clock().toUtc();
    final kinds = supportedKinds == null
        ? null
        : (supportedKinds.toList()..sort());
    final oversized = longSynthesis
        ? "EXISTS (SELECT 1 FROM synthesis_state s WHERE s.job_id=outbox_jobs.id "
              "AND s.outcome='blocked' AND s.reason='oversized_scope')"
        : '0';
    final jobMeeting = includeAccountRepairs
        ? _synthesisJobMeeting('outbox_jobs')
        : """CASE WHEN outbox_jobs.kind='synthesize_source' THEN
             (SELECT h.meeting_id FROM source_heads h WHERE h.id=outbox_jobs.target_id)
             END""";
    final progress =
        'SELECT 1 FROM synthesis_progress p WHERE p.meeting_id=($jobMeeting)';
    // Existing checkpoints take precedence, even when a manual action picked
    // an older trigger. Otherwise only the newest current trigger may run.
    const currentHead =
        "h.id=outbox_jobs.target_id AND h.state='active' "
        "AND h.revision=outbox_jobs.target_revision AND h.meeting_id IS NOT NULL";
    const currentTrigger =
        "EXISTS (SELECT 1 FROM source_heads h WHERE $currentHead)";
    const newestTrigger =
        "EXISTS (SELECT 1 FROM source_heads h WHERE $currentHead AND NOT EXISTS ("
        "SELECT 1 FROM outbox_jobs newer JOIN source_heads n ON n.id=newer.target_id "
        "WHERE newer.kind='synthesize_source' AND n.meeting_id=h.meeting_id "
        "AND n.state='active' AND n.revision=newer.target_revision "
        "AND (newer.commit_sequence,newer.id)>(outbox_jobs.commit_sequence,outbox_jobs.id)))";
    final currentRepair = includeAccountRepairs
        ? "(kind='repair_page' AND ($jobMeeting) IS NOT NULL)"
        : '0';
    final resumable = backgroundWindowExecutor == null
        ? '0'
        : "($currentTrigger OR $currentRepair) AND EXISTS (SELECT 1 FROM synthesis_progress p "
              "LEFT JOIN synthesis_state s ON s.job_id=p.job_id "
              "WHERE p.job_id=outbox_jobs.id AND p.stage_attempts=0 "
              "AND (s.outcome IS NULL OR s.outcome IN ('in_progress','leased') "
              "OR s.reason='cancelled' OR (s.reason='executor_mismatch' "
              "AND json_extract(coalesce(s.manifest,'{}'),'\$.window_executor_mismatch') IS NOT ?)))";
    final unstartedRepair =
        "$currentRepair AND (attempts=0 OR $oversized OR "
        "(NOT EXISTS (SELECT 1 FROM synthesis_state s WHERE s.job_id=outbox_jobs.id) "
        "AND NOT EXISTS (SELECT 1 FROM synthesis_progress p WHERE p.job_id=outbox_jobs.id)) OR "
        "EXISTS (SELECT 1 FROM synthesis_state s WHERE s.job_id=outbox_jobs.id "
        "AND s.outcome='deferred' AND s.reason='context_conflict'))";
    final automatic = backgroundSynthesis
        ? "AND (($newestTrigger AND ((status='pending' AND attempts=0) OR $oversized)) "
              "OR ($unstartedRepair) OR ($resumable)) "
        : '';
    final activeMeeting = includeAccountRepairs
        ? _synthesisJobMeeting('a')
        : "CASE WHEN a.kind='synthesize_source' THEN "
              '(SELECT h.meeting_id FROM source_heads h WHERE h.id=a.target_id) END';
    final rows = await _rows(
      "SELECT * FROM outbox_jobs WHERE ((status='pending' AND (lease_until IS NULL OR lease_until<=? OR $oversized)) OR (status='leased' AND lease_until<=?)) "
      "$automatic"
      "AND ($oversized OR NOT EXISTS (SELECT 1 FROM synthesis_state s WHERE s.job_id=outbox_jobs.id AND s.outcome='blocked')) "
      "AND NOT EXISTS ($progress${longSynthesis ? ' AND p.job_id<>outbox_jobs.id' : ''}) "
      "${kinds == null ? '' : 'AND kind IN (${List.filled(kinds.length, '?').join(',')}) '}"
      "${includeAccountRepairs ? "AND (kind<>'repair_page' OR $currentRepair) " : ''}"
      "${synthesisMeetingId == null ? '' : 'AND ($jobMeeting)=? '}"
      "AND NOT EXISTS (SELECT 1 FROM outbox_jobs a "
      "WHERE a.status='leased' AND a.lease_until>? "
      "AND ($activeMeeting)=($jobMeeting)) "
      "ORDER BY ${includeAccountRepairs ? "kind<>'repair_page'," : ''} commit_sequence,id LIMIT 1",
      [
        now.microsecondsSinceEpoch,
        now.microsecondsSinceEpoch,
        ?backgroundWindowExecutor,
        ...?kinds,
        ?synthesisMeetingId,
        now.microsecondsSinceEpoch,
      ],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final token = row.read<int>('lease_token') + 1;
    final expires = now.add(leaseDuration);
    await _sql(
      'UPDATE outbox_jobs SET status=\'leased\',lease_token=?,lease_until=?,attempts=attempts+1 WHERE id=?',
      [token, expires.microsecondsSinceEpoch, row.read<String>('id')],
    );
    return JobLease(
      id: row.read<String>('id'),
      token: token,
      kind: row.read<String>('kind'),
      targetId: row.read<String>('target_id'),
      targetRevision: row.read<int>('target_revision'),
      expiresAt: expires,
    );
  });

  Future<void> _checkLease(JobLease lease) async {
    final rows = await _rows('SELECT * FROM outbox_jobs WHERE id=?', [
      lease.id,
    ]);
    if (rows.isEmpty) _fail('lease_conflict', 'Job does not exist');
    final r = rows.single;
    if (r.read<String>('status') != 'leased' ||
        r.read<int>('lease_token') != lease.token ||
        (r.readNullable<int>('lease_until') ?? 0) <=
            _clock().toUtc().microsecondsSinceEpoch ||
        r.read<String>('kind') != lease.kind ||
        r.read<String>('target_id') != lease.targetId ||
        r.read<int>('target_revision') != lease.targetRevision) {
      _fail('lease_conflict', 'Job lease is expired or superseded');
    }
  }

  Future<void> finishJob(JobLease lease) => _write(() async {
    await _checkLease(lease);
    await _sql(
      'UPDATE outbox_jobs SET status=\'succeeded\',lease_until=NULL WHERE id=?',
      [lease.id],
    );
  });

  Future<void> setPolicyVersion(int expected, int next) => _write(() async {
    if (next <= expected) {
      _fail('invalid_request', 'Policy version must increase');
    }
    if (await policyVersion != expected) {
      _fail('version_conflict', 'Policy changed');
    }
    await _sql(
      "DELETE FROM synthesis_state WHERE outcome<>'completed' AND job_id IN "
      '(SELECT job_id FROM synthesis_progress)',
    );
    await _sql('DELETE FROM synthesis_progress');
    await _sql('UPDATE store_meta SET policy_version=? WHERE id=1', [next]);
    await _advance();
    await _sql(
      'UPDATE outbox_jobs SET status=\'pending\',lease_token=lease_token+1,lease_until=NULL WHERE status=\'leased\'',
    );
  });
}

enum _DerivedIndexState { upToDate, addSpeakerNames, rebuild }

/// Opens through [ArchiveOpener] (the single-writer lock) and rethrows the
/// structured open failure it recorded, since drift's isolate channel
/// reduces errors raised while opening to their text.
final class _ArchiveOpenInterceptor extends QueryInterceptor {
  _ArchiveOpenInterceptor(this._store);
  final MemoryStore _store;

  @override
  Future<bool> ensureOpen(
    QueryExecutor executor,
    QueryExecutorUser user,
  ) async {
    try {
      return await executor.ensureOpen(
        ArchiveOpener(
          user,
          readOnly: _store._readOnly,
          onFailure: (failure) => _store._openFailure = failure,
        ),
      );
    } on Object catch (error, stack) {
      final failure =
          _store._openFailure ?? (isBusyError(error) ? archiveInUse() : null);
      if (failure == null) rethrow;
      Error.throwWithStackTrace(failure, stack);
    }
  }
}

/// Selects, for a `source_versions` row aliased `v`, whether its payload is
/// JSON whose `content` is byte for byte the canonical `content` column. The
/// comparison runs in SQLite: Dart drops a leading byte order mark when it
/// decodes a TEXT column, so the payload's copy is the faithful one.
const _contentMatches =
    "CASE WHEN json_valid(v.payload) "
    "THEN v.content IS json_extract(v.payload, '\$.content') "
    "ELSE 0 END AS content_matches";

/// The input stored in [row] (a `source_versions` row joined to its head as
/// `kind` and `meeting_id`, with [_contentMatches]), or null when this build
/// cannot read the payload or it disagrees with the row it is stored in:
/// another source, revision, kind or meeting, or text other than the
/// canonical `content`.
SourceInput? _verifiedInput(String sourceId, QueryRow row) {
  if (row.read<int>('content_matches') != 1) return null;
  final SourceInput input;
  try {
    input = SourceInput.fromJson(_decode(row.read<String>('payload')));
  } on Object {
    return null;
  }
  return input.sourceId == sourceId &&
          input.revision == row.read<int>('revision') &&
          input.kind.name == row.read<String>('kind') &&
          input.meetingId == row.readNullable<String>('meeting_id')
      ? input
      : null;
}

Map<String, dynamic> _decode(String value) =>
    jsonDecode(value) as Map<String, dynamic>;
Object? _canonical(Object? value) {
  if (value is Map<String, dynamic>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

String _encode(Object value) => jsonEncode(_canonical(value));
String _hash(Object value) =>
    sha256.convert(utf8.encode(_encode(value))).toString();

class RunObservation<T> {
  final T value;
  final int sequence;
  final int policyVersion;
  RunObservation(this.value, this.sequence, this.policyVersion);
}
