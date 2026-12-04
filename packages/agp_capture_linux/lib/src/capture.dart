import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';

import 'pipewire_graph.dart';
import 'pipewire_tools.dart';

final class _PipeWireRecording implements CaptureRecording {
  _PipeWireRecording(this._run) : completed = _run.record();

  final _CaptureRun _run;
  @override
  final Future<CaptureResult> completed;

  @override
  int get capturedFrames => _run.capturedFrames;

  @override
  Future<CaptureResult> stop() {
    _run.stopRequested = true;
    return completed;
  }
}

/// Explicit, bounded PipeWire capture. All selected tracks may share one
/// MediaLibrary owner. Await their completion before other library operations.
final class LinuxCapture implements CaptureBackend {
  LinuxCapture({String? remote, String? runtimeDirectory})
    : _tools = PipeWireTools(remote, runtimeDirectory);

  final PipeWireTools _tools;

  @override
  Future<CaptureDiscovery> discover({
    Iterable<String> applications = const [],
    Iterable<String> windowApplications = const [],
    Iterable<Uri> browserTabs = const [],
  }) async {
    var available = false;
    var targets = const <CaptureTarget>[];
    var audioApplications = const <String>[];
    if (Platform.isLinux) {
      try {
        final graph = await _readGraph(_tools);
        final discoveredTargets = List<CaptureTarget>.unmodifiable(
          graph.targets,
        );
        audioApplications = graph.audioApplications.toList();
        targets = discoveredTargets;
        available = true;
      } on Exception {
        // Keep host observations useful when PipeWire cannot be inspected.
      } on TypeError {
        // A malformed or unsupported pw-dump payload is an unavailable probe.
      }
    }
    return CaptureDiscovery(
      available,
      targets,
      classifyMeetingSignals(
        observedAt: DateTime.now().toUtc(),
        applications: applications,
        windowApplications: windowApplications,
        audioApplications: audioApplications,
        browserTabs: browserTabs,
        audioProbeAvailable: available,
      ),
    );
  }

  /// Start one selected track after the host receives explicit user consent.
  Future<CaptureRecording> start({
    required MediaLibrary library,
    required CaptureTarget target,
    required SegmentSpec segment,
  }) => _start(library, target, segment, rolling: false);

  /// Record an explicitly selected track until stopped or interrupted. The
  /// recorder and links stay in place while each bounded WAV writer is replaced.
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
    try {
      return await _start(
        library,
        target,
        initial,
        rolling: true,
        onPcm: onPcm,
      );
    } catch (error) {
      try {
        await serializeMedia(
          library,
          () => library.endTrack(
            initial,
            interruption: _captureIssue(error).name,
          ),
        );
      } catch (_) {
        throw const CaptureException(CaptureIssue.storageFailure);
      }
      rethrow;
    }
  }

  Future<CaptureRecording> _start(
    MediaLibrary library,
    CaptureTarget target,
    SegmentSpec segment, {
    required bool rolling,
    CapturePcmTap? onPcm,
  }) async {
    if (!Platform.isLinux || Endian.host != Endian.little) {
      throw const CaptureException(CaptureIssue.unsupportedPlatform);
    }
    if (target.channels != segment.format.channels) {
      throw ArgumentError('Segment channels must match the selected target');
    }
    final graph = await _readGraph(_tools);
    final sources = graph.sources(target);
    if (sources == null) {
      throw const CaptureException(CaptureIssue.targetUnavailable);
    }

    final name = 'agp-capture-$pid-${Random.secure().nextInt(1 << 32)}';
    final Process process;
    try {
      process = await _tools.startRecorder([
        '--remote=${_tools.remote}',
        '--target=0',
        '--properties={"node.name":"$name","node.autoconnect":false,'
            '"node.dont-reconnect":true,"node.dont-fallback":true,'
            '"adapter.auto-port-config":{"mode":"dsp","position":"preserve"}}',
        '--rate=${segment.format.sampleRate}',
        '--channels=${target.channels}',
        '--channel-map=${target.channels == 1 ? 'MONO' : 'FL,FR'}',
        '--format=s16',
        '--raw',
        '-',
      ]);
    } on ProcessException {
      throw const CaptureException(CaptureIssue.pipeWireUnavailable);
    }

    final run = _CaptureRun(
      _tools,
      process,
      name,
      target,
      segment,
      library,
      rolling,
      onPcm,
    );
    try {
      await run.connect(sources);
      await run.reserve(segment);
      await run.verify();
      return _PipeWireRecording(run);
    } on TypeError {
      await run.closeRecorder();
      await run.abandon();
      throw const CaptureException(CaptureIssue.routeUnverified);
    } catch (_) {
      await run.closeRecorder();
      await run.abandon();
      rethrow;
    }
  }
}

