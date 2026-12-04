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
    Map<String, String> wavDigests = const {},
    Set<String> partialWavs = const {},
  }) => _write(() async {
    await _requireLiveMeeting(meeting.id);
    final bindingId = processedWavs.isEmpty
        ? 'asr-binding/${meeting.id}'
        : 'asr-wav-binding/$windowId';
    final binding = _decoderRequest(decoder);
    final existingBinding = await _replay(bindingId, binding);
    final operationId = 'asr-window/$windowId';
    final request = _windowRequest(fingerprint, wavDigests: wavDigests);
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
    if (wavDigests.keys.any((wav) => !processedWavs.contains(wav))) {
      throw ArgumentError('Each digest must belong to a processed WAV.');
    }

    final recording = meeting.recordingId ?? meeting.id;
    if (!processedWavs.containsAll(partialWavs) ||
        partialWavs.any(wavDigests.containsKey)) {
      throw ArgumentError(
        'Partial WAVs must be bound without a deletion proof.',
      );
    }
    if (processedWavs.isNotEmpty) {
      await _retirePartialWavPassages(
        recording,
        processedWavs.difference(partialWavs),
      );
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
    if (partialWavs.isNotEmpty) {
      await _sql(
        'CREATE TABLE IF NOT EXISTS capture_partial_wavs ('
        'recording_id TEXT NOT NULL, wav_id TEXT NOT NULL, PRIMARY KEY(recording_id,wav_id))',
      );
      for (final wav in partialWavs) {
        await _sql('INSERT OR IGNORE INTO capture_partial_wavs VALUES (?,?)', [
          recording,
          wav,
        ]);
      }
    }
    await _writeCaptureWavDigests(recording, wavDigests);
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

  Future<bool> _hasCaptureWavDigests() async => (await _rows(
    "SELECT 1 FROM sqlite_master WHERE name='capture_wav_digests'",
  )).isNotEmpty;

  Future<void> _writeCaptureWavDigests(
    String recordingId,
    Map<String, String> digests,
  ) async {
    if (digests.isEmpty) return;
    await _sql('''
      CREATE TABLE IF NOT EXISTS capture_wav_digests (
        recording_id TEXT NOT NULL, wav_id TEXT NOT NULL, digest TEXT NOT NULL,
        PRIMARY KEY(recording_id, wav_id)
      )
    ''');
    for (final wav in digests.entries) {
      await _sql('INSERT INTO capture_wav_digests VALUES (?,?,?)', [
        recordingId,
        wav.key,
        wav.value,
      ]);
    }
  }

  /// Exact WAV bytes verified by a successful transcription commit.
  Future<Map<String, String>> boundCaptureWavDigests(
    String recordingId,
  ) async => {
    if (await _hasCaptureWavDigests())
      for (final row in await _rows(
        'SELECT wav_id,digest FROM capture_wav_digests WHERE recording_id=?',
        [recordingId],
      ))
        row.read<String>('wav_id'): row.read<String>('digest'),
  };

  Future<bool> _hasPartialWavs() async => (await _rows(
    "SELECT 1 FROM sqlite_master WHERE name='capture_partial_wavs'",
  )).isNotEmpty;

  Future<Set<String>> recordedPartialWavs(String recordingId) async => {
    if (await _hasPartialWavs())
      for (final row in await _rows(
        'SELECT wav_id FROM capture_partial_wavs WHERE recording_id=?',
        [recordingId],
      ))
        row.read<String>('wav_id'),
  };

  /// Partial WAVs stay eligible unless a passage was changed by the user.
  Future<Set<String>> boundCaptureWavs(String recordingId) async {
    if (!await _hasCaptureWavs()) return {};
    final partial = await recordedPartialWavs(recordingId);
    return {
      for (final row in await _rows(
        'SELECT DISTINCT b.wav_id,h.state,h.revision FROM capture_wav_bindings b '
        'LEFT JOIN source_heads h ON h.id=b.source_id WHERE b.recording_id=?',
        [recordingId],
      ))
        if (!partial.contains(row.read<String>('wav_id')) ||
            _withdrawnOrEdited(row))
          row.read<String>('wav_id'),
    };
  }

  bool _withdrawnOrEdited(QueryRow row) {
    final state = row.readNullable<String>('state');
    return (state != null && state != 'active') ||
        (row.readNullable<int>('revision') ?? 0) > 1;
  }

  Future<void> _retirePartialWavPassages(
    String recording,
    Set<String> wavs,
  ) async {
    final partial = await recordedPartialWavs(recording);
    for (final wav in wavs.intersection(partial)) {
      final sources = await _rows(
        'SELECT b.source_id,h.state,h.revision FROM capture_wav_bindings b '
        'JOIN source_heads h ON h.id=b.source_id WHERE b.recording_id=? AND b.wav_id=?',
        [recording, wav],
      );
      if (sources.any(_withdrawnOrEdited)) {
        _fail(
          'capture_wav_edited',
          'A passage from this WAV was changed before retry completed',
        );
      }
      for (final source in sources) {
        final id = source.read<String>('source_id');
        await _lifecycle(
          id,
          _hash(['supersede-partial-wav', recording, wav, id]),
          purge: false,
        );
      }
      await _sql(
        'DELETE FROM capture_partial_wavs WHERE recording_id=? AND wav_id=?',
        [recording, wav],
      );
    }
  }

  Future<String?> captureWavForSource(String sourceId) async {
    if (!await _hasCaptureWavs()) return null;
    return (await _rows(
      'SELECT wav_id FROM capture_wav_bindings WHERE source_id=? LIMIT 1',
      [sourceId],
    )).firstOrNull?.read<String>('wav_id');
  }

  Future<int> highestCaptureSpeaker(String recordingId) async {
    if (!await _hasCaptureWavs()) return 0;
    return (await _rows(
      "SELECT coalesce(max(CAST(substr(json_extract(v.payload,'\$.speaker_label'),9) AS INTEGER)),0) AS n "
      "FROM capture_wav_bindings b JOIN source_heads h ON h.id=b.source_id "
      "JOIN source_versions v ON v.source_id=h.id AND v.revision=h.revision "
      "WHERE b.recording_id=? AND json_extract(v.payload,'\$.speaker_label') LIKE 'Speaker %'",
      [recordingId],
    )).single.read<int>('n');
  }

  Future<Map<String, (int?, int?)>> legacyCaptureSources(
    String meetingId,
  ) async {
    final prefix = 'asr/$meetingId/';
    return {
      for (final row in await _rows(
        "SELECT h.id,json_extract(v.payload,'\$.start_ms') AS start_ms,json_extract(v.payload,'\$.end_ms') AS end_ms "
        "FROM source_heads h LEFT JOIN source_versions v ON v.source_id=h.id AND v.revision=1 "
        "WHERE h.meeting_id=? AND h.kind='transcript' AND substr(h.id,1,length(?))=?",
        [meetingId, prefix, prefix],
      ))
        row.read<String>('id'): (
          row.readNullable<int>('start_ms'),
          row.readNullable<int>('end_ms'),
        ),
    };
  }

  Future<bool> hasCapturePassage(String recordingId, String wav) async =>
      await _hasCaptureWavs() &&
      (await _rows(
        "SELECT 1 FROM capture_wav_bindings WHERE recording_id=? AND wav_id=? AND source_id<>'' LIMIT 1",
        [recordingId, wav],
      )).isNotEmpty;

  Future<String?> _captureWindowHash(String windowId) async => (await _rows(
    'SELECT request_hash FROM operation_receipts WHERE operation_id=?',
    ['asr-window/$windowId'],
  )).firstOrNull?.read<String>('request_hash');

  Future<String?> legacyCaptureWindowHash(String meetingId) =>
      _captureWindowHash('$meetingId/diarized');

  /// Replay evidence for older whole-WAV batch commits that stored only a
  /// fingerprint of the file metadata and digest.
  Future<bool> matchesCaptureWindow(
    String windowId,
    String fingerprint,
  ) async =>
      await _captureWindowHash(windowId) == _hash(_windowRequest(fingerprint));

  bool matchesLegacyCaptureWindow(String hash, String fingerprint) =>
      hash == _hash(_windowRequest(fingerprint));

  Future<void> bindLegacyCaptureWavs(
    String recordingId,
    Set<String> wavs,
    Map<String, String> sources, {
    Map<String, String> wavDigests = const {},
  }) => _write(() async {
    await _writeCaptureWavs(recordingId, wavs, sources);
    await _writeCaptureWavDigests(recordingId, wavDigests);
  });

  Future<void> clearCaptureWavBindings({
    Set<String> resetRecordings = const {},
  }) => _write(() async {
    if (resetRecordings.isNotEmpty) {
      await _sql(
        'CREATE TABLE IF NOT EXISTS capture_transcription_resets (recording_id TEXT PRIMARY KEY)',
      );
      for (final recording in resetRecordings) {
        await _sql(
          'INSERT OR IGNORE INTO capture_transcription_resets VALUES (?)',
          [recording],
        );
      }
    }
    if (await _hasCaptureWavs()) await _sql('DELETE FROM capture_wav_bindings');
    if (await _hasPartialWavs()) await _sql('DELETE FROM capture_partial_wavs');
    if (await _hasCaptureWavDigests()) {
      await _sql('DELETE FROM capture_wav_digests');
    }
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

Map<String, Object> _windowRequest(
  String fingerprint, {
  Map<String, String> wavDigests = const {},
}) => {
  'kind': 'capture_transcription_window',
  'fingerprint': fingerprint,
  if (wavDigests.isNotEmpty) 'wav_digests': wavDigests,
};
