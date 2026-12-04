part of 'memory_store.dart';

/// Commit boundaries for host-owned batch transcription. Checkpoints live with
/// the indexed sources so a crash cannot separate the two writes.
extension CaptureTranscription on MemoryStore {
  /// Validate the original decoding configuration before a resumed run starts.
  Future<bool> checkCaptureTranscription(
    String captureId,
    String decoder, {
    bool repairLive = false,
  }) async {
    await _requireLiveMeeting(captureId);
    return await _replay(
          _captureBinding(captureId, repairLive),
          _decoderRequest(decoder),
        ) !=
        null;
  }

  /// Return a completed window (including an empty result), or null if pending.
  /// The fingerprint covers immutable audio and the exact window bounds.
  Future<CommitReceipt?> readCaptureWindow(
    String windowId,
    String fingerprint,
  ) => _replay('asr-window/$windowId', _windowRequest(fingerprint));

  /// Store one window atomically. The first writer wins, and retries preserve
  /// later user corrections and privacy actions on the published source IDs.
  Future<CommitReceipt> commitCaptureWindow({
    required Meeting meeting,
    required String decoder,
    required String windowId,
    required String fingerprint,
    required List<SourceInput> segments,
    bool repairLive = false,
  }) => _write(() async {
    await _requireLiveMeeting(meeting.id);
    final bindingId = _captureBinding(meeting.id, repairLive);
    final binding = _decoderRequest(decoder);
    final existingBinding = await _replay(bindingId, binding);
    final operationId = 'asr-window/$windowId';
    final request = _windowRequest(fingerprint);
    final replay = await _replay(operationId, request);
    if (replay != null) return replay;

    if (segments.any(
      (s) =>
          s.meetingId != meeting.id ||
          s.kind != SourceKind.transcript ||
          s.revision != 1 ||
          !s.finalized ||
          s.startMs == null,
    )) {
      throw ArgumentError('Expected initial finalized transcript segments.');
    }

    final revisions = <String, int>{};
    if (segments.isNotEmpty || meeting.recordingId != null) {
      await putMeeting(meeting);
      final excludedRanges = await _captureExcludedRanges(
        meeting.id,
        meeting.recordingId ?? meeting.id,
      );
      for (final segment in segments) {
        final receipt = await ingest(segment);
        if (excludedRanges.any(
          (range) => segment.startMs! < range.$2 && segment.endMs! > range.$1,
        )) {
          await excludeSource(
            segment.sourceId,
            operationId: _hash(['capture-exclusion', segment.sourceId]),
          );
        } else {
          revisions.addAll(receipt.changedRevisions);
        }
      }
    }
    final sequence = segments.isEmpty ? await _advance() : await this.sequence;
    if (existingBinding == null) {
      await _receipt(
        CommitReceipt(
          operationId: bindingId,
          sequence: sequence,
          kind: 'capture_transcription_binding',
        ),
        binding,
      );
    }
    return _receipt(
      CommitReceipt(
        operationId: operationId,
        sequence: sequence,
        kind: 'capture_transcription_window',
        changedRevisions: revisions,
      ),
      request,
    );
  });

  Future<Set<(int, int)>> _captureExcludedRanges(
    String meetingId,
    String recordingId,
  ) async => {
    for (final row in await _rows(
      "SELECT DISTINCT json_extract(v.payload,'\$.start_ms') AS first_ms, "
      "json_extract(v.payload,'\$.end_ms') AS last_ms, h.id AS source_id, "
      "e.operation_id AS exclusion "
      "FROM source_versions v JOIN source_heads h ON h.id=v.source_id "
      "LEFT JOIN lifecycle_events e ON e.source_id=h.id AND e.generation=h.generation "
      "WHERE h.meeting_id=? AND h.kind='transcript' AND h.state='excluded' "
      "AND json_extract(v.payload,'\$.start_ms') IS NOT NULL",
      [meetingId],
    ))
      if (row.readNullable<String>('exclusion') !=
          _hash(['capture-exclusion', row.read<String>('source_id')]))
        (row.read<int>('first_ms'), row.read<int>('last_ms')),
    if ((await _rows(
      "SELECT 1 FROM sqlite_master WHERE name='retired_capture_exclusions'",
    )).isNotEmpty)
      for (final row in await _rows(
        'SELECT first_ms,last_ms FROM retired_capture_exclusions WHERE recording_id=?',
        [recordingId],
      ))
        (row.read<int>('first_ms'), row.read<int>('last_ms')),
  };

  Future<void> _preserveCaptureExclusions(
    String meetingId,
    String recordingId,
  ) async => _storeCaptureExclusions(
    recordingId,
    await _captureExcludedRanges(meetingId, recordingId),
  );

  Future<void> _preserveDeletedCaptureRanges(
    String sourceId,
    String meetingId,
  ) async {
    final rows = await _rows(
      "SELECT COALESCE(json_extract(m.payload,'\$.recording_id'),m.id) AS recording_id, "
      "json_extract(v.payload,'\$.start_ms') AS first_ms, "
      "json_extract(v.payload,'\$.end_ms') AS last_ms "
      "FROM source_versions v JOIN meeting_records m ON m.id=? "
      "WHERE v.source_id=? AND json_extract(v.payload,'\$.start_ms') IS NOT NULL "
      "AND json_extract(v.payload,'\$.end_ms') IS NOT NULL",
      [meetingId, sourceId],
    );
    if (rows.isEmpty) return;
    await _storeCaptureExclusions(rows.first.read<String>('recording_id'), {
      for (final row in rows)
        (row.read<int>('first_ms'), row.read<int>('last_ms')),
    });
  }

  Future<void> _storeCaptureExclusions(
    String recordingId,
    Set<(int, int)> ranges,
  ) async {
    if (ranges.isEmpty) return;
    await _sql('''
      CREATE TABLE IF NOT EXISTS retired_capture_exclusions (
        recording_id TEXT NOT NULL, first_ms INTEGER NOT NULL, last_ms INTEGER NOT NULL,
        PRIMARY KEY(recording_id, first_ms, last_ms)
      )
    ''');
    for (final (first, last) in ranges) {
      await _sql(
        'INSERT OR IGNORE INTO retired_capture_exclusions VALUES (?,?,?)',
        [recordingId, first, last],
      );
    }
  }
}

String _captureBinding(String id, bool repairLive) =>
    repairLive ? 'asr-live-repair-binding/$id' : 'asr-binding/$id';

Map<String, String> _decoderRequest(String decoder) => {
  'kind': 'capture_transcription_binding',
  'decoder': decoder,
};

Map<String, String> _windowRequest(String fingerprint) => {
  'kind': 'capture_transcription_window',
  'fingerprint': fingerprint,
};