CaptureIssue _captureIssue(Object error) =>
    error is CaptureException ? error.issue : CaptureIssue.storageFailure;

Future<PipeWireGraph> _readGraph(PipeWireTools tools) async {
  try {
    final graph = await tools.graph();
    graph.cookie; // Require an identifiable server even when it has no targets.
    return graph;
  } on Exception {
    throw const CaptureException(CaptureIssue.pipeWireUnavailable);
  } on TypeError {
    throw const CaptureException(CaptureIssue.pipeWireUnavailable);
  } on StateError {
    throw const CaptureException(CaptureIssue.pipeWireUnavailable);
  }
}

final class _CaptureRun {
  _CaptureRun(
    this.tools,
    this.process,
    this.name,
    this.target,
    this.segment,
    this.library,
    this.rolling,
    this.onPcm,
  ) {
    process.stderr.drain<void>().ignore();
    unawaited(process.exitCode.then((_) => _exited = true));
    reader = StreamIterator(
      process.stdout.where((chunk) {
        if (_acceptingAudio) {
          // Reading pauses during disk writes, so stamp audio as it arrives.
          _receivedAt = captureClock.elapsed;
          return true;
        }
        _discardedRemainder =
            (_discardedRemainder + chunk.length) % segment.format.bytesPerFrame;
        return false;
      }),
    );
    _firstRead = reader.moveNext()..ignore();
  }

  final PipeWireTools tools;
  final Process process;
  final String name;
  final CaptureTarget target;
  final SegmentSpec segment;
  final MediaLibrary library;
  final bool rolling;
  final CapturePcmTap? onPcm;
  late final StreamIterator<List<int>> reader;
  late final Future<bool> _firstRead;
  late final List<Port> _sources;
  late final List<Port> _inputs;
  late final Map<Edge, int> _links;
  SegmentWriter? _sink;
  bool _exited = false;
  bool _acceptingAudio = false;
  Duration _receivedAt = Duration.zero;
  int _discardedRemainder = 0;
  bool stopRequested = false;
  int capturedFrames = 0;
  CaptureIssue? _routeIssue;

