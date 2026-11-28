import 'dart:async';
import 'dart:math';

import 'package:agp_capture_linux/agp_capture_linux.dart'
    show classifyMeetingSignals;
import 'package:agp_media/agp_media.dart';
import 'package:flutter/services.dart';

import 'desktop_audio.dart';

class WindowsAudioBackend implements DesktopAudioBackend {
  WindowsAudioBackend({MethodChannel? channel, this.onPacketDiagnostic})
    : channel = channel ?? const MethodChannel('dev.yari/audio_capture');
  final MethodChannel channel;
  final void Function(Map<Object?, Object?> metadata)? onPacketDiagnostic;
  static final _queues = Expando<_MediaQueue>();
  @override
  String get name => 'Windows audio';

  @override
  Future<AudioDiscovery> discover() async {
    try {
      final raw = (await channel.invokeMapMethod<String, Object?>('discover'))!;
      final targets = [
        for (final item in raw['targets'] as List)
          if (item case {
            'id': final String id,
            'kind': final String kind,
            'label': final String label,
            'application': final String app,
          })
            AudioTarget(
              id: id,
              kind: AudioRouteKind.values.byName(kind),
              label: label,
              channels: 2,
              application: app.isEmpty ? null : app,
            ),
      ];
      return AudioDiscovery(
        raw['processLoopback'] == true,
        targets,
        classifyMeetingSignals(
          observedAt: DateTime.now().toUtc(),
          applications: targets.map(
            (t) => switch (t.application?.toLowerCase()) {
              'zoom.exe' => 'zoom',
              'ms-teams.exe' || 'msteams.exe' || 'teams.exe' => 'teams',
              'webex.exe' || 'ciscocollabhost.exe' => 'webex',
              _ => t.application ?? '',
            },
          ),
        ),
      );
    } on PlatformException {
      return const AudioDiscovery(false, [], []);
    } on MissingPluginException {
      return const AudioDiscovery(false, [], []);
    }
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
    if (format.sampleRate != 48000 || format.channels != 2) {
      throw const AudioCaptureException(AudioCaptureIssue.routeUnverified);
    }
    final queue = _queues[library] ??= _MediaQueue();
    final initial = SegmentSpec(
      sessionId: sessionId,
      trackId: trackId,
      epochId: epochId,
      segmentId: 'part-1',
      relativePath: '$sessionId/$trackId/$epochId/part-1.wav',
      format: format,
      startFrame: startFrame,
      maxFrames: segmentFrames,
    );
    await queue.run(() => library.beginTrack(initial));
    int? handle;
    try {
      handle = await channel.invokeMethod<int>('start', target.id);
      if (handle == null) {
        throw const AudioCaptureException(AudioCaptureIssue.backendUnavailable);
      }
      final clock = Stopwatch()..start();
      final initialPackets = <Map<Object?, Object?>>[];
      while (true) {
        final batch = (await channel.invokeMapMethod<String, Object?>(
          'drain',
          handle,
        ))!;
        initialPackets.addAll(
          (batch['packets'] as List).cast<Map<Object?, Object?>>(),
        );
        if (batch['error'] != '') {
          throw AudioCaptureException(_issue(batch['error'] as String));
        }
        if (batch['ready'] == true) break;
        if (batch['finished'] == true || clock.elapsedMilliseconds > 6000) {
          throw const AudioCaptureException(
            AudioCaptureIssue.backendUnavailable,
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return _WindowsRecording(
        channel,
        handle,
        library,
        queue,
        initial,
        initialPackets,
        onPcm,
        onPacketDiagnostic,
        onDiscontinuity,
      );
    } catch (error) {
      if (handle != null) {
        await channel.invokeMethod<void>('stop', handle);
        await channel.invokeMethod<void>('release', handle);
      }
      await queue.run(
        () => library.endTrack(initial, interruption: 'startFailed'),
      );
      if (error is AudioCaptureException) rethrow;
      throw AudioCaptureException(
        error is PlatformException
            ? _issue(error.code)
            : AudioCaptureIssue.storageFailure,
      );
    }
  }
}

AudioCaptureIssue _issue(String code) => AudioCaptureIssue.values.firstWhere(
  (issue) => issue.name == code,
  orElse: () => AudioCaptureIssue.recorderExited,
);

class _MediaQueue {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }
}

class _WindowsRecording implements AudioRecording {
  _WindowsRecording(
    this.channel,
    this.handle,
    this.library,
    this.queue,
    this.initial,
    this.initialPackets,
    this.onPcm,
    this.onPacketDiagnostic,
    this.onDiscontinuity,
  ) {
    completed = _record();
  }
  final MethodChannel channel;
  final int handle;
  final MediaLibrary library;
  final _MediaQueue queue;
  final SegmentSpec initial;
  final List<Map<Object?, Object?>> initialPackets;
  final AudioPcmTap? onPcm;
  final void Function(Map<Object?, Object?> metadata)? onPacketDiagnostic;
  final void Function(int frame)? onDiscontinuity;
  @override
  late final Future<AudioCaptureResult> completed;
  @override
  int capturedFrames = 0;
  bool _stopping = false, _finished = false;

  @override
  Future<AudioCaptureResult> stop() async {
    if (!_stopping && !_finished) {
      _stopping = true;
      try {
        await channel.invokeMethod<void>('stop', handle);
      } on PlatformException {
        /* The drain path reports native completion. */
      }
    }
    return completed;
  }

  Future<AudioCaptureResult> _record() async {
    SegmentWriter? sink;
    var savedFrames = 0, savedSegments = 0, segmentWritten = 0;
    var discontinuities = 0;
    MediaGap? pendingGap;
    AudioCaptureIssue? issue;
    Future<void> publish() async {
      if (sink == null) return;
      final asset = await queue.run(() => sink!.finalize());
      savedFrames += asset.frames!;
      savedSegments++;
      sink = null;
      segmentWritten = 0;
    }

    Future<void> accept(Map<Object?, Object?> packet) async {
      onPacketDiagnostic?.call({
        'flags': packet['flags'],
        'position': packet['position'],
        'qpc': packet['qpc'],
        'frames': (packet['pcm'] as Uint8List).length ~/ 4,
      });
      final flags = packet['flags'] as int;
      if ((flags & 4) != 0) {
        throw const AudioCaptureException(AudioCaptureIssue.timestampError);
      }
      final pcm = packet['pcm'] as Uint8List;
      final frameSize = initial.format.bytesPerFrame;
      if (pcm.length % frameSize != 0) {
        throw const AudioCaptureException(AudioCaptureIssue.discontinuity);
      }
      if (pcm.isEmpty) return;
      // Keep real loss visible without ending the whole meeting. Device
      // counters are not converted PCM offsets; use WASAPI's explicit flag.
      if (capturedFrames > 0 && (flags & 1) != 0) {
        final frame = initial.startFrame + capturedFrames;
        final gap = MediaGap(beforeFrame: frame, reason: 'discontinuity');
        if (sink == null) {
          pendingGap = gap;
        } else {
          await queue.run(
            () => sink!.markGap(
              gap,
              anchor: TimelineAnchor(
                frame: frame,
                clockId: 'windows-qpc',
                microseconds: (packet['qpc'] as int) ~/ 10,
              ),
            ),
          );
        }
        discontinuities++;
        try {
          onDiscontinuity?.call(frame);
        } catch (_) {
          // Monitoring cannot invalidate the durable audio path.
        }
      }
      for (var offset = 0; offset < pcm.length;) {
        if (sink == null) {
          final part = 'part-${savedSegments + 1}';
          final spec = SegmentSpec(
            sessionId: initial.sessionId,
            trackId: initial.trackId,
            epochId: initial.epochId,
            segmentId: part,
            relativePath:
                '${initial.sessionId}/${initial.trackId}/${initial.epochId}/$part.wav',
            format: initial.format,
            startFrame: initial.startFrame + savedFrames,
            maxFrames: initial.maxFrames,
            anchors: [
              TimelineAnchor(
                frame: initial.startFrame + savedFrames,
                clockId: 'windows-qpc',
                microseconds:
                    (packet['qpc'] as int) ~/ 10 +
                    (offset ~/ frameSize) *
                        1000000 ~/
                        initial.format.sampleRate,
              ),
            ],
            gaps: pendingGap == null ? const [] : [pendingGap!],
          );
          sink = await queue.run(() => library.begin(spec));
          pendingGap = null;
        }
        final count = min(
          pcm.length - offset,
          (initial.maxFrames - segmentWritten) * frameSize,
        );
        final bytes = Uint8List.sublistView(pcm, offset, offset + count);
        await queue.run(() => sink!.write(bytes));
        try {
          onPcm?.call(initial.startFrame + capturedFrames, bytes);
        } catch (_) {
          /* Monitoring cannot invalidate the durable audio write. */
        }
        capturedFrames += count ~/ frameSize;
        segmentWritten += count ~/ frameSize;
        offset += count;
        if (segmentWritten == initial.maxFrames) await publish();
      }
    }

    try {
      for (final packet in initialPackets) {
        await accept(packet);
      }
      while (true) {
        final batch = (await channel.invokeMapMethod<String, Object?>(
          'drain',
          handle,
        ))!;
        for (final packet
            in (batch['packets'] as List).cast<Map<Object?, Object?>>()) {
          await accept(packet);
        }
        if (batch['finished'] == true) {
          if (batch['error'] != '') issue = _issue(batch['error'] as String);
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    } catch (error) {
      issue = error is AudioCaptureException
          ? error.issue
          : error is PlatformException
          ? AudioCaptureIssue.recorderExited
          : AudioCaptureIssue.storageFailure;
    } finally {
      try {
        await channel.invokeMethod<void>('stop', handle);
        await channel.invokeMethod<void>('release', handle);
        // Keep the validated prefix even if the next packet or route was lost.
        await publish();
        issue ??= savedFrames == 0 ? AudioCaptureIssue.noAudio : null;
        await queue.run(
          () => library.endTrack(initial, interruption: issue?.name),
        );
      } catch (_) {
        issue = AudioCaptureIssue.storageFailure;
        try {
          await queue.run(() async {
            await sink?.abandon();
          });
        } catch (_) {}
        try {
          await queue.run(
            () => library.endTrack(initial, interruption: issue!.name),
          );
        } catch (_) {}
      }
      _finished = true;
    }
    return AudioCaptureResult(
      savedFrames: savedFrames,
      savedSegments: savedSegments,
      issue: issue,
      discontinuities: discontinuities,
    );
  }
}
