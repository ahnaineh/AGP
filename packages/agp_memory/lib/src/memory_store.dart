import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'database.dart';
import 'chunk_search_models.dart';
import 'chunking.dart';
import 'models.dart';
import 'synthesis_windows.dart';

part 'capture_transcription.dart';
part 'embedding_index.dart';
part 'embedding_chunks.dart';
part 'cited_passage.dart';
part 'notebook_search.dart';
part 'chunk_search.dart';
part 'synthesis_storage.dart';

/// Transactional application service shared by desktop hosts and replay tools.
/// Own one instance per database in a host; never expose it as a model SQL tool.
class MemoryStore {
  MemoryStore._(
    QueryExecutor executor,
    DateTime Function()? clock, [
    this._rebuildBatchSize = 64,
    this._beforeRebuildPublish,
  ]) : _db = MemoryDatabase(executor),
       _clock = clock ?? DateTime.now {
    if (_rebuildBatchSize < 1) {
      throw ArgumentError.value(_rebuildBatchSize, 'rebuildBatchSize');
    }
    _db.maintainDerivedIndexes = _maintainDerivedIndexes;
  }

  factory MemoryStore.inMemory({DateTime Function()? clock}) =>
      MemoryStore._(NativeDatabase.memory(), clock);

  factory MemoryStore.open(File file, {DateTime Function()? clock}) =>
      MemoryStore._(NativeDatabase.createInBackground(file), clock);

  /// Host-supplied executor, also usable for SQL operation tracing in tests.
  factory MemoryStore.withExecutor(
    QueryExecutor executor, {
    int rebuildBatchSize = 64,
    Future<void> Function()? beforeRebuildPublish,
  }) => MemoryStore._(executor, null, rebuildBatchSize, beforeRebuildPublish);

  final Expando<String> _verifiedEmbeddingInputs = Expando<String>();
  final MemoryDatabase _db;
  final DateTime Function() _clock;
  final int _rebuildBatchSize;
  final Future<void> Function()? _beforeRebuildPublish;

