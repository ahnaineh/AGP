// Allow the one-time native worker build on CI hosts.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';
import 'package:cli_util/cli_util.dart' show dartExecutable;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

SegmentSpec spec(
  String id, {
  String? path,
  int channels = 1,
  int maxFrames = 160,
  List<TimelineAnchor> anchors = const [],
  List<MediaGap> gaps = const [],
}) => SegmentSpec(
  sessionId: 'session',
  trackId: 'mic',
  epochId: 'epoch',
  segmentId: id,
  relativePath: path ?? 'session/$id.wav',
  format: PcmFormat(sampleRate: 16000, channels: channels),
  startFrame: 0,
  maxFrames: maxFrames,
  anchors: anchors,
  gaps: gaps,
);

void main() {
  late Directory root;
  late Directory workerBuild;
  late String crashWorker;
  setUpAll(() async {
    // Build once, before opening SQLite in this process. Each child launches
    // the bundle directly, so it never reruns hooks or rewrites a loaded DLL.
    workerBuild = await Directory.systemTemp.createTemp('agp-crash-worker-');
    final build = await Process.run(dartExecutable!, [
      'build',
      'cli',
      '--target',
      'test/fixtures/crash_writer.dart',
      '--output',
      workerBuild.path,
    ]);
    expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');
    crashWorker = p.join(
      workerBuild.path,
      'bundle',
      'bin',
      Platform.isWindows ? 'crash_writer.exe' : 'crash_writer',
    );
    expect(await File(crashWorker).exists(), isTrue);
  });
  tearDownAll(() async {
    await workerBuild.delete(recursive: true);
  });
  MediaLibrary? library;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('agp-media-test-');
  });
  tearDown(() async {
    await library?.close();
    library = null;
    await root.delete(recursive: true);
  });

  for (final replaceAudio in [false, true]) {
    test(
      replaceAudio
          ? 'WAV deletion recovery preserves replacement audio'
          : 'WAV deletion recovery unlinks audio matching the approved digest',
      () async {
        final asset = spec('retired');
        library = await MediaLibrary.open(
          libraryRoot: root,
          onBoundary: (boundary) {
            if (boundary == MediaBoundary.wavDeletionApproved) {
              throw StateError('Interrupted before unlink');
            }
          },
        );
        final writer = await library!.begin(asset);
        await writer.write(Uint8List(320));
        await writer.finalize();
        final digest = (await library!.reconcile()).single.sha256!;
        await expectLater(
          library!.deleteTranscribedWav(
            asset.sessionId,
            asset.relativePath,
            digest,
          ),
          throwsStateError,
        );
        final wav = File(p.join(root.path, asset.relativePath));
        final bytes = await wav.readAsBytes();
        if (replaceAudio) {
          bytes[bytes.length - 1] ^= 1;
          await wav.writeAsBytes(bytes);
        }
        expect(await MediaLibrary.wavDeletionsNeedRecovery(root), isTrue);
        expect((await MediaLibrary.inspectInventory(root)).segments, isEmpty);
        expect((await library!.recordingFiles()).files, isEmpty);
        await library!.close();
        library = await MediaLibrary.open(libraryRoot: root);

        expect(await MediaLibrary.wavDeletionsNeedRecovery(root), isFalse);
        if (replaceAudio) {
          expect(await wav.readAsBytes(), bytes);
          expect(
            (await library!.reconcile()).single.state,
            RecoveryState.corrupt,
          );
        } else {
          expect(await wav.exists(), isFalse);
          expect(await library!.reconcile(), isEmpty);
        }
      },
    );
  }

  test(
    'session deletion purges managed WAVs and retains shared audio and tombstone',
    () async {
      final first = spec('erased');
      final shared = spec('shared');
      library = await MediaLibrary.open(libraryRoot: root);
      for (final segment in [first, shared]) {
        final writer = await library!.begin(segment);
        await writer.write(Uint8List(320));
        await writer.finalize();
      }
      await library!.deleteSession(
        first.sessionId,
        keepAssets: {shared.identity},
      );
      await library!.close();
      library = await MediaLibrary.open(libraryRoot: root);
      expect(
        (await library!.reconcile()).single.spec.identity,
        shared.identity,
      );
      expect(File(p.join(root.path, first.relativePath)).existsSync(), isFalse);
      await expectLater(library!.begin(first), throwsStateError);
      await library!.deleteSession(first.sessionId);
      expect(await library!.reconcile(), isEmpty);
      expect(
        File(p.join(root.path, shared.relativePath)).existsSync(),
        isFalse,
      );
    },
  );

  test(
    'finalize/reopen preserves PCM hash, frame metadata, anchors and gaps',
    () async {
      library = await MediaLibrary.open(libraryRoot: root);
      final pcm = Uint8List.fromList(List.generate(320, (i) => i % 256));
      final anchors = [
        TimelineAnchor(
          frame: 0,
          clockId: 'device-monotonic',
          microseconds: 1234,
        ),
      ];
      final writer = await library!.begin(
        spec(
          'a',
          anchors: anchors,
          gaps: [MediaGap(beforeFrame: 80, reason: 'device disconnected')],
        ),
      );
      anchors.clear();
      await writer.write(pcm);
      final ready = await writer.finalize();
      expect(ready.frames, 160);
      expect(ready.sha256, hasLength(64));
      expect(
        await File(p.join(root.path, 'session/a.wav')).readAsBytes(),
        hasLength(364),
      );
      expect(
        (await File(
          p.join(root.path, 'session/a.wav'),
        ).readAsBytes()).sublist(44),
        pcm,
      );
      await library!.close();
      library = await MediaLibrary.open(libraryRoot: root);
      final reopened = (await library!.reconcile()).single;
      expect(reopened.state, RecoveryState.ready);
      expect(reopened.sha256, ready.sha256);
      expect(reopened.spec.anchors.single.microseconds, 1234);
      expect(reopened.spec.gaps.single.durationMicroseconds, isNull);
    },
  );

  test('stereo PCM16 frame count is per interleaved frame', () async {
    library = await MediaLibrary.open(libraryRoot: root);
    final writer = await library!.begin(spec('stereo', channels: 2));
    await writer.write(Uint8List(640));
    expect((await writer.finalize()).frames, 160);
    expect((await library!.reconcile()).single.state, RecoveryState.ready);
  });

  test(
    'finalize rejects truncated partial and never creates final WAV',
    () async {
      library = await MediaLibrary.open(libraryRoot: root);
      final writer = await library!.begin(spec('truncated'));
      await writer.write(Uint8List(320));
      final partial = File(p.join(root.path, 'session/truncated.wav.partial'));
      final external = await partial.open(mode: FileMode.append);
      try {
        await external.truncate(363);
      } finally {
        await external.close();
      }
      await expectLater(writer.finalize(), throwsA(isA<FormatException>()));
      expect(
        await File(p.join(root.path, 'session/truncated.wav')).exists(),
        isFalse,
      );
      expect(
        (await library!.reconcile()).single.state,
        RecoveryState.interrupted,
      );
    },
  );

  for (final boundary in [
    'pending',
    'header',
    'append',
    'validated',
    'sealed',
    'renamed',
    'ready',
  ]) {
    test('abrupt process exit at $boundary', () async {
      final process = await Process.run(crashWorker, [root.path, boundary]);
      expect(process.exitCode, 86, reason: '${process.stderr}');
      library = await MediaLibrary.open(libraryRoot: root);
      final entry = (await library!.reconcile()).single;
      expect(entry.state, switch (boundary) {
        'pending' => RecoveryState.missing,
        'renamed' => RecoveryState.recovered,
        'ready' => RecoveryState.ready,
        _ => RecoveryState.interrupted,
      });
    });
  }

  for (final boundary in MediaBoundary.values.where(
    (b) =>
        b != MediaBoundary.beforeAppend &&
        b != MediaBoundary.wavDeletionApproved,
  )) {
    test('restart after $boundary preserves and classifies files', () async {
      library = await MediaLibrary.open(
        libraryRoot: root,
        onBoundary: (b) {
          if (b == boundary) {
            throw FileSystemException('simulated interruption');
          }
        },
      );
      await expectLater(() async {
        final w = await library!.begin(spec('crash'));
        await w.write(Uint8List(320));
        await w.finalize();
      }(), throwsA(isA<FileSystemException>()));
      await library!.close();
      library = await MediaLibrary.open(libraryRoot: root);
      final entry = (await library!.reconcile()).single;
      expect(entry.state, switch (boundary) {
        MediaBoundary.pending => RecoveryState.missing,
        MediaBoundary.renamed => RecoveryState.recovered,
        MediaBoundary.ready => RecoveryState.ready,
        _ => RecoveryState.interrupted,
      });
      if (boundary == MediaBoundary.renamed) {
        expect((await library!.reconcile()).single.state, RecoveryState.ready);
      }
    });
  }

  test(
    'injected disk write failure preserves earlier completed asset',
    () async {
      var fail = false;
      library = await MediaLibrary.open(
        libraryRoot: root,
        onBoundary: (b) {
          if (fail && b == MediaBoundary.beforeAppend) {
            throw FileSystemException('injected disk full');
          }
        },
      );
      final good = await library!.begin(spec('good'));
      await good.write(Uint8List(320));
      final completed = await good.finalize();
      fail = true;
      final bad = await library!.begin(spec('bad'));
      await expectLater(
        bad.write(Uint8List(320)),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(bad.finalize(), throwsStateError);
      final entries = await library!.reconcile();
      expect(entries.first.state, RecoveryState.interrupted);
      expect(entries.last.sha256, completed.sha256);
      expect(entries.last.state, RecoveryState.ready);
      expect(
        await File(p.join(root.path, 'session/bad.wav.partial')).exists(),
        isTrue,
      );
    },
  );

  test(
    'duplicate identity and path reservations never overwrite media',
    () async {
      library = await MediaLibrary.open(libraryRoot: root);
      final w = await library!.begin(spec('a'));
      await w.write(Uint8List(320));
      final ready = await w.finalize();
      await expectLater(
        library!.begin(spec('a', path: 'other.wav')),
        throwsA(anything),
      );
      await expectLater(
        library!.begin(spec('b', path: 'session/a.wav')),
        throwsStateError,
      );
      expect((await library!.reconcile()).single.sha256, ready.sha256);
    },
  );

  for (final path in [
    '../a.wav',
    '/a.wav',
    r'C:\a.wav',
    r'a\b.wav',
    'C:a.wav',
    'a/../b.wav',
    'a//b.wav',
    '.agp-media.sqlite',
    'a.wav.partial',
    'CON.wav',
    'a./b.wav',
  ]) {
    test('reject unsafe path $path', () {
      expect(() => spec('a', path: path), throwsArgumentError);
    });
  }

  test('reject unsupported formats and out of bounds timeline', () {
    expect(
      () => PcmFormat(sampleRate: 16000, channels: 1, bits: 24),
      throwsArgumentError,
    );
    expect(
      () => PcmFormat(sampleRate: 16000, channels: 3),
      throwsArgumentError,
    );
    expect(() => PcmFormat(sampleRate: 0, channels: 1), throwsArgumentError);
    expect(
      () => spec(
        'a',
        anchors: [TimelineAnchor(frame: 161, clockId: 'x', microseconds: 0)],
      ),
      throwsArgumentError,
    );
  });

  for (final bytes in [3, 1024 * 1024 + 4, 644]) {
    test(
      'reject incomplete stereo frame or chunk/segment bound: $bytes',
      () async {
        library = await MediaLibrary.open(libraryRoot: root);
        final w = await library!.begin(spec('a', channels: 2));
        await expectLater(w.write(Uint8List(bytes)), throwsArgumentError);
        expect(
          (await library!.reconcile()).single.state,
          RecoveryState.interrupted,
        );
      },
    );
  }

  test('reject empty finalize and timeline beyond actual frames', () async {
    library = await MediaLibrary.open(libraryRoot: root);
    final empty = await library!.begin(spec('empty'));
    await expectLater(empty.finalize(), throwsStateError);
    final w = await library!.begin(
      spec('a', gaps: [MediaGap(beforeFrame: 100, reason: 'loss')]),
    );
    await w.write(Uint8List(2));
    await expectLater(w.finalize(), throwsStateError);
  });

  for (final corruption in ['header', 'frame', 'payload', 'missing']) {
    test('ready revalidation detects $corruption', () async {
      library = await MediaLibrary.open(libraryRoot: root);
      final w = await library!.begin(spec('a'));
      await w.write(Uint8List(320));
      await w.finalize();
      final file = File(p.join(root.path, 'session/a.wav'));
      final bytes = await file.readAsBytes();
      if (corruption == 'missing') {
        await file.delete(); // fixture mutation, no library deletion API
      } else if (corruption == 'frame') {
        await file.writeAsBytes(bytes.sublist(0, bytes.length - 1));
      } else {
        bytes[corruption == 'header' ? 0 : 44] = 255;
        await file.writeAsBytes(bytes);
      }
      expect(
        (await library!.reconcile()).single.state,
        corruption == 'missing' ? RecoveryState.missing : RecoveryState.corrupt,
      );
    });
  }

  test('one owner and no concurrent operations', () async {
    library = await MediaLibrary.open(libraryRoot: root);
    await expectLater(MediaLibrary.open(libraryRoot: root), throwsStateError);
    final begin = library!.begin(spec('a'));
    await expectLater(library!.begin(spec('b')), throwsStateError);
    final w = await begin;
    await expectLater(library!.reconcile(), throwsStateError);
    await w.abandon();
  });

  test('OS lock excludes a second process before metadata writes', () async {
    library = await MediaLibrary.open(libraryRoot: root);
    final process = await Process.run(crashWorker, [root.path, 'pending']);
    expect(process.exitCode, isNot(86));
    expect(process.exitCode, isNot(0));
    expect(process.stderr, contains('.agp-media.lock'));
    expect(await library!.reconcile(), isEmpty);
  });

  test('symlink escape rejected without writing outside library', () async {
    if (Platform.isWindows) return; // symlinks require developer mode/admin
    final outside = await Directory.systemTemp.createTemp('agp-outside-');
    try {
      await Link(p.join(root.path, 'escape')).create(outside.path);
      library = await MediaLibrary.open(libraryRoot: root);
      await expectLater(
        library!.begin(spec('a', path: 'escape/a.wav')),
        throwsStateError,
      );
      expect(await outside.list().isEmpty, isTrue);
    } finally {
      await outside.delete();
    }
  });
}
