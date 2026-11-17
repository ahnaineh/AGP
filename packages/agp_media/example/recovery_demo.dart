import 'dart:io';
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';

/// Generated silence only. Keeps every generated file for inspection.
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: dart run example/recovery_demo.dart <new-library-root>',
    );
    exitCode = 64;
    return;
  }
  final root = Directory(args.single);
  var library = await MediaLibrary.open(
    libraryRoot: root,
    onBoundary: (b) {
      if (b == MediaBoundary.renamed) {
        throw FileSystemException('simulated crash after rename');
      }
    },
  );
  SegmentSpec spec(String id) => SegmentSpec(
    sessionId: 'demo',
    trackId: 'mic',
    epochId: 'epoch1',
    segmentId: id,
    relativePath: '$id.wav',
    format: PcmFormat(sampleRate: 16000, channels: 1),
    startFrame: 0,
    maxFrames: 160,
  );
  try {
    final w = await library.begin(spec('renamed'));
    await w.write(Uint8List(320));
    try {
      await w.finalize();
    } on FileSystemException {
      /* restart below */
    }
    final interrupted = await library.begin(spec('partial'));
    await interrupted.write(Uint8List(160));
    await interrupted.abandon();
  } finally {
    await library.close();
  }
  library = await MediaLibrary.open(libraryRoot: root);
  try {
    for (final entry in await library.reconcile()) {
      stdout.writeln(
        '${entry.spec.segmentId}: ${entry.state.name}, frames=${entry.frames}, sha256=${entry.sha256}',
      );
    }
    for (final entry in await library.reconcile()) {
      stdout.writeln(
        'second pass ${entry.spec.segmentId}: ${entry.state.name}',
      );
    }
  } finally {
    await library.close();
  }
}
