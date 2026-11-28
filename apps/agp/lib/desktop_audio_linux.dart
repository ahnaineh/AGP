import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:agp_media/agp_media.dart';

import 'desktop_audio.dart';

/// Keeps PipeWire identities and native lifecycle checks inside the Linux adapter.
class LinuxAudioBackend implements DesktopAudioBackend {
  LinuxAudioBackend(this.capture);
  final LinuxCapture capture;
  final _targets = <String, CaptureTarget>{};
  @override
  String get name => 'PipeWire';

  @override
  Future<AudioDiscovery> discover() async {
    final discovery = await capture.discover();
    _targets.clear();
    final targets = [
      for (final target in discovery.targets)
        AudioTarget(
          id: 'pipewire:${target.serverCookie}:${target.nodeSerial}:${target.channels}',
          kind: AudioRouteKind.values.byName(target.kind.name),
          label: target.label,
          channels: target.channels,
          application: target.application,
        ),
    ];
    for (var i = 0; i < targets.length; i++) {
      _targets[targets[i].id] = discovery.targets[i];
    }
    return AudioDiscovery(
      discovery.audioProbeAvailable,
      targets,
      discovery.meetings,
    );
  }

  @override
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
  }) async {
    final selected = _targets[target.id];
    if (selected == null) {
      throw const AudioCaptureException(AudioCaptureIssue.targetUnavailable);
    }
    try {
      return _LinuxRecording(
        await capture.startRolling(
          library: library,
          target: selected,
          sessionId: sessionId,
          trackId: trackId,
          format: format,
          segmentFrames: segmentFrames,
          epochId: epochId,
          startFrame: startFrame,
          onPcm: onPcm,
        ),
      );
    } on CaptureException catch (error) {
      throw AudioCaptureException(_issue(error.issue));
    }
  }
}

AudioCaptureIssue _issue(CaptureIssue issue) =>
    issue == CaptureIssue.pipeWireUnavailable
    ? AudioCaptureIssue.backendUnavailable
    : AudioCaptureIssue.values.byName(issue.name);

class _LinuxRecording implements AudioRecording {
  _LinuxRecording(this.recording);
  final CaptureRecording recording;
  @override
  int get capturedFrames => recording.capturedFrames;
  @override
  Future<AudioCaptureResult> get completed => recording.completed.then(_result);
  @override
  Future<AudioCaptureResult> stop() async => _result(await recording.stop());
  AudioCaptureResult _result(CaptureResult result) => AudioCaptureResult(
    savedFrames: result.savedFrames,
    savedSegments: result.savedSegments,
    issue: result.issue == null ? null : _issue(result.issue!),
  );
}
