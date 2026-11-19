import 'dart:io';

import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:agp_media/agp_media.dart';

Future<void> main(List<String> args) async {
  final capture = LinuxCapture(remote: args[0], runtimeDirectory: args[1]);
  final mic = (await capture.discover()).targets.singleWhere(
    (target) => target.kind == CaptureTargetKind.microphone,
  );
  var ready = 0;
  final library = await MediaLibrary.open(
    libraryRoot: Directory(args[2]),
    onBoundary: (boundary) {
      if (boundary == MediaBoundary.ready) ready++;
      // SIGKILL skips both recording cleanup and the track's terminal update.
      if ((args[3] == 'renamed' &&
              ready == 2 &&
              boundary == MediaBoundary.renamed) ||
          (args[3] == 'ready' &&
              ready == 3 &&
              boundary == MediaBoundary.ready) ||
          (args[3] == 'append' &&
              ready == 3 &&
              boundary == MediaBoundary.append)) {
        Process.killPid(pid, ProcessSignal.sigkill);
      }
    },
  );
  final recording = await capture.startRolling(
    library: library,
    target: mic,
    sessionId: 'crash',
    trackId: 'microphone',
    format: PcmFormat(sampleRate: 48000, channels: 1),
    segmentFrames: 8009,
  );
  final result = await recording.completed;
  throw StateError('Recording ended before fault injection: ${result.issue}');
}
