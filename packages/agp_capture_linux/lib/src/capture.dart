import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';

import 'meeting_evidence.dart';
import 'pipewire_graph.dart';
import 'pipewire_tools.dart';

final class CaptureDiscovery {
  CaptureDiscovery._(this.audioProbeAvailable, this.targets, this.meetings);

  final bool audioProbeAvailable;
  final List<CaptureTarget> targets;
  final List<MeetingEvidence> meetings;
}

enum CaptureIssue {
  unsupportedPlatform,
  targetUnavailable,
  pipeWireUnavailable,
  routeUnverified,
  recorderExited,
  noAudio,
  storageFailure,
}

final class CaptureException implements Exception {
  const CaptureException(this.issue);
  final CaptureIssue issue;

  @override
  String toString() => 'Linux capture: ${issue.name}';
}

enum CaptureEnd { stopped, frameLimit, interrupted }

final class CaptureResult {
  const CaptureResult._(this.end, {this.asset, this.issue});

  final CaptureEnd end;
  final RecoveryEntry? asset;
  final CaptureIssue? issue;
}

final class CaptureRecording {
  CaptureRecording._(this._run) : completed = _run.record();

  final _CaptureRun _run;
  final Future<CaptureResult> completed;

  /// Request a stop and await cleanup and media finalization.
  Future<CaptureResult> stop() {
    _run.stopRequested = true;
    return completed;
  }
}

/// Explicit, bounded PipeWire capture. All selected tracks may share one
/// MediaLibrary owner. Await their completion before other library operations.
final class LinuxCapture {
  LinuxCapture({String? remote, String? runtimeDirectory})
    : _tools = PipeWireTools(remote, runtimeDirectory);

  final PipeWireTools _tools;
  static final _mediaQueues = Expando<_MediaQueue>();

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
    return CaptureDiscovery._(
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
      process = await _tools.start('pw-record', [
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

    final queue = _mediaQueues[library] ??= _MediaQueue();
    final run = _CaptureRun(_tools, process, name, target, segment, queue);
    try {
      await run.connect(sources);
      await run.reserve(library);
      await run.verify();
      return CaptureRecording._(run);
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

final class _MediaQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() action) {
    final operation = _tail.then((_) => action());
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}

final class _CaptureRun {
  _CaptureRun(
    this.tools,
    this.process,
    this.name,
    this.target,
    this.segment,
    this.queue,
  ) {
    process.stderr.drain<void>().ignore();
    unawaited(process.exitCode.then((_) => _exited = true));
    reader = StreamIterator(
      process.stdout.where((chunk) {
        if (_acceptingAudio) return true;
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
  final _MediaQueue queue;
  late final StreamIterator<List<int>> reader;
  late final Future<bool> _firstRead;
  late final List<Port> _sources;
  late final List<Port> _inputs;
  late final Map<Edge, int> _links;
  SegmentWriter? _sink;
  bool _exited = false;
  bool _acceptingAudio = false;
  int _discardedRemainder = 0;
  bool stopRequested = false;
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

  Future<void> reserve(MediaLibrary library) async {
    try {
      _sink = await queue.run(() => library.begin(segment));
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
      if (routeCheck != null) return;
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
    var written = 0;
    var pending = Uint8List(0);
    var skip = (frameSize - _discardedRemainder) % frameSize;
    _acceptingAudio = true;
    var next = _firstRead;
    try {
      while (!stopRequested && written < limit) {
        final hasData = await next.timeout(
          const Duration(seconds: 2),
          onTimeout: () {
            if (stopRequested) return false;
            throw const CaptureException(CaptureIssue.noAudio);
          },
        );
        if (stopRequested) break;
        if (!hasData) {
          throw CaptureException(_routeIssue ?? CaptureIssue.recorderExited);
        }

        final chunk = reader.current;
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
        final count = min(available, limit - written);
        for (var start = 0; start < count; start += 1024 * 1024) {
          final end = min(count, start + 1024 * 1024);
          await queue.run(
            () => _sink!.write(Uint8List.sublistView(bytes, start, end)),
          );
        }
        written += count;
        pending = Uint8List.sublistView(bytes, available);

        if (!stopRequested && written < limit) next = reader.moveNext();
      }

      watcher.cancel();
      await routeCheck;
      if (_routeIssue case final CaptureIssue issue) {
        throw CaptureException(issue);
      }
      if (written == 0) throw const CaptureException(CaptureIssue.noAudio);
      await verify();
      await closeRecorder();
      final asset = await queue.run(_sink!.finalize);
      return CaptureResult._(
        written == limit ? CaptureEnd.frameLimit : CaptureEnd.stopped,
        asset: asset,
      );
    } catch (error) {
      watcher.cancel();
      await routeCheck;
      await closeRecorder();
      try {
        await abandon();
      } on Exception {
        return const CaptureResult._(
          CaptureEnd.interrupted,
          issue: CaptureIssue.storageFailure,
        );
      }
      return CaptureResult._(
        CaptureEnd.interrupted,
        issue:
            _routeIssue ??
            (error is CaptureException
                ? error.issue
                : CaptureIssue.storageFailure),
      );
    }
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
      await queue.run(sink.abandon);
    }
  }
}
