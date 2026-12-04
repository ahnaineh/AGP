import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/desktop_windows_capture.dart';
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop_speech_fixture.dart';

const _methods = MethodChannel('agp.test/windows_capture');
const _events = EventChannel('agp.test/windows_capture/events');

/// A fake Windows runner speaking the capture channel protocol.
final class _FakeRunner {
  _FakeRunner() {
    _messenger.setMockMethodCallHandler(_methods, _handle);
    _messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (_, sink) => _sink = sink,
        onCancel: (_) => _sink = null,
      ),
    );
  }

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Object? discovery = {
    'microphone': 'Headset Microphone',
    'playbackStream': 'Speakers',
    'applications': ['ms-teams', 'explorer'],
  };
  String? startError;
  FutureOr<void> Function(int stream)? onStart;

  /// The runner's QueryPerformanceCounter in microseconds, if it has one.
  int Function()? qpc;
  final calls = <MethodCall>[];
  final started = <int>[];
  MockStreamHandlerEventSink? _sink;

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'clock' when qpc != null:
        return qpc!();
      case 'discover':
        if (discovery == null) throw PlatformException(code: 'failed');
        return discovery;
      case 'start':
        if (startError case final code?) throw PlatformException(code: code);
        final id = (call.arguments as Map<Object?, Object?>)['stream'] as int;
        started.add(id);
        await onStart?.call(id);
        return null;
      case 'stop':
        final id = (call.arguments as Map<Object?, Object?>)['stream'] as int;
        // The worker's end event follows the stop reply.
        scheduleMicrotask(() => end(id));
        return null;
    }
    throw MissingPluginException();
  }

  void pcm(
    int stream,
    int frames,
    int channels, [
    int value = 1,
    int? readUs,
  ]) => _sink!.success({
    'stream': stream,
    'pcm': Uint8List(frames * channels * 2)..fillRange(0, 2, value),
    'readUs': ?readUs,
  });

  void error(int stream, String code) =>
      _sink!.success({'stream': stream, 'error': code});

  void end(int stream) => _sink?.success({'stream': stream, 'end': true});

  void close() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeRunner runner;
  late Directory directory;
  late MediaLibrary library;
  late WindowsCapture capture;

  setUp(() async {
    runner = _FakeRunner();
    directory = await Directory.systemTemp.createTemp('agp-win-capture-');
    library = await MediaLibrary.open(
      libraryRoot: Directory(p.join(directory.path, 'media')),
    );
    capture = WindowsCapture(methods: _methods, events: _events);
  });

  tearDown(() async {
    runner.close();
    await library.close();
    await directory.delete(recursive: true);
  });

  Future<CaptureRecording> start(
    CaptureTarget target, {
    int segmentFrames = 4,
    CapturePcmTap? onPcm,
    WindowsCapture? backend,
  }) => (backend ?? capture).startRolling(
    library: library,
    target: target,
    sessionId: 'capture-1',
    trackId: target.kind.name,
    format: PcmFormat(
      sampleRate: WindowsCapture.sampleRate,
      channels: target.channels,
    ),
    segmentFrames: segmentFrames,
    onPcm: onPcm,
  );

  test(
    'composer dictation captures only the microphone outside the archive',
    () async {
      final host = await DesktopCaptureHost.open(directory, capture: capture);
      addTearDown(host.close);
      final scratch = await directory.createTemp('dictation-');
      final started = Completer<void>();
      final finish = Completer<bool>();
      final levels = <double>[];
      final clip = host.recordDictation(
        scratch,
        finish: finish.future,
        cancelled: () => false,
        onRecording: started.complete,
        onLevel: levels.add,
      );
      await started.future;
      expect(host.activeMeetingId, isNull);
      expect(host.canConfigure, isFalse);
      final start = runner.calls.singleWhere((call) => call.method == 'start');
      expect((start.arguments as Map)['kind'], 'microphone');
      runner.pcm(runner.started.single, 4800, 1, 64);
      finish.complete(true);
      final saved = (await clip)!;
      expect(levels, [closeTo(0.502, 0.002), 0.0]);
      expect(saved.frames, 4800);
      expect(await saved.wav.exists(), isTrue);
      expect(await library.savedSegments('dictation'), isEmpty);
      expect(host.canConfigure, isTrue);
      await host.close();
    },
  );

  test('discovery maps default endpoints and audio sessions', () async {
    final discovery = await capture.discover();
    expect(discovery.audioProbeAvailable, isTrue);
    final [microphone, system] = discovery.targets;
    expect(
      (microphone.kind, microphone.nodeSerial, microphone.channels),
      (CaptureTargetKind.microphone, 1, 1),
    );
    expect(microphone.label, 'Headset Microphone (default)');
    expect(
      (system.kind, system.nodeSerial, system.channels),
      (CaptureTargetKind.playbackStream, 2, 2),
    );
    expect(system.label, 'Speakers (default)');
    expect(
      discovery.meetings.whereType<MeetingPresence>().map(
        (presence) => presence.application,
      ),
      ['Microsoft Teams'],
    );

    runner.discovery = {'applications': <Object?>[]};
    final empty = await capture.discover();
    expect(empty.audioProbeAvailable, isTrue);
    expect(empty.targets, isEmpty);

    runner.discovery = null;
    final failed = await capture.discover();
    expect(failed.audioProbeAvailable, isFalse);
    expect(
      failed.meetings.single,
      isA<MeetingUnknown>().having(
        (unknown) => unknown.reason,
        'reason',
        UnknownMeetingReason.probeUnavailable,
      ),
    );
  });

  test(
    'native start errors map to capture issues and close the track',
    () async {
      final microphone = (await capture.discover()).targets.first;
      for (final (code, issue) in [
        ('noDevice', CaptureIssue.deviceUnavailable),
        ('deviceBusy', CaptureIssue.deviceBusy),
        ('accessDenied', CaptureIssue.accessDenied),
        ('failed', CaptureIssue.recorderExited),
      ]) {
        runner.startError = code;
        await expectLater(
          capture.startRolling(
            library: library,
            target: microphone,
            sessionId: 'capture-$code',
            trackId: 'microphone',
            format: PcmFormat(sampleRate: 48000, channels: 1),
            segmentFrames: 4,
          ),
          throwsA(
            isA<CaptureException>().having((e) => e.issue, 'issue', issue),
          ),
        );
      }
      final starts = [
        for (final call in runner.calls)
          if (call.method == 'start') call.arguments as Map<Object?, Object?>,
      ];
      final ids = [for (final s in starts) s['stream'] as int];
      expect(ids.toSet(), hasLength(4));
      expect(Map.of(starts.last)..remove('stream'), {
        'kind': 'microphone',
        'sampleRate': 48000,
        'channels': 1,
      });
      final catalog = await library.reconcileCatalog();
      expect(catalog.segments, isEmpty);
      expect(catalog.tracks.map((track) => track.gap?.reason).toSet(), {
        'deviceUnavailable',
        'deviceBusy',
        'accessDenied',
        'recorderExited',
      });
    },
  );

  test('stream events roll over into bounded WAV segments', () async {
    final system = (await capture.discover()).targets.last;
    final taps = <(int, int)>[];
    final timestamps = <Duration>[];
    final recording = await start(
      system,
      onPcm: (_, frame, pcm, at) {
        taps.add((frame, pcm.length));
        timestamps.add(at);
      },
    );
    final stream = runner.started.single;
    runner.pcm(stream, 3, 2);
    runner.pcm(stream, 6, 2);
    await _until(() => recording.capturedFrames == 9);

    final result = await recording.stop();
    expect(result.end, CaptureEnd.stopped);
    expect(result.issue, isNull);
    expect((result.savedSegments, result.savedFrames), (3, 9));
    expect(taps, [(0, 12), (3, 4), (4, 16), (8, 4)]);
    expect(runner.calls.last.method, 'stop');

    await library.close();
    library = await MediaLibrary.open(
      libraryRoot: Directory(p.join(directory.path, 'media')),
    );
    final catalog = await library.reconcileCatalog();
    final firstSample =
        timestamps.first -
        pcmDuration(PcmFormat(sampleRate: 48000, channels: 2), 12);
    final anchors = catalog.segments.map((entry) => entry.spec.anchors.single);
    expect(anchors.map((anchor) => anchor.frame), [0, 4, 8]);
    expect(anchors.map((anchor) => anchor.clockId).toSet(), hasLength(1));
    expect(
      anchors.map((anchor) => anchor.microseconds - firstSample.inMicroseconds),
      [0, 83, 166],
    );
    expect(
      catalog.segments.map(
        (entry) =>
            (entry.spec.relativePath, entry.spec.startFrame, entry.frames),
      ),
      [
        ('capture-1/playbackStream/part-1.wav', 0, 4),
        ('capture-1/playbackStream/part-2.wav', 4, 4),
        ('capture-1/playbackStream/part-3.wav', 8, 1),
      ],
    );
    expect(catalog.tracks.single.gap, isNull);
  });

  test('a removed device keeps received audio and marks the gap', () async {
    final microphone = (await capture.discover()).targets.first;
    final recording = await start(microphone, segmentFrames: 100);
    final stream = runner.started.single;
    // All three chunks are queued behind disk writes when the error arrives.
    runner.pcm(stream, 2, 1);
    runner.pcm(stream, 2, 1);
    runner.pcm(stream, 1, 1);
    runner.error(stream, 'noDevice');
    runner.end(stream);
    final result = await recording.completed;
    expect(result.end, CaptureEnd.interrupted);
    expect(result.issue, CaptureIssue.deviceUnavailable);
    expect((result.savedSegments, result.savedFrames), (1, 5));
    final catalog = await library.reconcileCatalog();
    expect(catalog.tracks.single.gap?.reason, 'deviceUnavailable');
  });

  test('a silent stream ends as noAudio and stops the worker', () async {
    final quiet = WindowsCapture(
      methods: _methods,
      events: _events,
      silenceTimeout: const Duration(milliseconds: 50),
    );
    final microphone = (await quiet.discover()).targets.first;
    final recording = await start(microphone, backend: quiet);
    final result = await recording.completed;
    expect(result.issue, CaptureIssue.noAudio);
    expect(result.savedSegments, 0);
    expect(runner.calls.last.method, 'stop');
  });

  test(
    'a failure while the start is reserving storage stops the worker',
    () async {
      final microphone = (await capture.discover()).targets.first;
      // An odd byte count is malformed 16-bit PCM; it arrives before begin().
      runner.onStart = (id) => scheduleMicrotask(
        () => runner._sink!.success({'stream': id, 'pcm': Uint8List(3)}),
      );
      final recording = await start(microphone);
      final result = await recording.completed;
      expect(result.issue, CaptureIssue.recorderExited);
      final stream = runner.started.single;
      expect(
        runner.calls.where(
          (c) =>
              c.method == 'stop' &&
              (c.arguments as Map<Object?, Object?>)['stream'] == stream,
        ),
        hasLength(1),
      );
    },
  );

  test('audio that falls 20 s behind the disk stops the track', () async {
    final microphone = (await capture.discover()).targets.first;
    final recording = await start(microphone, segmentFrames: 48000 * 30);
    runner.pcm(runner.started.single, 48000 * 21, 1);
    final result = await recording.completed;
    expect(result.issue, CaptureIssue.recorderExited);
    expect(runner.calls.last.method, 'stop');
  });

  test('the desktop host records both Windows routes', () async {
    final workspace = Directory(p.join(directory.path, 'workspace'));
    await workspace.create();
    final host = await DesktopCaptureHost.open(
      workspace,
      capture: WindowsCapture(methods: _methods, events: _events),
      segmentFrames: 48000,
    );
    try {
      await host.refresh();
      expect(host.controls.canStart, isFalse);
      await host.saveRoutes(host.targets);
      await host.refresh();
      expect(host.controls.canStart, isTrue);

      runner.startError = 'noDevice';
      await host.controls.startManual();
      expect(host.controls.state, DesktopCaptureState.idle);
      expect(host.controls.captureError, contains('No audio device'));

      runner.startError = null;
      await host.controls.startManual();
      expect(host.controls.state, DesktopCaptureState.recording);
      final [microphone, system] = runner.started;
      runner.pcm(microphone, 480, 1);
      runner.pcm(system, 480, 2);
      await _until(() => host.markNow(host.activeMeetingId!) != null);
      await host.controls.stop();
      expect(host.controls.state, DesktopCaptureState.idle);
      expect(host.controls.captureError, isNull);
      expect(host.lastSaved, 'Saved 2 WAV files.');
      final catalog = await host.inspectMedia();
      expect(catalog!.segments.map((entry) => entry.spec.trackId).toSet(), {
        'microphone',
        'playbackStream',
      });
    } finally {
      await host.close();
    }
  });
  // Audio waits either in Dart behind the WAV writer, or in the runner while
  // its window thread opens the second endpoint. The runner stamps the
  // latter with QueryPerformanceCounter as it reads it.
  for (final native in [false, true]) {
    test(
      'live transcript orders audio that waited ${native ? 'in the runner' : 'behind the WAV writer'} during a slow route start',
      () async {
        if (native) {
          runner.qpc = () => captureClock.elapsed.inMicroseconds + 7000000;
        }
        int? read() => runner.qpc?.call();
        // The speech fixture is a real loopback WebSocket server.
        HttpOverrides.global = null;
        final fixture = await SpeechFixture.open();
        final workspace = Directory(p.join(directory.path, 'workspace'));
        await workspace.create();
        final profiles = DesktopSpeechProfiles(workspace, cloud: fixture.cloud);
        final memory = MemoryStore.open(
          File(p.join(directory.path, 'a.sqlite')),
        );
        final run = DesktopSpeechRun(
          profiles: profiles,
          memory: memory,
          mediaRoot: Directory(p.join(workspace.path, 'media')),
          inspectMedia: () async => null,
          save: (fn) => fn(),
          onSaved: (_, _, _) async {},
        );
        final host =
            await DesktopCaptureHost.open(
                workspace,
                capture: WindowsCapture(methods: _methods, events: _events),
                segmentFrames: 48000 * 30,
              )
              ..speech = run;
        try {
          await profiles.validateAndSave((
            provider: SpeechProvider.deepgram,
            model: 'nova-3',
            language: SpeechOption.bilingual,
            python: '',
            whisper: '',
            diarizer: '',
          ), 'fixture-dg');
          profiles.setDispatch(SpeechDispatch.live);
          await host.refresh();
          await host.saveRoutes(host.targets);
          await host.refresh();
          // System audio is heard as soon as its device opens, but the start
          // reply comes 1 s later.
          runner.onStart = (stream) async {
            if (runner.started.length < 2) return;
            final heard = read();
            if (!native) runner.pcm(stream, 4800, 2);
            await Future<void>.delayed(const Duration(seconds: 1));
            if (native) runner.pcm(stream, 4800, 2, 1, heard);
          };
          final starting = host.controls.startManual();
          await _until(() => runner.started.length == 2);
          final [microphone, system] = runner.started;
          await Future<void>.delayed(const Duration(milliseconds: 500));
          runner.pcm(microphone, 4800, 1, 1, read());
          await starting;
          expect(host.controls.state, DesktopCaptureState.recording);
          runner.pcm(microphone, 48000, 1, 1, read());
          runner.pcm(system, 48000, 2, 1, read());
          List<LiveCaptionLine> finals() => [
            for (final line in run.liveCaptions.lines)
              if (!line.interim) line,
          ];
          await _until(() => finals().length == 4);
          final first = {
            for (final line in finals().reversed) line.turn.track: line,
          };
          // Both routes heard their first words 0.1 s into their own audio.
          // System audio was heard 500 ms before the microphone.
          expect(finals().first.turn.track, 'playbackStream');
          expect(
            first['microphone']!.at - first['playbackStream']!.at,
            greaterThan(const Duration(milliseconds: 300)),
          );
          await host.controls.stop();
        } finally {
          await host.close();
          run.dispose();
          profiles.dispose();
          await memory.close();
          await fixture.close();
        }
      },
    );
  }
}
