import 'dart:async';
import 'dart:math';

import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/services.dart';

/// WASAPI capture in the Windows runner. Offers the default microphone as a
/// mono track and a loopback of the default output device as a stereo track,
/// both as 16-bit 48 kHz PCM, the same media layout as Linux capture.
///
/// Channel protocol, all on `org.agp.notebook/windows_capture`:
/// - `discover` returns `{microphone: name?, playbackStream: name?,
///   applications: [process names with active audio sessions]}`.
/// - `start {stream, kind, sampleRate, channels}` opens the endpoint or fails
///   with code `noDevice`, `deviceBusy`, `accessDenied` or `failed`.
/// - `stop {stream}` stops the worker. Its last event follows.
/// - `clock` returns the runner's QueryPerformanceCounter in microseconds.
/// The event channel sends `{stream, pcm, readUs}`, `{stream, error}` and
/// finally one `{stream, end: true}` per started stream.
final class WindowsCapture implements CaptureBackend {
  WindowsCapture({
    this.methods = const MethodChannel('org.agp.notebook/windows_capture'),
    this.events = const EventChannel('org.agp.notebook/windows_capture/events'),
    this.silenceTimeout = const Duration(seconds: 3),
  });

  final MethodChannel methods;
  final EventChannel events;

  /// A track without audio for this long ends as [CaptureIssue.noAudio]. The
  /// first packet gets three times as long, since some devices (a Bluetooth
  /// headset switching profiles) take seconds to deliver it.
  final Duration silenceTimeout;

  static const sampleRate = 48000;
  static const _microphoneSerial = 1;
  static const _systemSerial = 2;

  final _tracks = <int, _WindowsTrack>{};
  StreamSubscription<Object?>? _subscription;
  // Native streams are process-wide and outlive a Dart hot restart, so ids
  // start at a random point instead of reusing 1, 2, ... per instance.
  static var _nextStream = Random().nextInt(1 << 30);

  // Maps the runner's QueryPerformanceCounter to [captureClock]. Measured
  // once; null when the runner does not report its clock.
  Future<void>? _clockMeasured;
  Duration? _qpcOffset;

  Future<void> _measureClock() async {
    try {
      final before = captureClock.elapsed;
      final qpc = await methods.invokeMethod<int>('clock');
      final after = captureClock.elapsed;
      if (qpc != null) {
        _qpcOffset =
            before + (after - before) ~/ 2 - Duration(microseconds: qpc);
      }
    } on PlatformException {
      // Without the runner's clock, audio is stamped when it reaches Dart.
    } on MissingPluginException {
      // As above.
    }
  }

  @override
  Future<CaptureDiscovery> discover() async {
    Map<Object?, Object?>? found;
    try {
      found = await methods.invokeMapMethod<Object?, Object?>('discover');
    } on PlatformException {
      // An unavailable audio service is an unavailable probe.
    } on MissingPluginException {
      // Hosts without the Windows runner have no capture channel.
    }
    final targets = <CaptureTarget>[
      if (found?['microphone'] case final String name)
        CaptureTarget(
          serverCookie: 0,
          nodeSerial: _microphoneSerial,
          kind: CaptureTargetKind.microphone,
          label: '$name (default)',
          channels: 1,
        ),
      if (found?['playbackStream'] case final String name)
        CaptureTarget(
          serverCookie: 0,
          nodeSerial: _systemSerial,
          kind: CaptureTargetKind.playbackStream,
          label: '$name (default)',
          channels: 2,
        ),
    ];
    final applications = <String>[
      if (found?['applications'] case final List<Object?> names)
        for (final name in names)
          if (name is String) name,
    ];
    return CaptureDiscovery(
      found != null,
      List.unmodifiable(targets),
      classifyMeetingSignals(
        observedAt: DateTime.now().toUtc(),
        audioApplications: applications,
        audioProbeAvailable: found != null,
      ),
    );
  }

