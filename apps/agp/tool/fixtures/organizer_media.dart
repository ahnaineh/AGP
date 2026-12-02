import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';
import 'package:agp_meeting_records/agp_meeting_records.dart';
import 'package:path/path.dart' as p;

const captureSession = 'capture-1795080000000000-abc123';
const captureId = 'capture/$captureSession';
const singleFileSession = 'capture-1795070000000000-def456';
const singleFileId = '$singleFileSession/microphone/initial/audio';
const oldChunkId = '$captureSession/microphone/initial/part-2';
const chunkFrames = 48000 * 30;

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Pass a fresh workspace path.');
  await seedOrganizerWorkspace(Directory(args.single));
}

Future<void> seedOrganizerWorkspace(Directory workspace) async {
  await workspace.create(recursive: true);
  final library = await MediaLibrary.open(
    libraryRoot: Directory(p.join(workspace.path, 'media')),
  );
  try {
    await _save(library, _singleFileSpec(), 48000);

    final mic = _part('microphone', 1, 1);
    await library.beginTrack(mic);
    await _save(library, mic, chunkFrames);
    await _save(library, _part('microphone', 2, 1), chunkFrames);
    await _save(library, _part('microphone', 3, 1), 12000);
    await library.endTrack(mic);

    final playback = _part('playbackStream', 1, 2);
    await library.beginTrack(playback);
    await _save(library, playback, chunkFrames);
    final partial = await library.begin(_part('playbackStream', 2, 2));
    await partial.write(Uint8List(48000 * 4));
    // Pending file and unclosed track reservation are what survive process death.
    await partial.abandon();
  } finally {
    await library.close();
  }

  final store = MeetingRecords.open(
    p.join(workspace.path, 'meeting-records-v1.sqlite'),
  );
  try {
    store.createMeeting('Archive review');
    for (final (id, duration) in [(singleFileId, 1000), (oldChunkId, 30000)]) {
      store.createRecording(id, durationMs: duration);
      store.replaceMemberships([
        RecordingMembership(
          recordingId: id,
          revision: 0,
          intervals: [
            (
              meetingId: 'Archive review',
              interval: RecordingInterval(100, 400),
            ),
          ],
        ),
      ]);
      store.createTrack(recordingId: id, trackId: 'b', label: 'Speaker B');
      store.setTrackPerson(
        meetingId: 'Archive review',
        recordingId: id,
        trackId: 'b',
        expectedRevision: store.readTrack(id, 'b').revision,
        personId: 'Alex',
      );
      final revision = store.saveSegment(
        recordingId: id,
        segmentId: 'saved-span',
        expectedRevision: 0,
        interval: RecordingInterval(150, 300),
        text: 'Saved speaker correction',
        trackId: null,
      );
      store.saveSegment(
        recordingId: id,
        segmentId: 'saved-span',
        expectedRevision: revision,
        interval: RecordingInterval(150, 300),
        text: 'Saved speaker correction',
        trackId: 'b',
      );
    }
  } finally {
    store.close();
  }
}

SegmentSpec _part(String track, int number, int channels) => SegmentSpec(
  sessionId: captureSession,
  trackId: track,
  epochId: 'initial',
  segmentId: 'part-$number',
  relativePath: '$captureSession/$track/part-$number.wav',
  format: PcmFormat(sampleRate: 48000, channels: channels),
  startFrame: (number - 1) * chunkFrames,
  maxFrames: chunkFrames,
);

SegmentSpec _singleFileSpec() => SegmentSpec(
  sessionId: singleFileSession,
  trackId: 'microphone',
  epochId: 'initial',
  segmentId: 'audio',
  relativePath: '$singleFileSession/microphone.wav',
  format: PcmFormat(sampleRate: 48000, channels: 1),
  startFrame: 0,
  maxFrames: 16000000,
);

Future<void> _save(MediaLibrary library, SegmentSpec spec, int frames) async {
  final writer = await library.begin(spec);
  const chunk = 48000;
  for (var written = 0; written < frames; written += chunk) {
    final count = math.min(chunk, frames - written);
    await writer.write(Uint8List(count * spec.format.bytesPerFrame));
  }
  await writer.finalize();
}
