import 'dart:io';

import 'package:agp/desktop_audio.dart';
import 'package:agp/desktop_audio_windows.dart';
import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/windows-audio');
  late Directory directory;
  late MediaLibrary library;
  late WindowsAudioBackend backend;
  late List<Map<String, Object>> packets;
  late Map<int, int> reads;
  var next = 0;
  bool reject = false;
  bool live = false;
  final stopped = <int>{};
  final calls = <String>[];
  final gaps = <int>[];
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('yari-capture-test-');
    library = await MediaLibrary.open(libraryRoot: directory);
    backend = WindowsAudioBackend(channel: channel);
    packets = [];
    reads = {};
    next = 0;
    reject = false;
    live = false;
    stopped.clear();
    calls.clear();
    gaps.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'discover':
              return {
                'processLoopback': true,
                'targets': [
                  {
                    'id': 'process:42:100',
                    'kind': 'playbackStream',
                    'label': 'Fixture',
                    'application': '',
                  },
                ],
              };
            case 'start':
              if (reject) throw PlatformException(code: 'targetUnavailable');
              reads[++next] = 0;
              return next;
            case 'drain':
              final handle = call.arguments as int;
              final read = reads[handle]!;
              reads[handle] = read + 1;
              return {
                'ready': true,
                'finished': read > 0 && (!live || stopped.contains(handle)),
                'error': '',
                'packets': read == 0 ? packets : <Map<String, Object>>[],
              };
            case 'stop':
              stopped.add(call.arguments as int);
              return null;
            case 'release':
              return null;
          }
          return null;
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await library.close();
    await directory.delete(recursive: true);
  });
  Map<String, Object> packet(int frames, {int position = 0, int flags = 0}) => {
    'pcm': Uint8List(frames * 4),
    'position': position,
    'flags': flags,
    'qpc': 10000000 + position * 10000000 ~/ 48000,
  };
  Future<AudioRecording> start(String track, {int maxFrames = 2}) =>
      backend.startRolling(
        library: library,
        target: AudioTarget(
          id: 'process:42:100',
          kind: AudioRouteKind.playbackStream,
          label: 'Synthetic target',
          channels: 2,
        ),
        sessionId: 'test',
        trackId: track,
        format: PcmFormat(sampleRate: 48000, channels: 2),
        segmentFrames: maxFrames,
        epochId: 'initial',
        startFrame: 0,
        onDiscontinuity: gaps.add,
      );

  test('native PCM rolls into durable segments with QPC anchors and survives reopen', () async {
    packets = [packet(5)];
    final recording = await start('playback');
    final result = await recording.completed;
    expect(result.issue, isNull);
    expect(result.savedFrames, 5);
    expect(result.savedSegments, 3);
    expect(recording.capturedFrames, 5);
    await library.close();
    library = await MediaLibrary.open(libraryRoot: directory);
    final catalog = await library.reconcileCatalog();
    final segments = catalog.segments.toList()
      ..sort((a, b) => a.spec.startFrame.compareTo(b.spec.startFrame));
    expect(segments.map((s) => s.frames), [2, 2, 1]);
    expect(segments.map((s) => s.spec.startFrame), [0, 2, 4]);
    expect(segments.map((s) => s.spec.anchors.single.microseconds), [
      1000000,
      1000041,
      1000083,
    ]);
    expect(catalog.tracks.single.gap, isNull);
  });

  test(
    'a discontinuity is marked durably while later PCM keeps recording',
    () async {
      packets = [packet(2), packet(2, position: 99, flags: 1)];
      final result = await (await start('playback', maxFrames: 20)).completed;
      expect(result.issue, isNull);
      expect(result.discontinuities, 1);
      expect(result.savedFrames, 4);
      expect(result.savedSegments, 1);
      expect(gaps, [2]);
      await library.close();
      library = await MediaLibrary.open(libraryRoot: directory);
      final catalog = await library.reconcileCatalog();
      final gap = catalog.segments.single.spec.gaps.single;
      expect(gap.beforeFrame, 2);
      expect(gap.reason, 'discontinuity');
      expect(gap.durationMicroseconds, isNull);
      expect(catalog.segments.single.spec.anchors, hasLength(2));
      expect(catalog.tracks.single.gap, isNull);
    },
  );

  test(
    'a gap at rollover belongs to the next segment without fake PCM',
    () async {
      packets = [
        packet(2, flags: 1),
        packet(2, position: 90, flags: 1),
        packet(1, position: 92),
      ];
      final result = await (await start('playback')).completed;
      expect(result.issue, isNull);
      expect(result.savedFrames, 5);
      expect(result.discontinuities, 1);
      final segments = (await library.reconcileCatalog()).segments.toList()
        ..sort((a, b) => a.spec.startFrame.compareTo(b.spec.startFrame));
      expect(segments.map((s) => s.frames), [2, 2, 1]);
      expect(segments[0].spec.gaps, isEmpty);
      expect(segments[1].spec.gaps.single.beforeFrame, 2);
      expect(gaps, [2]);
    },
  );

  test(
    'device positions are not treated as converted PCM frame offsets',
    () async {
      packets = [
        packet(480),
        packet(480, position: 441),
        packet(480, position: 882),
      ];
      final recording = await start('playback', maxFrames: 2000);
      final result = await recording.completed;
      expect(result.issue, isNull);
      expect(result.savedFrames, 1440);
      expect((await library.reconcileCatalog()).tracks.single.gap, isNull);
    },
  );

  test(
    'the meeting remains recording after a gap and stops only on request',
    () async {
      live = true;
      packets = [packet(480), packet(480, position: 960, flags: 1)];
      final host = await DesktopCaptureHost.open(
        await Directory('${directory.path}/host').create(),
        backend: backend,
      );
      try {
        await host.refresh();
        await host.saveRoutes(host.targets);
        await host.controls.startManual();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(host.controls.state, DesktopCaptureState.recording);
        expect(host.activeMeetingId, isNotNull);
        await host.controls.stop();
        expect(host.controls.state, DesktopCaptureState.idle);
        final catalog = await host.inspectMedia();
        expect(catalog!.segments.single.frames, 960);
        expect(catalog.segments.single.spec.gaps.single.beforeFrame, 480);
      } finally {
        await host.close();
      }
    },
  );

  test('invalid timestamps are not saved as trusted anchors', () async {
    packets = [packet(2, flags: 4)];
    final result = await (await start('playback')).completed;
    expect(result.issue, AudioCaptureIssue.timestampError);
    expect(result.savedFrames, 0);
    final catalog = await library.reconcileCatalog();
    expect(catalog.segments, isEmpty);
    expect(catalog.tracks.single.gap?.reason, 'timestampError');
  });

  test(
    'two simultaneous tracks serialize writes through the same archive',
    () async {
      packets = [packet(3)];
      final recordings = await Future.wait([
        start('microphone'),
        start('playback'),
      ]);
      final results = await Future.wait(recordings.map((r) => r.completed));
      expect(results.map((r) => r.issue), [null, null]);
      final catalog = await library.reconcileCatalog();
      expect(catalog.tracks, hasLength(2));
      expect(catalog.segments, hasLength(4));
    },
  );

  test(
    'a stale native selection fails without silently selecting another route',
    () async {
      reject = true;
      await expectLater(
        start('playback'),
        throwsA(
          isA<AudioCaptureException>().having(
            (e) => e.issue,
            'issue',
            AudioCaptureIssue.targetUnavailable,
          ),
        ),
      );
      expect(calls.where((c) => c == 'start'), hasLength(1));
      final catalog = await library.reconcileCatalog();
      expect(catalog.segments, isEmpty);
      expect(catalog.tracks.single.gap?.reason, 'startFailed');
    },
  );
}