  @override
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
  }) async {
    if (target.channels != format.channels || format.sampleRate != sampleRate) {
      throw ArgumentError('Windows capture records 48 kHz target channels');
    }
    final initial = initialSegment(
      sessionId: sessionId,
      trackId: trackId,
      epochId: epochId,
      format: format,
      startFrame: startFrame,
      segmentFrames: segmentFrames,
    );
    try {
      await serializeMedia(library, () => library.beginTrack(initial));
    } catch (_) {
      throw const CaptureException(CaptureIssue.storageFailure);
    }
    await (_clockMeasured ??= _measureClock());
    final track = _WindowsTrack(library, initial, onPcm, silenceTimeout);
    final id = ++_nextStream;
    try {
      _subscription ??= events.receiveBroadcastStream().listen(
        _dispatch,
        onError: (Object _) {
          for (final track in _tracks.values.toList()) {
            track.fail(CaptureIssue.recorderExited);
          }
        },
      );
      _tracks[id] = track;
      try {
        await methods.invokeMethod<void>('start', {
          'stream': id,
          'kind': target.kind.name,
          'sampleRate': format.sampleRate,
          'channels': format.channels,
        });
      } on PlatformException catch (error) {
        throw CaptureException(windowsCaptureIssue(error.code));
      } on MissingPluginException {
        throw const CaptureException(CaptureIssue.unsupportedPlatform);
      }
      Future<void> stop() => methods.invokeMethod<void>('stop', {'stream': id});
      try {
        await track.reserve(initial);
      } catch (_) {
        await stop();
        rethrow;
      }
      track.begin(stop);
      return track;
    } catch (error) {
      _tracks.remove(id);
      track.cancelStart();
      await track.abandon();
      try {
        await serializeMedia(
          library,
          () => library.endTrack(
            initial,
            interruption: error is CaptureException
                ? error.issue.name
                : CaptureIssue.storageFailure.name,
          ),
        );
      } catch (_) {
        throw const CaptureException(CaptureIssue.storageFailure);
      }
      rethrow;
    }
  }

  void _dispatch(Object? event) {
    if (event case {'stream': final int id}) {
      final track = _tracks[id];
      if (track == null) return;
      switch (event) {
        // The runner stamps audio as it reads it from the device, before it
        // waits for the window thread.
        case {'pcm': final Uint8List pcm, 'readUs': final int readUs}
            when _qpcOffset != null:
          track.add(pcm, _qpcOffset! + Duration(microseconds: readUs));
        case {'pcm': final Uint8List pcm}:
          track.add(pcm, captureClock.elapsed);
        case {'error': final String code}:
          track.fail(windowsCaptureIssue(code));
        case {'end': true}:
          _tracks.remove(id);
          track.ended();
      }
    }
  }
}

/// Maps a native error code to the shared capture issue.
CaptureIssue windowsCaptureIssue(String code) => switch (code) {
  'noDevice' => CaptureIssue.deviceUnavailable,
  'deviceBusy' => CaptureIssue.deviceBusy,
  'accessDenied' => CaptureIssue.accessDenied,
  _ => CaptureIssue.recorderExited,
};

/// Writes one native stream into bounded segments. Chunks are written in
/// arrival order, so a crash loses at most the unflushed tail of a segment.
final class _WindowsTrack implements CaptureRecording {
  _WindowsTrack(this._library, this._first, this._onPcm, this._silence);

  final MediaLibrary _library;
  final SegmentSpec _first;
  final CapturePcmTap? _onPcm;
  final Duration _silence;
  late final _clock = CaptureEpochClock(_first);
  final _result = Completer<CaptureResult>();
  final _end = Completer<void>();
  Future<void> Function()? _stopNative;
  // PCM that arrives before [begin] waits for the first segment's writer.
  final _ready = Completer<void>();
  late Future<void> _writes = _ready.future;
  bool _startCancelled = false;
  // Bytes received but not yet on disk. Past [_maxPendingBytes] the writer
  // has fallen about 20 s behind and the track stops instead of buffering
  // without limit.
  int _pendingBytes = 0;
  late final int _maxPendingBytes =
      20 * _first.format.sampleRate * _first.format.bytesPerFrame;
  int _chunks = 0;
  Future<void>? _finishing;
  Timer? _watchdog;
  SegmentWriter? _sink;
  RecoveryEntry? _lastAsset;
  CaptureIssue? _issue;
  bool _stopping = false;
  bool _closed = false;
  int _written = 0;
  int _savedFrames = 0;
  int _savedSegments = 0;
  int _capturedFrames = 0;

  @override
  int get capturedFrames => _capturedFrames;

  @override
  Future<CaptureResult> get completed => _result.future;

  @override
  Future<CaptureResult> stop() {
    _stopping = true;
    _finish();
    return completed;
  }

  void begin(Future<void> Function() stopNative) {
    _stopNative = stopNative;
    _ready.complete();
    // A failure during start is already closing; [_close] waited for this
    // and now stops the worker.
    if (_finishing == null && _chunks == 0) _arm(_silence * 3);
  }

  /// The native start failed or was undone; nothing waits on this track.
  void cancelStart() {
    _startCancelled = true;
    if (!_ready.isCompleted) _ready.complete();
  }

