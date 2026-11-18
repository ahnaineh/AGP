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
  late MediaLibrary library;
  late LinuxCapture capture;

  setUpAll(() async {
    fixture = _Fixture(await Directory.systemTemp.createTemp('agp-pw-'));
    addTearDown(fixture.close);
    await fixture.start();
    capture = LinuxCapture(
      remote: _Fixture.remote,
      runtimeDirectory: fixture.root.path,
    );
    library = await MediaLibrary.open(
      libraryRoot: Directory('${fixture.root.path}/library'),
    );
    addTearDown(library.close);
  });

  test(
    'private graph captures isolated mono and stereo, then rejects route loss',
    () async {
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

    final raw = ByteData(48000 * 20 * 4);
    for (var i = 0; i < 48000 * 20; i++) {
      raw.setInt16(
        i * 4,
        (16000 * sin(2 * pi * 660 * i / 48000)).round(),
        Endian.little,
      );
      raw.setInt16(
        i * 4 + 2,
        (16000 * sin(2 * pi * 990 * i / 48000)).round(),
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
