part of 'memory_store.dart';

/// Commit boundaries for host-owned batch transcription. Checkpoints live with
/// the indexed sources so a crash cannot separate the two writes.
extension CaptureTranscription on MemoryStore {
  /// Store one window atomically. The first writer wins, and retries preserve
  /// later user corrections and privacy actions on the published source IDs.
  Future<CommitReceipt> commitCaptureWindow({
    required Meeting meeting,
    required String decoder,
    required String windowId,
    required String fingerprint,
    required List<SourceInput> segments,
    Set<String> processedWavs = const {},
    Map<String, String> sourceWavs = const {},
  }) => _write(() async {
    await _requireLiveMeeting(meeting.id);
    final bindingId = processedWavs.isEmpty
        ? 'asr-binding/${meeting.id}'
        : 'asr-wav-binding/$windowId';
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
    if (processedWavs.isNotEmpty) {
      if (sourceWavs.length != segments.length ||
          segments.any(
            (source) => !processedWavs.contains(sourceWavs[source.sourceId]),
          )) {
        throw ArgumentError(
          'Each transcript passage must belong to a processed WAV.',
        );
      }
      await _writeCaptureWavs(
        meeting.recordingId ?? meeting.id,
        processedWavs,
        sourceWavs,
      );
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

  Future<bool> _hasCaptureWavs() async => (await _rows(
    "SELECT 1 FROM sqlite_master WHERE name='capture_wav_bindings'",
  )).isNotEmpty;

  /// Includes durable bindings for deleted and superseded passages, and
  /// completed WAVs for which the decoder detected no speech.
  Future<Set<String>> boundCaptureWavs(String recordingId) async => {
    if (await _hasCaptureWavs())
      for (final row in await _rows(
        'SELECT DISTINCT wav_id FROM capture_wav_bindings WHERE recording_id=?',
        [recordingId],
      ))
        row.read<String>('wav_id'),
  };

  Future<String?> captureWavForSource(String sourceId) async {
    if (!await _hasCaptureWavs()) return null;
    return (await _rows(
      'SELECT wav_id FROM capture_wav_bindings WHERE source_id=? LIMIT 1',
      [sourceId],
    )).firstOrNull?.read<String>('wav_id');
  }

  Future<Set<String>> legacyCaptureSources(String meetingId) async {
    final prefix = 'asr/$meetingId/';
    return {
      for (final row in await _rows(
        "SELECT id FROM source_heads WHERE meeting_id=? AND kind='transcript' "
        "AND substr(id,1,length(?))=?",
        [meetingId, prefix, prefix],
      ))
        row.read<String>('id'),
    };
  }

  Future<String?> legacyCaptureWindowHash(String meetingId) async =>
      (await _rows(
        'SELECT request_hash FROM operation_receipts WHERE operation_id=?',
        ['asr-window/$meetingId/diarized'],
      )).firstOrNull?.read<String>('request_hash');

  bool matchesLegacyCaptureWindow(String hash, String fingerprint) =>
      hash == _hash(_windowRequest(fingerprint));

  Future<void> bindLegacyCaptureWavs(
    String recordingId,
    Set<String> wavs,
    Map<String, String> sources,
  ) => _write(() => _writeCaptureWavs(recordingId, wavs, sources));

  Future<void> clearCaptureWavBindings() => _write(() async {
    if (await _hasCaptureWavs()) await _sql('DELETE FROM capture_wav_bindings');
  });

  Future<void> _writeCaptureWavs(
    String recordingId,
    Set<String> wavs,
    Map<String, String> sources,
  ) async {
    await _sql('''
      CREATE TABLE IF NOT EXISTS capture_wav_bindings (
        recording_id TEXT NOT NULL, wav_id TEXT NOT NULL, source_id TEXT NOT NULL,
        PRIMARY KEY(recording_id, wav_id, source_id)
      )
    ''');
    final spoken = sources.values.toSet();
    for (final source in sources.entries) {
      await _sql('INSERT OR IGNORE INTO capture_wav_bindings VALUES (?,?,?)', [
        recordingId,
        source.value,
        source.key,
      ]);
    }
    for (final wav in wavs.difference(spoken)) {
      await _sql("INSERT OR IGNORE INTO capture_wav_bindings VALUES (?,?,'')", [
        recordingId,
        wav,
      ]);
    }
  }
}

Map<String, String> _decoderRequest(String decoder) => {
  'kind': 'capture_transcription_binding',
  'decoder': decoder,
};

Map<String, String> _windowRequest(String fingerprint) => {
  'kind': 'capture_transcription_window',
  'fingerprint': fingerprint,
};
