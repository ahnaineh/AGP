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
      for (final segment in segments) {
        final receipt = await ingest(segment);
        revisions.addAll(receipt.changedRevisions);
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

  /// Capture coverage includes every stored revision. Purged passages leave
  /// only their route and bounds so batch repair can leave that audio alone.
  Future<Set<({String track, int startMs, int endMs})>> captureCoverage(
    String meetingId,
    String recordingId,
  ) async => {
    ...await _capturePassages(meetingId),
    if ((await _rows(
      "SELECT 1 FROM sqlite_master WHERE name='capture_passage_tombstones'",
    )).isNotEmpty)
      for (final row in await _rows(
        'SELECT track,start_ms,end_ms FROM capture_passage_tombstones WHERE recording_id=?',
        [recordingId],
      ))
        (
          track: row.read<String>('track'),
          startMs: row.read<int>('start_ms'),
          endMs: row.read<int>('end_ms'),
        ),
  };

  Future<Set<({String track, int startMs, int endMs})>> _capturePassages(
    String meetingId, {
    String? sourceId,
  }) async {
    final passages = <({String track, int startMs, int endMs})>{};
    for (final row in await _rows(
      "SELECT h.id, json_extract(v.payload,'\$.start_ms') AS start_ms, "
      "json_extract(v.payload,'\$.end_ms') AS end_ms "
      "FROM source_versions v JOIN source_heads h ON h.id=v.source_id "
      "WHERE h.meeting_id=? AND h.kind='transcript' "
      "${sourceId == null ? '' : 'AND h.id=?'}",
      [meetingId, ?sourceId],
    )) {
      final track = _captureTrack(meetingId, row.read<String>('id'));
      final start = row.readNullable<int>('start_ms');
      final end = row.readNullable<int>('end_ms');
      if (track != null && start != null && end != null && end > start) {
        passages.add((track: track, startMs: start, endMs: end));
      }
    }
    return passages;
  }

  Future<void> _tombstoneCapturePassage(
    String sourceId,
    String meetingId,
  ) async {
    final ranges = await _capturePassages(meetingId, sourceId: sourceId);
    if (ranges.isEmpty) return;
    final meeting = (await _rows(
      "SELECT json_extract(payload,'\$.recording_id') AS recording_id FROM meeting_records WHERE id=?",
      [meetingId],
    )).firstOrNull;
    final recordingId =
        meeting?.readNullable<String>('recording_id') ?? meetingId;
    await _sql('''
      CREATE TABLE IF NOT EXISTS capture_passage_tombstones (
        recording_id TEXT NOT NULL, track TEXT NOT NULL,
        start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL,
        PRIMARY KEY(recording_id, track, start_ms, end_ms)
      )
    ''');
    for (final range in ranges) {
      await _sql(
        'INSERT OR IGNORE INTO capture_passage_tombstones VALUES (?,?,?,?)',
        [recordingId, range.track, range.startMs, range.endMs],
      );
    }
  }
}

// Recorded ASR IDs include track and epoch before the decoding mode. Imported
// transcript IDs have no capture route and do not cover any recording audio.
String? _captureTrack(String meeting, String sourceId) {
  final prefix = 'asr/$meeting/';
  if (!sourceId.startsWith(prefix)) return null;
  final parts = sourceId.substring(prefix.length).split('/');
  return parts.length == 5 ? parts.first : null;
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
