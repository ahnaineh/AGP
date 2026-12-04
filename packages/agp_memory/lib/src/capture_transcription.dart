part of 'memory_store.dart';

/// Commit boundaries for host-owned batch transcription. Checkpoints live with
/// the indexed sources so a crash cannot separate the two writes.
extension CaptureTranscription on MemoryStore {
  /// Validate the original decoding configuration before a resumed run starts.
  Future<bool> checkCaptureTranscription(
    String captureId,
    String decoder,
  ) async {
    await _requireLiveMeeting(captureId);
    return await _replay('asr-binding/$captureId', _decoderRequest(decoder)) !=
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
  }) => _write(() async {
    await _requireLiveMeeting(meeting.id);
    final bindingId = 'asr-binding/${meeting.id}';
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
}

Map<String, String> _decoderRequest(String decoder) => {
  'kind': 'capture_transcription_binding',
  'decoder': decoder,
};

Map<String, String> _windowRequest(String fingerprint) => {
  'kind': 'capture_transcription_window',
  'fingerprint': fingerprint,
};
