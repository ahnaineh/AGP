import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';

import 'meeting_evidence.dart';

enum CaptureTargetKind { microphone, playbackStream }

/// One selectable audio route. A selection is valid only while the backend
/// reports the same [serverCookie] and [nodeSerial]: a PipeWire server and node
/// lifetime on Linux, or a fixed default-endpoint role on Windows.
final class CaptureTarget {
  const CaptureTarget({
    required this.serverCookie,
    required this.nodeSerial,
    required this.kind,
    required this.label,
    required this.channels,
    this.application,
  });

  final int serverCookie;
  final int nodeSerial;
  final CaptureTargetKind kind;
  final String label;
  final int channels;
  final String? application;
}

final class CaptureDiscovery {
  const CaptureDiscovery(this.audioProbeAvailable, this.targets, this.meetings);

  final bool audioProbeAvailable;
  final List<CaptureTarget> targets;
  final List<MeetingEvidence> meetings;
}

/// Issue names are stored as media interruption reasons. Do not rename them.
enum CaptureIssue {
  unsupportedPlatform,
  targetUnavailable,
  pipeWireUnavailable,
  routeUnverified,
  recorderExited,
  noAudio,
  storageFailure,

  /// No audio endpoint exists, or the selected one was removed.
  deviceUnavailable,

  /// Another application holds the endpoint in exclusive mode.
  deviceBusy,

  /// The operating system denied access, such as a microphone privacy setting.
  accessDenied,
}

final class CaptureException implements Exception {
  const CaptureException(this.issue);
  final CaptureIssue issue;

  @override
  String toString() => 'Capture: ${issue.name}';
}

enum CaptureEnd { stopped, frameLimit, interrupted }

final class CaptureResult {
  const CaptureResult(
    this.end, {
    this.asset,
    this.issue,
    required this.savedSegments,
    required this.savedFrames,
  });

  final CaptureEnd end;

  /// The last finalized segment, if any. Reconcile the library for all segments.
  final RecoveryEntry? asset;

  final int savedSegments;
  final int savedFrames;
  final CaptureIssue? issue;
}

/// One monotonic clock shared by the capture backends and their observers.
final Stopwatch captureClock = Stopwatch()..start();

/// Observes PCM once it is saved. [receivedAt] is [captureClock] when the
/// last frame of [pcm] reached the backend, before any queue or disk write.
typedef CapturePcmTap = void Function(
  SegmentSpec wav,
  int startFrame,
  Uint8List pcm,
  Duration receivedAt,
);

/// How long [bytes] of [format] audio play.
Duration pcmDuration(PcmFormat format, int bytes) => Duration(
  microseconds:
      bytes ~/
      format.bytesPerFrame *
      Duration.microsecondsPerSecond ~/
      format.sampleRate,
);

/// Timestamps continuous PCM from the first observed sample of a track epoch.
/// Later reads can be delayed by buffering or scheduling without shifting
/// the timeline at each WAV boundary.
final class CaptureEpochClock {
  CaptureEpochClock(this._initial);

  final SegmentSpec _initial;
  Duration? _firstSample;

  void observe(Duration lastSample, int bytes) {
    _firstSample ??= lastSample - pcmDuration(_initial.format, bytes);
  }

  TimelineAnchor? startOf(SegmentSpec segment) {
    final firstSample = _firstSample;
    if (firstSample == null) return null;
    final frames = segment.startFrame - _initial.startFrame;
    return TimelineAnchor(
      frame: segment.startFrame,
      clockId: 'agp-capture-monotonic',
      microseconds:
          firstSample.inMicroseconds +
          frames * Duration.microsecondsPerSecond ~/ _initial.format.sampleRate,
    );
  }
}

/// One running track.
abstract interface class CaptureRecording {
  /// Frames accepted by the WAV writer in this epoch. The current segment
  /// can still be lost if finalization fails.
  int get capturedFrames;

  Future<CaptureResult> get completed;

  /// Request a stop and await cleanup and media finalization.
  Future<CaptureResult> stop();
}

/// What the desktop host needs from a platform recorder. Each track is a
/// 16-bit little-endian PCM stream written as bounded WAV segments under
/// `sessionId/trackId[/epochId]/part-N.wav` in the shared media library.
abstract interface class CaptureBackend {
  Future<CaptureDiscovery> discover();

  /// Record an explicitly selected track until stopped or interrupted.
  Future<CaptureRecording> startRolling({
    required MediaLibrary library,
    required CaptureTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    String epochId = 'initial',
    int startFrame = 0,
    CapturePcmTap? onPcm,
  });
}

/// The first segment of a rolling track. Backends must use this layout so
/// recovery and transcription read every platform's media the same way.
SegmentSpec initialSegment({
  required String sessionId,
  required String trackId,
  required String epochId,
  required PcmFormat format,
  required int startFrame,
  required int segmentFrames,
}) => SegmentSpec(
  sessionId: sessionId,
  trackId: trackId,
  epochId: epochId,
  segmentId: 'part-1',
  relativePath: epochId == 'initial'
      ? '$sessionId/$trackId/part-1.wav'
      : '$sessionId/$trackId/$epochId/part-1.wav',
  format: format,
  startFrame: startFrame,
  maxFrames: segmentFrames,
);

/// The segment after [previous], starting [savedFrames] into the epoch.
SegmentSpec nextSegment(SegmentSpec previous, int index, int savedFrames) {
  final id = 'part-$index';
  final path = previous.relativePath;
  return SegmentSpec(
    sessionId: previous.sessionId,
    trackId: previous.trackId,
    epochId: previous.epochId,
    segmentId: id,
    relativePath: '${path.substring(0, path.lastIndexOf('/') + 1)}$id.wav',
    format: previous.format,
    startFrame: previous.startFrame + savedFrames,
    maxFrames: previous.maxFrames,
  );
}

final _mediaQueues = Expando<_MediaQueue>();

/// Run [action] after earlier capture operations on [library]. A media library
/// rejects concurrent operations, and every track of a recording shares one.
Future<T> serializeMedia<T>(
  MediaLibrary library,
  Future<T> Function() action,
) => (_mediaQueues[library] ??= _MediaQueue()).run(action);

final class _MediaQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() action) {
    final operation = _tail.then((_) => action());
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}
