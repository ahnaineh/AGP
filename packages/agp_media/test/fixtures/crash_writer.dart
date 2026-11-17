import 'dart:io';
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';

// Deliberately bypass finally/close to exercise process-crash recovery.
Future<void> main(List<String> args) async {
  final library = await MediaLibrary.open(
    libraryRoot: Directory(args[0]),
    onBoundary: (boundary) {
      if (boundary.name == args[1]) exit(86);
    },
  );
  final writer = await library.begin(
    SegmentSpec(
      sessionId: 'session',
      trackId: 'mic',
      epochId: 'epoch',
      segmentId: 'crashed',
      relativePath: 'crashed.wav',
      format: PcmFormat(sampleRate: 16000, channels: 1),
      startFrame: 0,
      maxFrames: 160,
    ),
  );
  await writer.write(Uint8List(320));
  await writer.finalize();
  await library.close();
}
