import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';
import 'package:agp_capture_linux/agp_capture_linux.dart' show MeetingEvidence;

enum AudioRouteKind { microphone, playbackStream }

enum AudioCaptureIssue {
  unsupportedPlatform,
  targetUnavailable,
  backendUnavailable,
  routeUnverified,
  recorderExited,
  noAudio,
  storageFailure,
  bufferOverflow,
  discontinuity,
  timestampError,
}

class AudioCaptureException implements Exception {
  const AudioCaptureException(this.issue);
  final AudioCaptureIssue issue;
}

/// An opaque, backend-specific lifetime identity, never a persisted PID alone.
class AudioTarget {
  const AudioTarget({
    required this.id,
    required this.kind,
    required this.label,
    required this.channels,
    this.application,
  });
  final String id, label;
  final AudioRouteKind kind;
  final int channels;
  final String? application;
}

class AudioDiscovery {
  const AudioDiscovery(this.audioProbeAvailable, this.targets, this.meetings);
  final bool audioProbeAvailable;
  final List<AudioTarget> targets;
  final List<MeetingEvidence> meetings;
}

class AudioCaptureResult {
  const AudioCaptureResult({
    required this.savedFrames,
    required this.savedSegments,
    this.issue,
    this.discontinuities = 0,
  });
  final int savedFrames, savedSegments;
  final int discontinuities;
  final AudioCaptureIssue? issue;
}

typedef AudioPcmTap = void Function(int frame, Uint8List pcm);

abstract interface class AudioRecording {
  int get capturedFrames;
  Future<AudioCaptureResult> get completed;
  Future<AudioCaptureResult> stop();
}

abstract interface class DesktopAudioBackend {
  String get name;
  Future<AudioDiscovery> discover();
  Future<AudioRecording> startRolling({
    required MediaLibrary library,
    required AudioTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    required String epochId,
    required int startFrame,
    AudioPcmTap? onPcm,
    void Function(int frame)? onDiscontinuity,
  });
}