  /// Atomically observe content and its fences. This host API deliberately uses
  /// a store-wide fence: any semantic mutation invalidates an active run.
  Future<RunObservation<T>> observeRun<T>(
    Future<T> Function() read, {
    int? expectedSequence,
    int? expectedPolicy,
    JobLease? lease,
  }) => _db.transaction(() async {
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

  Future<void> close() => _db.close();
  Future<int> get sequence async => (await _meta()).read<int>('sequence');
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

  // Acquire the SQLite write lock before reading optimistic versions. This also
  // serializes independent connections without a read-to-write snapshot race.
  Future<T> _write<T>(Future<T> Function() body) => _db.transaction(() async {
    await _sql('UPDATE store_meta SET sequence = sequence WHERE id = 1');
    return body();
  });

  Future<int> _advance() async {
    await _sql('UPDATE store_meta SET sequence = sequence + 1 WHERE id = 1');
    return sequence;
  }

  /// Revisions skipped during the most recent derived-index rebuild because
  /// their chunking metadata could not be decoded. Empty when every active
  /// revision rebuilt cleanly.
  Future<List<Map<String, Object?>>> skippedDerivedIndexRevisions() async {
    final rows = await _rows(
      "SELECT version FROM derived_indexes WHERE name='retrieval_skipped'",
    );
    if (rows.isEmpty) return const [];
    final decoded = jsonDecode(rows.single.read<String>('version'));
    if (decoded is! List) return const [];
    return List.unmodifiable([
      for (final item in decoded)
        if (item is Map) Map<String, Object?>.unmodifiable(item),
    ]);
  }

  /// Inspects derived-index markers using reads only. Fails closed if the
  /// archive records a format newer than [archiveFormatVersion] or an unknown
  /// retrieval marker so older binaries never overwrite or erase newer data.
  Future<_DerivedIndexState> _inspectDerivedIndexState() async {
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
    if (formatRaw != null) {
      final format = int.tryParse(formatRaw);
      if (format == null || format < 1) {
        _fail(
          'unsupported_archive_format',
          'Unrecognized archive format marker: $formatRaw',
        );
      }
      if (format > archiveFormatVersion) {
        _fail(
          'unsupported_archive_format',
          'Archive format $format is newer than this build supports '
              '($archiveFormatVersion)',
        );
      }
      if (format < archiveFormatVersion) {
        return _DerivedIndexState.rebuild;
      }
      if (retrieval == derivedIndexVersion) {
        return _DerivedIndexState.upToDate;
      }
      if (retrieval == null) {
        return _DerivedIndexState.rebuild;
      }
      _fail(
        'unsupported_archive_format',
        'Unrecognized retrieval index version "$retrieval" for archive format '
            '$format',
      );
    }
    if (retrieval == null || retrieval == derivedIndexVersion) {
      return _DerivedIndexState.rebuild;
    }
    _fail(
      'unsupported_archive_format',
      'Unrecognized derived index version: $retrieval',
    );
  }

  Future<bool> _hasUnreadableActiveOrStagingProfiles() async {
    for (final row in await _rows(
      "SELECT p.payload FROM embedding_generations g "
      "JOIN embedding_profiles p ON p.id=g.profile_id "
      "WHERE g.state IN ('staging','active')",
    )) {
      if (_readProfile(row.read<String>('payload')) == null) return true;
    }
    return false;
  }

  Future<String?> _activeGenerationId() async => (await _rows(
    'SELECT generation_id FROM embedding_active WHERE id=1',
  )).singleOrNull?.read<String>('generation_id');

  Future<bool> _cancelUnreadableGenerations(String? activeId) async {
    var activeRemoved = false;
    for (final row in await _rows(
      "SELECT g.id,p.payload FROM embedding_generations g "
      "JOIN embedding_profiles p ON p.id=g.profile_id "
      "WHERE g.state IN ('staging','active')",
    )) {
      if (_readProfile(row.read<String>('payload')) != null) continue;
      final id = row.read<String>('id');
      if (id == activeId) activeRemoved = true;
      await _sql('DELETE FROM embedding_active WHERE generation_id=?', [id]);
      await _sql(
        "UPDATE embedding_generations SET state='cancelled' WHERE id=?",
        [id],
      );
      await _sql('DELETE FROM embedding_vectors WHERE generation_id=?', [id]);
      await _sql('DELETE FROM embedding_manifests WHERE generation_id=?', [id]);
    }
    return activeRemoved;
  }

  Future<void> _stageRebuiltRevision({
    required String sourceId,
    required int revision,
    required String content,
    required String payload,
    required List<Map<String, Object?>> skipped,
  }) async {
    await _sql('INSERT OR IGNORE INTO temp._rebuild_processed VALUES (?,?)', [
      sourceId,
      revision,
    ]);
    try {
      final meta = _chunkMetadataFromPayload(payload);
      final chunks = chunkSource(
        content,
        speakerLabel: meta.speakerLabel,
        baseOffsetMs: meta.startMs,
        baseEndMs: meta.endMs,
      );
      for (final c in chunks) {
        await _sql(
          'INSERT OR REPLACE INTO temp._rebuild_source_chunks '
          'VALUES (?,?,?,?,?,?,?,?,?,?)',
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
      }
    } on Object catch (error) {
      skipped.add({
        'source_id': sourceId,
        'revision': revision,
        'error': '$error',
      });
    }
  }

  /// Runs once when the database opens. Inspects markers with reads only so
  /// up-to-date archives take no write lock and work on read-only connections.
  /// When a recognized older format requires a rebuild, revisions are paged by
  /// primary key in bounded batches outside the write lock, isolated per
  /// revision, and published atomically after re-validating current heads.
  Future<void> _maintainDerivedIndexes(OpeningDetails details) async {
    final state = await _inspectDerivedIndexState();
    final hasStaleProfiles = await _hasUnreadableActiveOrStagingProfiles();
    if (state == _DerivedIndexState.upToDate && !hasStaleProfiles) {
      return;
    }

    if (state == _DerivedIndexState.upToDate) {
      await _write(() async {
        final activeId = await _activeGenerationId();
        final activeRemoved = await _cancelUnreadableGenerations(activeId);
        if (activeRemoved) await _advance();
      });
      return;
    }

    final skipped = <Map<String, Object?>>[];
    await _sql('DROP TABLE IF EXISTS temp._rebuild_source_chunks');
    await _sql('DROP TABLE IF EXISTS temp._rebuild_processed');
    await _sql('''
      CREATE TEMP TABLE _rebuild_source_chunks (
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
        PRIMARY KEY (source_id, revision, chunk_index)
      )
    ''');
    await _sql('''
      CREATE TEMP TABLE _rebuild_processed (
        source_id TEXT NOT NULL,
        revision INTEGER NOT NULL,
        PRIMARY KEY (source_id, revision)
      )
    ''');
    try {
      String? lastSourceId;
      var lastRevision = 0;
      while (true) {
        final batch = lastSourceId == null
            ? await _rows(
                "SELECT v.source_id, v.revision, v.content, v.payload "
                "FROM source_versions v "
                "JOIN source_heads h ON h.id = v.source_id "
                "WHERE h.state = 'active' "
                "ORDER BY v.source_id, v.revision LIMIT ?",
                [_rebuildBatchSize],
              )
            : await _rows(
                "SELECT v.source_id, v.revision, v.content, v.payload "
                "FROM source_versions v "
                "JOIN source_heads h ON h.id = v.source_id "
                "WHERE h.state = 'active' "
                "AND (v.source_id > ? OR (v.source_id = ? AND v.revision > ?)) "
                "ORDER BY v.source_id, v.revision LIMIT ?",
                [lastSourceId, lastSourceId, lastRevision, _rebuildBatchSize],
              );
        if (batch.isEmpty) break;
        for (final row in batch) {
          final sourceId = row.read<String>('source_id');
          final revision = row.read<int>('revision');
          lastSourceId = sourceId;
          lastRevision = revision;
          await _stageRebuiltRevision(
            sourceId: sourceId,
            revision: revision,
            content: row.read<String>('content'),
            payload: row.read<String>('payload'),
            skipped: skipped,
          );
        }
        if (batch.length < _rebuildBatchSize) break;
      }

      await _beforeRebuildPublish?.call();

      await _write(() async {
        final rechecked = await _inspectDerivedIndexState();
        final activeId = await _activeGenerationId();
        var servingChanged = false;
        if (rechecked == _DerivedIndexState.rebuild) {
          // Catch up any active revisions committed while read batches ran.
          final delta = await _rows(
            "SELECT v.source_id, v.revision, v.content, v.payload "
            "FROM source_versions v "
            "JOIN source_heads h ON h.id = v.source_id "
            "WHERE h.state = 'active' "
            "AND NOT EXISTS ("
            "  SELECT 1 FROM temp._rebuild_processed p "
            "  WHERE p.source_id = v.source_id AND p.revision = v.revision"
            ") "
            "ORDER BY v.source_id, v.revision",
          );
          for (final row in delta) {
            await _stageRebuiltRevision(
              sourceId: row.read<String>('source_id'),
              revision: row.read<int>('revision'),
              content: row.read<String>('content'),
              payload: row.read<String>('payload'),
              skipped: skipped,
            );
          }

          if (activeId != null) {
            final hadManifests = (await _rows(
              'SELECT 1 FROM embedding_manifests WHERE generation_id=? LIMIT 1',
              [activeId],
            )).isNotEmpty;
            if (hadManifests) servingChanged = true;
          }

          await _sql('DELETE FROM chunk_fts');
          await _sql('DELETE FROM source_chunks');
          await _sql('''
            INSERT INTO source_chunks (
              source_id, revision, chunk_index, start_char, end_char,
              offset_start_ms, offset_end_ms, open_end, speakers, body
            )
            SELECT t.source_id, t.revision, t.chunk_index, t.start_char,
                   t.end_char, t.offset_start_ms, t.offset_end_ms, t.open_end,
                   t.speakers, t.body
            FROM temp._rebuild_source_chunks t
            JOIN source_heads h ON h.id = t.source_id
            JOIN source_versions v
              ON v.source_id = t.source_id AND v.revision = t.revision
            WHERE h.state = 'active'
          ''');
          await _sql('''
            INSERT INTO chunk_fts(body, speakers, source_id, revision, chunk_index)
            SELECT c.body, replace(trim(c.speakers, '|'), '|', ' '),
                   c.source_id, c.revision, c.chunk_index
            FROM source_chunks c
            JOIN source_heads h ON h.id = c.source_id AND h.revision = c.revision
            WHERE h.state = 'active'
          ''');

          // Plans and vectors over the old chunks are invalid. Generations stay;
          // a current-profile generation catches up against the new chunks.
          await _sql('DELETE FROM embedding_manifests');
          await _db.recreateEmbeddingChunks();
          await _sql(
            'CREATE TABLE IF NOT EXISTS derived_indexes ('
            'name TEXT NOT NULL PRIMARY KEY, version TEXT NOT NULL)',
          );
          await _sql('INSERT OR REPLACE INTO derived_indexes VALUES (?,?)', [
            'format',
            '$archiveFormatVersion',
          ]);
          await _sql('INSERT OR REPLACE INTO derived_indexes VALUES (?,?)', [
            'retrieval',
            derivedIndexVersion,
          ]);
          final activeSkipped = <Map<String, Object?>>[];
          for (final entry in skipped) {
            final stillActive = (await _rows(
              "SELECT 1 FROM source_versions v "
              "JOIN source_heads h ON h.id = v.source_id "
              "WHERE h.state = 'active' AND v.source_id = ? AND v.revision = ?",
              [entry['source_id'] as String, entry['revision'] as int],
            )).isNotEmpty;
            if (stillActive) activeSkipped.add(entry);
          }
          if (activeSkipped.isEmpty) {
            await _sql(
              "DELETE FROM derived_indexes WHERE name='retrieval_skipped'",
            );
          } else {
            await _sql('INSERT OR REPLACE INTO derived_indexes VALUES (?,?)', [
              'retrieval_skipped',
              jsonEncode(activeSkipped),
            ]);
          }
        }
        if (await _cancelUnreadableGenerations(activeId)) {
          servingChanged = true;
        }
        if (servingChanged) await _advance();
      });
    } finally {
      try {
        await _sql('DROP TABLE IF EXISTS temp._rebuild_source_chunks');
        await _sql('DROP TABLE IF EXISTS temp._rebuild_processed');
      } on Object {
        // Ignore cleanup failure so the original error propagates.
      }
    }
  }

  Never _fail(String code, String message) =>
      throw MemoryException(code: code, message: message);

  // A null payload permanently reserves the ID without retaining the title,
  // date or timezone. Source-head foreign keys continue to point to it.
  Future<bool> isMeetingDeleted(String id) async => (await _rows(
    "SELECT 1 FROM meeting_records WHERE id=? AND payload='null'",
    [id],
  )).isNotEmpty;

  Future<Set<String>> deletedMeetingIds() async => {
    for (final row in await _rows(
      "SELECT id FROM meeting_records WHERE payload='null'",
    ))
      row.read<String>('id'),
  };

  Future<void> _requireLiveMeeting(String id) async {
    if (await isMeetingDeleted(id)) {
      _fail('meeting_deleted', 'This meeting was permanently deleted');
    }
  }

  Future<void> deleteMeeting(String id) => _write(() async {
    if (id.trim().isEmpty) throw ArgumentError('Meeting ID is empty');
    if (await isMeetingDeleted(id)) return;
    await _sql(
      "INSERT INTO meeting_records (id,payload) VALUES (?,'null') "
      "ON CONFLICT(id) DO UPDATE SET payload='null'",
      [id],
    );
    final sequence = await _advance();
    final sources = await _rows(
      "SELECT id FROM source_heads WHERE meeting_id=? AND state<>'deleted'",
      [id],
    );
    for (final source in sources) {
      final sourceId = source.read<String>('id');
      await deleteSource(
        sourceId,
        operationId: _hash(['meeting-delete', id, sequence, sourceId]),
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
  ) {
    if (input.meetingId != meeting.id) {
      throw ArgumentError('Source must belong to the supplied meeting');
    }
    return _db.transaction(() async {
      await putMeeting(meeting);
      return ingest(input);
    });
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
  }) => _db.transaction(() async {
    if (offset < 0 || limit < 1 || limit > 100) throw ArgumentError('bounds');
    final rows = await _rows(
      "SELECT id FROM source_heads WHERE meeting_id=? AND state='active' ORDER BY id LIMIT ? OFFSET ?",
      [meetingId, limit, offset],
    );
    return [
      for (final row in rows) (await readSource(row.read<String>('id')))!,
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
    await _sql('DELETE FROM embedding_manifests WHERE source_id=?', [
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
    await _sql('DELETE FROM chunk_fts WHERE source_id=?', [input.sourceId]);
    await _db.writeChunks(
      input.sourceId,
      input.revision,
      ChunkSearch.chunksFor(input),
      indexed: true,
    );
    final jobs = <String>[];
    if (previous > 0) {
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

  Future<SourceSnapshot?> readSource(
    String id, {
    int? revision,
  }) => _db.transaction(() async {
    final heads = await _rows('SELECT * FROM source_heads WHERE id = ?', [id]);
    if (heads.isEmpty || heads.single.read<String>('state') != 'active') {
      return null;
    }
    final head = heads.single;
    final rows = await _rows(
      'SELECT * FROM source_versions WHERE source_id = ? AND revision = ?',
      [id, revision ?? head.read<int>('revision')],
    );
    if (rows.isEmpty) return null;
    return SourceSnapshot(
      input: SourceInput.fromJson(_decode(rows.single.read<String>('payload'))),
      generation: head.read<int>('generation'),
      state: SourceState.active,
      commitSequence: rows.single.read<int>('commit_sequence'),
    );
  });

  /// Exact substring lookup over eligible current originals; this is not RAG.
  Future<List<SourceSnapshot>> findSources(
    String text, {
    int limit = 20,
  }) => _db.transaction(() async {
    if (text.trim().isEmpty || limit < 1 || limit > 100) {
      _fail(
        'invalid_request',
        'Nonempty text and a limit from 1 to 100 required',
      );
    }
    final rows = await _rows(
      'SELECT v.source_id FROM source_versions v JOIN source_heads s ON s.id=v.source_id AND s.revision=v.revision WHERE s.state=\'active\' AND instr(lower(v.content),lower(?)) > 0 ORDER BY v.recorded_at,v.source_id LIMIT ?',
      [text, limit],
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
      _db.transaction(() async {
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

  Future<PageSnapshot?> readPage(
    String id, {
    int? revision,
  }) => _db.transaction(() async {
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
  }) => _db.transaction(() async {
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
  }) => _db.transaction(() async {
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
      _db.transaction(() => _validateSources(reads));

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
    final seq = await _advance();
    final generation = head.read<int>('generation') + 1;
    await _sql('UPDATE source_heads SET state=?,generation=? WHERE id=?', [
      state,
      generation,
      id,
    ]);
    await _sql('DELETE FROM embedding_vectors WHERE source_id=?', [id]);
    await _sql('DELETE FROM embedding_manifests WHERE source_id=?', [id]);
    await _sql('DELETE FROM chunk_fts WHERE source_id=?', [id]);
    await _sql('DELETE FROM source_chunks WHERE source_id=?', [id]);
    final jobs = await _invalidate(id, seq, purge: purge);
    await _clearSynthesisProgress(head.readNullable<String>('meeting_id'));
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
      jobs.add(await _enqueue('repair_page', id, revision, seq));
    }
    return jobs;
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

enum _DerivedIndexState { upToDate, rebuild }

/// Extracts only the metadata chunking needs from a stored `source_versions`
/// payload, without strict full-contract validation (so extra fields or legacy
/// timestamps on historical revisions never block rebuilding derived indexes).
({String? speakerLabel, int? startMs, int? endMs}) _chunkMetadataFromPayload(
  String payload,
) {
  final decoded = jsonDecode(payload);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Source payload must be a JSON object');
  }
  final speaker = decoded['speaker_label'];
  if (speaker is! String?) {
    throw const FormatException('Invalid speaker_label');
  }
  final startMs = decoded['start_ms'];
  if (startMs is! int? || (startMs != null && startMs < 0)) {
    throw const FormatException('Invalid start_ms');
  }
  final endMs = decoded['end_ms'];
  if (endMs is! int? || (endMs != null && endMs < 0)) {
    throw const FormatException('Invalid end_ms');
  }
  if ((startMs == null) != (endMs == null) ||
      (startMs != null && endMs != null && endMs < startMs)) {
    throw const FormatException('Invalid transcript offset range');
  }
  return (speakerLabel: speaker, startMs: startMs, endMs: endMs);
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
