import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_notes.dart';
import 'package:agp_media/agp_media.dart';
import 'package:path/path.dart' as p;

// Add one saved recording to the isolated synthetic desktop replay workspace.
Future<void> main(List<String> args) async {
  final workspace = Directory(args.single);
  final start = DateTime.utc(2030, 5, 1, 12);
  final id = 'capture-${start.microsecondsSinceEpoch}-deadbeef';
  final notes = DesktopNotes.open(workspace);
  try {
    if (notes.captures.isNotEmpty) {
      throw StateError('The replay workspace already has a recording.');
    }
    final media = await MediaLibrary.open(
      libraryRoot: Directory(p.join(workspace.path, 'media')),
    );
    try {
      final spec = SegmentSpec(
        sessionId: id,
        trackId: 'microphone',
        epochId: 'initial',
        segmentId: 'sample',
        relativePath: '$id/microphone/sample.wav',
        format: PcmFormat(sampleRate: 48000, channels: 1),
        startFrame: 0,
        maxFrames: 48000,
      );
      await media.beginTrack(spec);
      final wav = await media.begin(spec);
      await wav.write(Uint8List(48000 * 2));
      await wav.finalize();
      await media.endTrack(spec);
    } finally {
      await media.close();
    }
    notes.startCapture(id, start);
    notes.finishEpoch(id, 'initial', {'microphone': 48000});
    notes.addUser(id, 'fixture-recording-note', 'Synthetic note to delete.');
    notes.endCapture(id, 1, 1000, interrupted: false);
  } finally {
    notes.close();
  }
}
