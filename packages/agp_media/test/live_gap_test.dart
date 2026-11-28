import 'dart:io';
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late MediaLibrary library;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('yari-live-gap-');
    library = await MediaLibrary.open(libraryRoot: root);
  });
  tearDown(() async {
    await library.close();
    await root.delete(recursive: true);
  });
  SegmentSpec spec() => SegmentSpec(
    sessionId: 'session',
    trackId: 'mic',
    epochId: 'initial',
    segmentId: 'part',
    relativePath: 'session/mic.wav',
    format: PcmFormat(sampleRate: 48000, channels: 2),
    startFrame: 10,
    maxFrames: 20,
  );
  TimelineAnchor anchor(int frame) =>
      TimelineAnchor(frame: frame, clockId: 'qpc', microseconds: 123456);

  test(
    'live gap survives finalization and reopen without adding samples',
    () async {
      final writer = await library.begin(spec());
      await writer.write(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]));
      await writer.markGap(
        MediaGap(beforeFrame: 12, reason: 'discontinuity'),
        anchor: anchor(12),
      );
      await writer.write(Uint8List.fromList([9, 10, 11, 12]));
      final saved = await writer.finalize();
      await library.close();
      library = await MediaLibrary.open(libraryRoot: root);
      final entry = (await library.reconcile()).single;
      expect(entry.sha256, saved.sha256);
      expect(entry.frames, 3);
      expect(entry.spec.gaps.single.beforeFrame, 12);
      expect(entry.spec.gaps.single.durationMicroseconds, isNull);
      expect(entry.spec.anchors.single.microseconds, 123456);
      expect(
        (await File('${root.path}/session/mic.wav').readAsBytes()).sublist(44),
        [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12],
      );
    },
  );

  test('a persisted gap survives an abandoned partial writer', () async {
    final writer = await library.begin(spec());
    await writer.write(Uint8List(8));
    await writer.markGap(
      MediaGap(beforeFrame: 12, reason: 'discontinuity'),
      anchor: anchor(12),
    );
    await writer.abandon();
    await library.close();
    library = await MediaLibrary.open(libraryRoot: root);
    final entry = (await library.reconcile()).single;
    expect(entry.state, RecoveryState.interrupted);
    expect(entry.isPlayable, isFalse);
    expect(entry.frames, isNull);
    expect(entry.spec.gaps.single.beforeFrame, 12);
  });

  test('future and duplicate markers cannot rewrite the timeline', () async {
    final writer = await library.begin(spec());
    await writer.write(Uint8List(8));
    await expectLater(
      writer.markGap(
        MediaGap(beforeFrame: 13, reason: 'gap'),
        anchor: anchor(13),
      ),
      throwsArgumentError,
    );
    await writer.markGap(
      MediaGap(beforeFrame: 12, reason: 'gap'),
      anchor: anchor(12),
    );
    await expectLater(
      writer.markGap(
        MediaGap(beforeFrame: 12, reason: 'gap'),
        anchor: anchor(12),
      ),
      throwsArgumentError,
    );
    final entry = await writer.finalize();
    expect(entry.spec.gaps, hasLength(1));
  });
}
