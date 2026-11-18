import 'dart:io';

enum TranscriptionLocality { sameMachine, remote }

typedef TranscriptionModel = ({
  String provider,
  String model,
  String revision,
  TranscriptionLocality locality,
});

enum SpeechLanguage {
  english('en'),
  arabic('ar'),
  autoDetect('auto');

  const SpeechLanguage(this.code);

  final String code;
}

enum SegmentFinality { provisional, finalized }

enum TranscriptionFailure {
  configuration,
  policyDenied,
  invalidAudio,
  inputLimit,
  unavailable,
  timeout,
  inferenceFailed,
  invalidResult,
}

final class TranscriptionException implements Exception {
  const TranscriptionException(this.failure, this.message);

  final TranscriptionFailure failure;
  final String message;

  @override
  String toString() => 'TranscriptionException(${failure.name}): $message';
}

/// A uniquely identified finite window from one audio asset.
///
/// Offsets are relative to the bytes supplied by [openWav]. The caller owns the
/// mapping to original frames and meeting time, including gaps and resampling.
final class TranscriptionRequest {
  TranscriptionRequest({
    required this.model,
    required this.audioId,
    required this.windowId,
    required this.language,
    required this.openWav,
  }) {
    if ([
      audioId,
      windowId,
      model.provider,
      model.model,
      model.revision,
    ].any((value) => value.trim().isEmpty)) {
      throw ArgumentError(
        'Audio, window, provider, model and revision IDs are required.',
      );
    }
  }

  factory TranscriptionRequest.file({
    required TranscriptionModel model,
    required String audioId,
    required String windowId,
    required SpeechLanguage language,
    required File wav,
  }) => TranscriptionRequest(
    model: model,
    audioId: audioId,
    windowId: windowId,
    language: language,
    openWav: () => wav.openRead(),
  );

  final TranscriptionModel model;
  final String audioId;
  final String windowId;
  final SpeechLanguage language;

  /// Opens a new stream of WAV bytes when the selected adapter needs input.
  final Stream<List<int>> Function() openWav;
}

/// Anonymous, scoped speaker evidence. Null on a segment means unknown.
typedef DiarizationLabel = ({
  String scopeId,
  String label,
  TranscriptionModel model,
});

final class TranscriptSegment {
  TranscriptSegment({
    required this.ordinal,
    required this.text,
    required this.startMs,
    required this.endMs,
    required this.finality,
    this.reportedLanguage,
    this.diarization,
  }) {
    if (ordinal < 0 || startMs < 0 || endMs <= startMs || text.trim().isEmpty) {
      throw ArgumentError(
        'A segment needs text, an ordinal and a positive time span.',
      );
    }
  }

  /// Window-scoped segment identity. Provisional updates can reuse an ordinal.
  final int ordinal;
  final String text;
  final int startMs;
  final int endMs;
  final SegmentFinality finality;
  final String? reportedLanguage;
  final DiarizationLabel? diarization;
}

abstract interface class TranscriptionAdapter {
  TranscriptionModel get model;

  /// Emits updates for one window. A clean close marks window completion.
  /// The host can stage finalized updates until that successful completion.
  Stream<TranscriptSegment> transcribe(TranscriptionRequest request);
}

/// A complete window that the host can stage before publishing to its source store.
final class FinalizedTranscriptionWindow {
  FinalizedTranscriptionWindow._(
    TranscriptionRequest request,
    Iterable<TranscriptSegment> segments,
  ) : model = request.model,
      audioId = request.audioId,
      windowId = request.windowId,
      language = request.language,
      segments = List.unmodifiable(segments);

  final TranscriptionModel model;
  final String audioId;
  final String windowId;
  final SpeechLanguage language;
  final List<TranscriptSegment> segments;
}

/// Routes one attempt to one exact binding. Remote dispatch is opt-in for each
/// request via a host policy callback, evaluated before handing audio to it.
final class TranscriptionService {
  TranscriptionService(
    Iterable<TranscriptionAdapter> adapters, {
    this.allowRemoteAudio,
  }) {
    for (final adapter in adapters) {
      if (_adapters.containsKey(adapter.model)) {
        throw ArgumentError('Duplicate transcription model binding.');
      }
      _adapters[adapter.model] = adapter;
    }
  }

  final Future<bool> Function(TranscriptionRequest request)? allowRemoteAudio;
  final _adapters = <TranscriptionModel, TranscriptionAdapter>{};

  /// Collects finals after a successful close. On a failed attempt no window
  /// is returned, so the host can retry the same window without partial ingest.
  Future<FinalizedTranscriptionWindow> finalizeWindow(
    TranscriptionRequest request,
  ) async {
    final finals = <int, TranscriptSegment>{};
    await for (final segment in transcribe(request)) {
      if (finals.containsKey(segment.ordinal)) {
        throw const TranscriptionException(
          TranscriptionFailure.invalidResult,
          'An adapter changed an already finalized segment.',
        );
      }
      if (segment.finality == SegmentFinality.finalized) {
        finals[segment.ordinal] = segment;
      }
    }
    final ordered = finals.values.toList()
      ..sort((a, b) => a.ordinal.compareTo(b.ordinal));
    return FinalizedTranscriptionWindow._(request, ordered);
  }

  Stream<TranscriptSegment> transcribe(TranscriptionRequest request) async* {
    final adapter = _adapters[request.model];
    if (adapter == null || adapter.model != request.model) {
      throw const TranscriptionException(
        TranscriptionFailure.unavailable,
        'The selected transcription model has no matching binding.',
      );
    }
    if (request.model.locality == TranscriptionLocality.remote &&
        await allowRemoteAudio?.call(request) != true) {
      throw const TranscriptionException(
        TranscriptionFailure.policyDenied,
        'Policy did not authorize remote audio processing for this request.',
      );
    }
    yield* adapter.transcribe(request);
  }
}