  void _arm([Duration? timeout]) {
    _watchdog?.cancel();
    _watchdog = Timer(timeout ?? _silence, () {
      // If the isolate was blocked, this timer and queued audio are both
      // due. Look again shortly, after queued audio has been handled.
      final seen = _chunks;
      final recheck = _silence < const Duration(milliseconds: 500)
          ? _silence
          : const Duration(milliseconds: 500);
      _watchdog = Timer(recheck, () {
        if (_chunks == seen) fail(CaptureIssue.noAudio);
      });
    });
  }

  /// [receivedAt] is when the audio was read, before it waits behind earlier
  /// disk writes.
  void add(Uint8List pcm, Duration receivedAt) {
    if (_closed || _issue != null) return;
    if (pcm.length % _first.format.bytesPerFrame != 0) {
      fail(CaptureIssue.recorderExited);
      return;
    }
    _chunks++;
    if (_finishing == null) _arm();
    _pendingBytes += pcm.length;
    if (_pendingBytes > _maxPendingBytes) {
      fail(CaptureIssue.recorderExited);
      return;
    }
    _writes = _writes
        .then((_) => _write(pcm, receivedAt))
        .catchError((Object error) {
          fail(
            error is CaptureException
                ? error.issue
                : CaptureIssue.storageFailure,
          );
        })
        .whenComplete(() => _pendingBytes -= pcm.length);
  }

  void fail(CaptureIssue issue) {
    _issue ??= issue;
    _finish();
  }

  void ended() {
    if (!_end.isCompleted) _end.complete();
    if (!_stopping) fail(CaptureIssue.recorderExited);
  }

  void _finish() => _finishing ??= _close();

  Future<void> reserve(SegmentSpec spec) async {
    try {
      _sink = await serializeMedia(_library, () => _library.begin(spec));
    } catch (_) {
      throw const CaptureException(CaptureIssue.storageFailure);
    }
  }

  Future<void> abandon() async {
    final sink = _sink;
    _sink = null;
    if (sink != null) await serializeMedia(_library, sink.abandon);
  }

  Future<void> _write(Uint8List pcm, Duration receivedAt) async {
    // Audio accepted before a device failure is still saved.
    if (_closed || _issue == CaptureIssue.storageFailure) return;
    final limit = _first.maxFrames * _first.format.bytesPerFrame;
    for (var start = 0; start < pcm.length;) {
      if (_sink == null) {
        await reserve(nextSegment(_first, _savedSegments + 1, _savedFrames));
      }
      final count = min(min(pcm.length - start, limit - _written), 1024 * 1024);
      final chunk = Uint8List.sublistView(pcm, start, start + count);
      _clock.observe(receivedAt, pcm.length - start);
      await serializeMedia(_library, () => _sink!.write(chunk));
      try {
        _onPcm?.call(
          _sink!.spec,
          _first.startFrame + _capturedFrames,
          chunk,
          receivedAt - pcmDuration(_first.format, pcm.length - start - count),
        );
      } catch (_) {
        // Monitoring is best effort; the disk write already succeeded.
      }
      start += count;
      _written += count;
      _capturedFrames += count ~/ _first.format.bytesPerFrame;
      if (_written == limit) await _publish();
    }
  }

  Future<void> _publish() async {
    final sink = _sink!;
    final asset = await serializeMedia(
      _library,
      () => sink.finalize(captureStart: _clock.startOf(sink.spec)),
    );
    _lastAsset = asset;
    _savedFrames += asset.frames!;
    _savedSegments++;
    _written = 0;
    _sink = null;
  }

  Future<void> _close() async {
    _watchdog?.cancel();
    // A failure can arrive while the start is still reserving storage; wait
    // until the native stop function is known so the worker is not leaked.
    await _ready.future;
    if (_startCancelled) return;
    try {
      await _stopNative?.call();
    } catch (_) {
      _issue ??= CaptureIssue.recorderExited;
    }
    // The worker's last chunks precede its end event.
    if (_stopNative != null) {
      await _end.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    await _writes;
    _closed = true;
    // Audio already received from a lost device is still valid; keep it.
    if (_written > 0 && _issue != CaptureIssue.storageFailure) {
      try {
        await _publish();
      } catch (_) {
        _issue = CaptureIssue.storageFailure;
      }
    }
    try {
      await abandon();
    } catch (_) {
      _issue = CaptureIssue.storageFailure;
    }
    if (_savedSegments == 0) _issue ??= CaptureIssue.noAudio;
    try {
      await serializeMedia(
        _library,
        () => _library.endTrack(_first, interruption: _issue?.name),
      );
    } catch (_) {
      _issue = CaptureIssue.storageFailure;
    }
    _result.complete(
      CaptureResult(
        _issue == null ? CaptureEnd.stopped : CaptureEnd.interrupted,
        asset: _lastAsset,
        issue: _issue,
        savedFrames: _savedFrames,
        savedSegments: _savedSegments,
      ),
    );
  }
}