  Future<void> connect(List<Port> sources) async {
    final deadline = Stopwatch()..start();
    do {
      final graph = await _readGraph(tools);
      if (_exited) throw const CaptureException(CaptureIssue.recorderExited);
      if (!_samePorts(graph.sources(target), sources)) {
        throw const CaptureException(CaptureIssue.targetUnavailable);
      }
      final inputs = graph.recorderInputs(name, process.pid);
      if (inputs != null && inputs.length == sources.length) {
        _sources = sources;
        _inputs = inputs;
        try {
          for (var i = 0; i < sources.length; i++) {
            await tools.link(sources[i], inputs[i]);
          }
        } on Exception {
          throw const CaptureException(CaptureIssue.routeUnverified);
        }
        final linked = await _readGraph(tools);
        final links = linked.verifyLinks(_sources, _inputs);
        if (links == null) {
          throw const CaptureException(CaptureIssue.routeUnverified);
        }
        _links = links;
        _verifyGraph(linked);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    } while (deadline.elapsed < const Duration(seconds: 3));
    throw const CaptureException(CaptureIssue.routeUnverified);
  }

  Future<void> reserve(SegmentSpec spec) async {
    try {
      _sink = await serializeMedia(library, () => library.begin(spec));
    } catch (_) {
      throw const CaptureException(CaptureIssue.storageFailure);
    }
  }

  void _verifyGraph(PipeWireGraph graph) {
    if (_exited) throw const CaptureException(CaptureIssue.recorderExited);
    if (!_samePorts(graph.sources(target), _sources) ||
        !_samePorts(graph.recorderInputs(name, process.pid), _inputs)) {
      throw const CaptureException(CaptureIssue.routeUnverified);
    }
    final links = graph.verifyLinks(_sources, _inputs);
    if (links == null ||
        _links.entries.any((entry) => links[entry.key] != entry.value)) {
      throw const CaptureException(CaptureIssue.routeUnverified);
    }
  }

  Future<void> verify() async {
    final graph = await _readGraph(tools);
    try {
      _verifyGraph(graph);
    } on TypeError {
      throw const CaptureException(CaptureIssue.routeUnverified);
    }
  }

  bool _samePorts(List<Port>? current, List<Port> expected) =>
      current != null &&
      current.length == expected.length &&
      Iterable<int>.generate(
        current.length,
      ).every((i) => current[i] == expected[i]);

  Future<CaptureResult> record() async {
    Future<void>? routeCheck;
    final watcher = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (routeCheck != null || _routeIssue != null) return;
      routeCheck = verify()
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace _) {
              _routeIssue = error is CaptureException
                  ? error.issue
                  : CaptureIssue.routeUnverified;
              process.kill(ProcessSignal.sigterm);
            },
          )
          .whenComplete(() => routeCheck = null);
    });

    final frameSize = segment.format.bytesPerFrame;
    final limit = segment.maxFrames * frameSize;
    final clock = CaptureEpochClock(segment);
    var written = 0;
    var savedFrames = 0;
    var savedSegments = 0;
    RecoveryEntry? lastAsset;
    CaptureIssue? issue;
    var end = CaptureEnd.stopped;

    Future<void> publish() async {
      await routeCheck;
      if (_routeIssue case final lost?) throw CaptureException(lost);
      await verify();
      final asset = await serializeMedia(library, () {
        if (_routeIssue case final lost?) throw CaptureException(lost);
        final sink = _sink!;
        return sink.finalize(captureStart: clock.startOf(sink.spec));
      });
      lastAsset = asset;
      savedFrames += asset.frames!;
      savedSegments++;
      written = 0;
      _sink = null;
    }

    var pending = Uint8List(0);
    var skip = (frameSize - _discardedRemainder) % frameSize;
    _acceptingAudio = true;
    var next = _firstRead;
    try {
      while (!stopRequested && _routeIssue == null) {
        final hasData = await next.timeout(
          const Duration(seconds: 2),
          onTimeout: () {
            if (stopRequested) return false;
            throw const CaptureException(CaptureIssue.noAudio);
          },
        );
        if (stopRequested || _routeIssue != null) break;
        if (!hasData) throw const CaptureException(CaptureIssue.recorderExited);

        final chunk = reader.current;
        final receivedAt = _receivedAt;
        final offset = min(skip, chunk.length);
        skip -= offset;
        final bytes = Uint8List(pending.length + chunk.length - offset)
          ..setAll(0, pending)
          ..setRange(
            pending.length,
            pending.length + chunk.length - offset,
            chunk,
            offset,
          );
        final available = bytes.length - bytes.length % frameSize;
        for (var start = 0; start < available;) {
          if (_routeIssue case final lost?) throw CaptureException(lost);
          if (_sink == null) {
            if (stopRequested) break;
            await reserve(nextSegment(segment, savedSegments + 1, savedFrames));
          }

          final count = min(
            min(available - start, limit - written),
            1024 * 1024,
          );
          final pcm = Uint8List.sublistView(bytes, start, start + count);
          clock.observe(receivedAt, available - start);
          await serializeMedia(library, () => _sink!.write(pcm));
          try {
            onPcm?.call(
              _sink!.spec,
              segment.startFrame + capturedFrames,
              pcm,
              receivedAt -
                  pcmDuration(segment.format, available - start - count),
            );
          } catch (_) {
            // Monitoring is best effort. The recorder owns this buffer and
            // its disk write regardless of the observer's state.
          }
          start += count;
          written += count;
          capturedFrames += count ~/ frameSize;

          if (written == limit) {
            await publish();
            if (!rolling) {
              end = CaptureEnd.frameLimit;
              break;
            }
          }
        }
        // Keep only the incomplete frame between reads, not its backing chunk.
        pending = Uint8List.fromList(bytes.sublist(available));
        if (end == CaptureEnd.frameLimit ||
            stopRequested ||
            _routeIssue != null) {
          break;
        }
        next = reader.moveNext();
      }

      watcher.cancel();
      await routeCheck;
      if (_routeIssue case final lost?) throw CaptureException(lost);
      if (written > 0) await publish();
      if (savedSegments == 0) {
        throw const CaptureException(CaptureIssue.noAudio);
      }
    } catch (error) {
      issue = _routeIssue ?? _captureIssue(error);
    } finally {
      watcher.cancel();
      await routeCheck;
      issue ??= _routeIssue;
      try {
        try {
          await closeRecorder();
        } finally {
          await abandon();
        }
      } catch (_) {
        issue = CaptureIssue.storageFailure;
      }
    }

    if (rolling) {
      try {
        await serializeMedia(
          library,
          () => library.endTrack(segment, interruption: issue?.name),
        );
      } catch (_) {
        issue = CaptureIssue.storageFailure;
      }
    }
    return CaptureResult(
      issue == null ? end : CaptureEnd.interrupted,
      asset: lastAsset,
      issue: issue,
      savedFrames: savedFrames,
      savedSegments: savedSegments,
    );
  }

  Future<void> closeRecorder() async {
    process.kill(ProcessSignal.sigterm);
    await process.exitCode.timeout(
      const Duration(seconds: 1),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return process.exitCode;
      },
    );
    await reader.cancel();
  }

  Future<void> abandon() async {
    if (_sink case final SegmentWriter sink) {
      await serializeMedia(library, sink.abandon);
    }
  }
}
