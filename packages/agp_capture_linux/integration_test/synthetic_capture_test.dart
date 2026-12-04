import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:agp_capture_linux/src/pipewire_graph.dart';
import 'package:agp_media/agp_media.dart';
import 'package:test/test.dart';

void main() {
  late _Fixture fixture;
  late LinuxCapture capture;

  setUp(() async {
    fixture = _Fixture(await Directory.systemTemp.createTemp('agp-pw-'));
    addTearDown(fixture.close);
    await fixture.start();
    capture = LinuxCapture(
      remote: _Fixture.remote,
      runtimeDirectory: fixture.root.path,
    );
  });

  test(
    'private graph captures isolated mono and stereo, then rejects route loss',
    () async {
      final library = await MediaLibrary.open(
        libraryRoot: Directory('${fixture.root.path}/library'),
      );
      addTearDown(library.close);
      final discovery = await capture.discover(
        browserTabs: [Uri.parse('https://meet.google.com/abc-defg-hij')],
      );
      expect(discovery.audioProbeAvailable, isTrue);
      final mic = discovery.targets.singleWhere(
        (target) => target.label == 'AGP Synthetic Mic',
      );
      final playback = discovery.targets.singleWhere(
        (target) => target.label == 'AGP Synthetic Playback',
      );
      expect((mic.kind, mic.channels), (CaptureTargetKind.microphone, 1));
      expect(
        (playback.kind, playback.channels),
        (CaptureTargetKind.playbackStream, 2),
      );
      final meetings = discovery.meetings.cast<MeetingPresence>();
      expect(meetings.map((hint) => (hint.application, hint.signal)), [
        ('Zoom', PresenceSignal.audioStream),
        ('Google Meet', PresenceSignal.browserTab),
      ]);

      SegmentSpec spec(String name, int channels, int limit) => SegmentSpec(
        sessionId: 'synthetic',
        trackId: name,
        epochId: 'epoch1',
        segmentId: 'segment1',
        relativePath: '$name.wav',
        format: PcmFormat(sampleRate: 48000, channels: channels),
        startFrame: 0,
        maxFrames: limit,
      );

      final microphoneRecording = await capture.start(
        library: library,
        target: mic,
        segment: spec('mic', 1, 480000),
      );
      addTearDown(microphoneRecording.stop);
      final playbackRecording = await capture.start(
        library: library,
        target: playback,
        segment: spec('playback', 2, 24000),
      );
      addTearDown(playbackRecording.stop);
      final stereo = await playbackRecording.completed;
      expect(stereo.issue, isNull);
      expect(stereo.end, CaptureEnd.frameLimit);
      expect(stereo.asset!.frames, 24000);
      final mono = await microphoneRecording.stop();
      expect(await microphoneRecording.stop(), same(mono));
      expect(mono.issue, isNull);
      expect(mono.end, CaptureEnd.stopped);
      expect(mono.asset!.frames, inInclusiveRange(4800, 479999));
      final micAnchor = mono.asset!.spec.anchors.single;
      final playbackAnchor = stereo.asset!.spec.anchors.single;
      expect(micAnchor.clockId, playbackAnchor.clockId);
      expect(micAnchor.frame, 0);
      expect(playbackAnchor.frame, 0);

      final monoPcm = await fixture.readPcm(library, mono.asset!);
      final stereoPcm = await fixture.readPcm(library, stereo.asset!);
      expect(_tone(monoPcm, 1, 0, 440), greaterThan(1000));
      expect(_tone(monoPcm, 1, 0, 660), lessThan(150));
      expect(_tone(stereoPcm, 2, 0, 660), greaterThan(4000));
      expect(_tone(stereoPcm, 2, 1, 990), greaterThan(4000));
      expect(_tone(stereoPcm, 2, 0, 990), lessThan(150));
      expect(_tone(stereoPcm, 2, 1, 660), lessThan(150));
      print('mono stop: ${mono.asset!.frames} frames ${mono.asset!.sha256}');
      print(
        'stereo cap: ${stereo.asset!.frames} frames ${stereo.asset!.sha256}',
      );

      final interrupted = await capture.start(
        library: library,
        target: playback,
        segment: spec('interrupted', 2, 240000),
      );
      addTearDown(interrupted.stop);
      final before = await fixture.dump();
      final sources = PipeWireGraph(before).sources(playback)!;
      final objects = (jsonDecode(before) as List<Object?>)
          .cast<Map<String, Object?>>();
      final link = objects.singleWhere(
        (object) =>
            object['type'] == 'PipeWire:Interface:Link' &&
            (object['info'] as Map<String, Object?>)['output-port-id'] ==
                sources.first.id,
      );
      await fixture.run('pw-link', ['-d', '${link['id']}']);
      final result = await interrupted.completed;
      expect(result.end, CaptureEnd.interrupted);
      expect(result.issue, CaptureIssue.routeUnverified);
      expect(result.asset, isNull);
      expect(
        (await library.reconcile()).map((entry) => entry.state),
        unorderedEquals([
          RecoveryState.ready,
          RecoveryState.ready,
          RecoveryState.interrupted,
        ]),
      );
      print('disconnected route: ${result.issue!.name}, media interrupted');

      await fixture.stopPlayback();
      await expectLater(
        capture.start(
          library: library,
          target: playback,
          segment: spec('stale', 2, 1024),
        ),
        throwsA(
          isA<CaptureException>().having(
            (error) => error.issue,
            'issue',
            CaptureIssue.targetUnavailable,
          ),
        ),
      );
    },
  );

  test(
    'two tracks rotate in place with exact WAV frame and sample accounting',
    () async {
      final root = Directory('${fixture.root.path}/library');
      var library = await MediaLibrary.open(libraryRoot: root);
      addTearDown(() => library.close());
      await fixture.replacePlayback(frameCounter: true);
      final targets = (await capture.discover()).targets;
      final mic = targets.singleWhere((target) => target.channels == 1);
      final playback = targets.singleWhere((target) => target.channels == 2);
      const micLimit = 12007;
      const stereoLimit = 15001;
      final mono = await _rolling(capture, library, mic, 'roll', micLimit);
      addTearDown(mono.stop);
      final stereo = await _rolling(
        capture,
        library,
        playback,
        'roll',
        stereoLimit,
      );
      addTearDown(stereo.stop);
      final originalRoute = await fixture.recorderObjects();
      expect(originalRoute, hasLength(5)); // two nodes and three explicit links

      await fixture.waitForPcm(root, 'roll/playbackStream/part-4.wav.partial');
      expect(await fixture.recorderObjects(), originalRoute);
      final results = await Future.wait([mono.stop(), stereo.stop()]);
      expect(await stereo.stop(), same(results[1]));
      expect(await fixture.recorderObjects(), isEmpty);
      await library.close();
      final reopened = library = await MediaLibrary.open(libraryRoot: root);
      final catalog = await reopened.reconcileCatalog();
      expect(catalog.segments.map((entry) => entry.spec.sessionId).toSet(), {
        'roll',
      });
      expect(catalog.tracks.map((track) => track.gap), everyElement(isNull));
      for (final (target, limit, result) in [
        (mic, micLimit, results[0]),
        (playback, stereoLimit, results[1]),
      ]) {
        final track = target.kind.name;
        final entries = catalog.segments
            .where((entry) => entry.spec.trackId == track)
            .toList();
        expect(result.end, CaptureEnd.stopped);
        expect(result.savedSegments, greaterThanOrEqualTo(4));
        expect(entries, hasLength(result.savedSegments));
        final total = _assertPrefix(entries, limit);
        expect(total, result.savedFrames);
        expect(
          catalog.tracks.singleWhere((item) => item.trackId == track).endFrame,
          total,
        );
        expect(entries.last.spec.startFrame + entries.last.frames!, total);
        if (target == playback) {
          expect(entries.last.frames, lessThan(limit));
          var previous = -1;
          var compared = 0;
          for (final entry in entries) {
            final pcm = await fixture.readPcm(reopened, entry);
            for (var byte = 0; byte < pcm.lengthInBytes; byte += 4) {
              final left = pcm.getInt16(byte, Endian.little);
              final right = pcm.getInt16(byte + 2, Endian.little);
              if (previous < 0 && left == 0 && right == 0) continue;
              final index = (right - 10000) * 20000 + left - 1000;
              if (previous >= 0 && index != previous + 1) {
                fail(
                  'PCM gap/duplicate: $previous -> $index at ${entry.spec.segmentId} byte $byte',
                );
              }
              previous = index;
              compared++;
            }
          }
          expect(compared, greaterThan(3 * stereoLimit));
          print(
            'stereo sample counter: $compared consecutive source frames across WAV boundaries',
          );
        }
        print(
          '$track stop/reopen: ${entries.map((entry) => entry.frames).toList()} = $total frames; no gap',
        );
      }
    },
  );

  test(
    'route loss after two rotations leaves a durable unknown gap and partial',
    () async {
      final target = (await capture.discover()).targets.singleWhere(
        (item) => item.channels == 2,
      );
      final root = Directory('${fixture.root.path}/library');
      var library = await MediaLibrary.open(libraryRoot: root);
      addTearDown(() => library.close());
      const limit = 12001;
      final recording = await _rolling(
        capture,
        library,
        target,
        'route-loss',
        limit,
      );
      addTearDown(recording.stop);
      await fixture.waitForPcm(
        root,
        'route-loss/playbackStream/part-3.wav.partial',
      );
      await fixture.stopPlayback();
      final result = await recording.completed;
      expect(result.end, CaptureEnd.interrupted);
      expect(result.issue, CaptureIssue.routeUnverified);
      expect(result.savedSegments, greaterThanOrEqualTo(2));
      await library.close();
      final reopened = library = await MediaLibrary.open(libraryRoot: root);
      final catalog = await reopened.reconcileCatalog();
      final ready = catalog.segments
          .where((entry) => entry.isPlayable)
          .toList();
      final end = _assertPrefix(ready, limit);
      expect(end, result.savedFrames);
      expect(catalog.segments.last.state, RecoveryState.interrupted);
      final gap = catalog.tracks.single.gap!;
      expect(gap.beforeFrame, end);
      expect(gap.durationMicroseconds, isNull);
      expect(gap.reason, result.issue!.name);
      expect(await fixture.recorderObjects(), isEmpty);
      await fixture.replacePlayback();
      await expectLater(
        _rolling(capture, reopened, target, 'stale-selection', limit),
        throwsA(
          isA<CaptureException>().having(
            (e) => e.issue,
            'issue',
            CaptureIssue.targetUnavailable,
          ),
        ),
      );
      expect(await fixture.recorderObjects(), isEmpty);
      print(
        'route loss/reopen: ${ready.length} WAVs, $end frames, partial and unknown gap; same label rejected',
      );
    },
  );

  test(
    'write failure while starting a successor preserves the committed prefix',
    () async {
      final root = Directory('${fixture.root.path}/faults');
      var published = 0;
      final owner = await MediaLibrary.open(
        libraryRoot: root,
        onBoundary: (boundary) {
          if (boundary == MediaBoundary.ready) published++;
          if (boundary == MediaBoundary.append && published == 2) {
            throw const FileSystemException('Injected write failure');
          }
        },
      );
      final target = (await capture.discover()).targets.singleWhere(
        (item) => item.channels == 2,
      );
      const limit = 10003;
      try {
        final recording = await _rolling(
          capture,
          owner,
          target,
          'fault',
          limit,
        );
        final result = await recording.completed;
        expect(result.issue, CaptureIssue.storageFailure);
        expect(result.savedSegments, 2);
        expect(result.savedFrames, 2 * limit);
      } finally {
        await owner.close();
      }

      final reopened = await MediaLibrary.open(libraryRoot: root);
      addTearDown(reopened.close);
      final catalog = await reopened.reconcileCatalog();
      expect(catalog.segments.map((entry) => entry.state), [
        RecoveryState.ready,
        RecoveryState.ready,
        RecoveryState.interrupted,
      ]);
      expect(
        _assertPrefix(catalog.segments.take(2).toList(), limit),
        2 * limit,
      );
      final gap = catalog.tracks.single.gap!;
      expect(
        (gap.beforeFrame, gap.reason, gap.durationMicroseconds),
        (2 * limit, 'storageFailure', null),
      );
      expect(await fixture.recorderObjects(), isEmpty);
      print(
        'write failure/reopen: 2 WAVs, ${gap.beforeFrame} frames, partial and unknown gap',
      );
    },
  );

  test(
    'stop during the third seal leaves an exact boundary and no empty successor',
    () async {
      final root = Directory('${fixture.root.path}/stop-at-boundary');
      var sealed = 0;
      late CaptureRecording recording;
      final owner = await MediaLibrary.open(
        libraryRoot: root,
        onBoundary: (boundary) {
          if (boundary == MediaBoundary.sealed && ++sealed == 3) {
            recording.stop().ignore();
          }
        },
      );
      final target = (await capture.discover()).targets.singleWhere(
        (item) => item.channels == 1,
      );
      const limit = 8009;
      try {
        recording = await _rolling(capture, owner, target, 'stop', limit);
        final result = await recording.completed;
        expect(result.end, CaptureEnd.stopped);
        expect(result.savedSegments, 3);
        expect(result.savedFrames, 3 * limit);
      } finally {
        await owner.close();
      }
      final reopened = await MediaLibrary.open(libraryRoot: root);
      addTearDown(reopened.close);
      final catalog = await reopened.reconcileCatalog();
      expect(catalog.segments, hasLength(3));
      expect(_assertPrefix(catalog.segments, limit), 3 * limit);
      expect(catalog.tracks.single.gap, isNull);
      expect(await fixture.recorderObjects(), isEmpty);
      print(
        'stop during seal/reopen: 3 WAVs, ${3 * limit} frames, no empty partial',
      );
    },
  );

  test(
    'SIGKILL near rollover recovers the committed prefix and track gap',
    () async {
      final buildRoot = Directory('${fixture.root.path}/worker');
      final build = await Process.run(Platform.resolvedExecutable, [
        'build',
        'cli',
        '--target',
        'integration_test/fixtures/crash_capture.dart',
        '--output',
        buildRoot.path,
      ]);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');
      const limit = 8009;
      for (final boundary in ['renamed', 'ready', 'append']) {
        final root = Directory('${fixture.root.path}/crash-$boundary');
        final child = await Process.start(
          '${buildRoot.path}/bundle/bin/crash_capture',
          [_Fixture.remote, fixture.root.path, root.path, boundary],
        );
        addTearDown(() => fixture._stop(child));
        final error = child.stderr.transform(utf8.decoder).join();
        child.stdout.drain<void>().ignore();
        final exit = await child.exitCode.timeout(const Duration(seconds: 8));
        expect(exit, -9, reason: await error);
        final reopened = await MediaLibrary.open(libraryRoot: root);
        try {
          final catalog = await reopened.reconcileCatalog();
          expect(catalog.segments.map((entry) => entry.state), [
            RecoveryState.ready,
            RecoveryState.ready,
            boundary == 'renamed'
                ? RecoveryState.recovered
                : RecoveryState.ready,
            if (boundary == 'append') RecoveryState.interrupted,
          ]);
          expect(
            _assertPrefix(catalog.segments.take(3).toList(), limit),
            3 * limit,
          );
          final gap = catalog.tracks.single.gap!;
          expect(
            (gap.beforeFrame, gap.reason, gap.durationMicroseconds),
            (3 * limit, 'captureUnclosed', null),
          );
          expect(
            (await reopened.reconcileCatalog()).segments
                .take(3)
                .map((entry) => entry.state),
            everyElement(RecoveryState.ready),
          );
          print(
            'SIGKILL at $boundary/reopen: 3 WAVs, ${gap.beforeFrame} frames, unknown tail gap',
          );
        } finally {
          await reopened.close();
        }
        await fixture._waitUntil(
          () async => (await fixture.recorderObjects()).isEmpty,
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<CaptureRecording> _rolling(
  LinuxCapture capture,
  MediaLibrary library,
  CaptureTarget target,
  String session,
  int limit,
) => capture.startRolling(
  library: library,
  target: target,
  sessionId: session,
  trackId: target.kind.name,
  format: PcmFormat(sampleRate: 48000, channels: target.channels),
  segmentFrames: limit,
);

int _assertPrefix(List<RecoveryEntry> entries, int limit) {
  expect(entries, isNotEmpty);
  var next = 0;
  for (final (index, entry) in entries.indexed) {
    expect(entry.isPlayable, isTrue);
    expect(entry.spec.epochId, 'initial');
    expect(entry.spec.segmentId, 'part-${index + 1}');
    expect(entry.spec.startFrame, next);
    expect(
      entry.frames,
      index == entries.length - 1 ? inInclusiveRange(1, limit) : limit,
    );
    next += entry.frames!;
  }
  return next;
}

double _tone(ByteData pcm, int channels, int channel, int frequency) {
  var sine = 0.0;
  var cosine = 0.0;
  // Use the last 100 ms, clear of any startup transient.
  final frames = pcm.lengthInBytes ~/ (channels * 2);
  for (var i = frames - 4800; i < frames; i++) {
    final sample = pcm.getInt16((i * channels + channel) * 2, Endian.little);
    final angle = 2 * pi * frequency * i / 48000;
    sine += sample * sin(angle);
    cosine += sample * cos(angle);
  }
  return sqrt(sine * sine + cosine * cosine) / 4800;
}

final class _Fixture {
  _Fixture(this.root);
  final Directory root;
  static const remote = 'agp-synthetic';
  final _children = <Process>[];
  late Process _playback;
  Map<String, String> get _environment => {
    // All fixture clients are explicitly confined to this private socket.
    'PIPEWIRE_RUNTIME_DIR': root.path,
    'PIPEWIRE_AUTOCONNECT': 'false',
  };

  Future<void> start() async {
    final config = await File('${root.path}/fixture.conf').writeAsString('''
context.properties = {
    core.daemon = true
    core.name = "$remote"
    default.clock.rate = 48000
}
context.spa-libs = {
    support.* = support/libspa-support
    audio.convert.* = audioconvert/libspa-audioconvert
    audiotestsrc = audiotestsrc/libspa-audiotestsrc
}
context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-access }
    { name = libpipewire-module-metadata }
    { name = libpipewire-module-spa-node-factory }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-adapter }
    { name = libpipewire-module-link-factory }
]
context.objects = [
    { factory = spa-node-factory
      args = {
        factory.name = support.node.driver
        node.name = "AGP Synthetic Driver"
        priority.driver = 20000
      }
    }
    { factory = adapter
      args = {
        factory.name = audiotestsrc
        node.name = "agp-synthetic-mic"
        node.description = "AGP Synthetic Mic"
        media.class = "Audio/Source"
        audio.position = [ MONO ]
        node.param.PortConfig = { direction = Output mode = dsp format = { mediaType = audio mediaSubtype = raw format = F32P rate = 48000 channels = 1 position = [ MONO ] } }
        audio.channels = 1
        adapter.auto-port-config = { mode = dsp position = preserve }
      }
    }
]
''');
    await _child(
      'pipewire',
      ['-c', config.path],
      {'XDG_CONFIG_HOME': root.path, 'PIPEWIRE_CONFIG_DIR': root.path},
    );
    await _waitUntil(
      () async =>
          (await FileSystemEntity.type('${root.path}/$remote')) !=
          FileSystemEntityType.notFound,
    );

    await _startPlayback();
  }

  Future<void> _startPlayback({bool frameCounter = false}) async {
    final raw = ByteData(48000 * 20 * 4);
    for (var i = 0; i < 48000 * 20; i++) {
      raw.setInt16(
        i * 4,
        frameCounter
            ? 1000 + i % 20000
            : (16000 * sin(2 * pi * 660 * i / 48000)).round(),
        Endian.little,
      );
      raw.setInt16(
        i * 4 + 2,
        frameCounter
            ? 10000 + i ~/ 20000
            : (16000 * sin(2 * pi * 990 * i / 48000)).round(),
        Endian.little,
      );
    }
    final file = await File(
      '${root.path}/generated.pcm',
    ).writeAsBytes(raw.buffer.asUint8List());
    _playback = await _child('pw-play', [
      '--remote=$remote',
      '--target=0',
      '--raw',
      '--rate=48000',
      '--channels=2',
      '--channel-map=FL,FR',
      '--format=s16',
      '--properties={"node.description":"AGP Synthetic Playback",'
          '"application.name":"Zoom","node.always-process":true,'
          '"adapter.auto-port-config":{"mode":"dsp","position":"preserve"}}',
      file.path,
    ]);
    await _waitUntil(() async {
      final targets = PipeWireGraph(await dump()).targets;
      return targets.any((target) => target.label == 'AGP Synthetic Playback');
    });
  }

  Future<void> _waitUntil(Future<bool> Function() condition) async {
    final watch = Stopwatch()..start();
    do {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    } while (watch.elapsed < const Duration(seconds: 5));
    throw StateError('Private fixture did not become ready');
  }

  Future<String> dump() => run('pw-dump', const ['-N']);

  Future<String> run(String program, List<String> arguments) async {
    final result = await Process.run(program, [
      '-r',
      remote,
      ...arguments,
    ], environment: _environment).timeout(const Duration(seconds: 5));
    if (result.exitCode != 0) {
      throw ProcessException(
        program,
        arguments,
        result.stderr.toString(),
        result.exitCode,
      );
    }
    return result.stdout as String;
  }

  Future<Process> _child(
    String program,
    List<String> arguments, [
    Map<String, String> extra = const {},
  ]) async {
    final process = await Process.start(
      program,
      arguments,
      environment: {..._environment, ...extra},
    );
    _children.add(process);
    process.stdout.drain<void>().ignore();
    process.stderr
        .transform(systemEncoding.decoder)
        .listen((message) => stderr.write(message));
    return process;
  }

  Future<ByteData> readPcm(MediaLibrary owner, RecoveryEntry entry) async {
    final wav = await File(
      '${owner.root}/${entry.spec.relativePath}',
    ).readAsBytes();
    expect(String.fromCharCodes(wav.take(4)), 'RIFF');
    expect(wav.length, 44 + entry.frames! * entry.spec.format.bytesPerFrame);
    return ByteData.sublistView(wav, 44);
  }

  Future<void> stopPlayback() => _stop(_playback);

  Future<void> replacePlayback({bool frameCounter = false}) async {
    await stopPlayback();
    await _startPlayback(frameCounter: frameCounter);
  }

  Future<void> waitForPcm(Directory library, String relativePath) =>
      _waitUntil(() async {
        final file = File('${library.path}/$relativePath');
        try {
          return await file.length() > 44;
        } on FileSystemException {
          return false;
        }
      });

  Future<Set<(int, Object?)>> recorderObjects() async {
    final objects = (jsonDecode(await dump()) as List)
        .cast<Map<String, dynamic>>();
    final nodes = <int>{
      for (final item in objects)
        if (item['type'] == 'PipeWire:Interface:Node' &&
            (item['info']['props']['node.name'] as String? ?? '').startsWith(
              'agp-capture-',
            ))
          item['id'] as int,
    };
    return {
      for (final item in objects)
        if (nodes.contains(item['id']) ||
            (item['type'] == 'PipeWire:Interface:Link' &&
                nodes.contains(item['info']['input-node-id'])))
          (item['id'] as int, item['info']['props']['object.serial']),
    };
  }

  Future<void> _stop(Process process) async {
    process.kill(ProcessSignal.sigterm);
    await process.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return process.exitCode;
      },
    );
  }

  Future<void> close() async {
    for (final process in _children.reversed) {
      await _stop(process);
    }
    await root.delete(recursive: true);
  }
}
