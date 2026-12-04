// Copy this file into packages/agp_memory/bin at the writer commit listed
// in the fixture, then run it there with a path to a new SQLite file.
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';

Future<void> main(List<String> args) async {
  final file = File(args.single);
  if (file.existsSync()) throw StateError('The archive must be new');
  final time = DateTime.utc(2026, 11, 1, 10);
  final store = MemoryStore.open(file, clock: () => time);
  try {
    await store.putMeeting(
      Meeting(
        id: 'migration-meeting',
        title: 'Observatory planning',
        startedAt: time,
        timezone: 'UTC',
      ),
    );
    for (final (revision, content) in [
      (1, '🔭 Reserve the observatory for Monday.'),
      (2, '🔭 Reserve the observatory for Thursday.'),
    ]) {
      await store.ingest(
        SourceInput(
          sourceId: 'migration-transcript',
          eventId: 'migration-transcript-$revision',
          revision: revision,
          kind: SourceKind.transcript,
          content: content,
          recordedAt: time,
          ingestedAt: time,
          finalized: true,
          meetingId: 'migration-meeting',
          speakerLabel: 'Maya',
          startMs: 4500,
          endMs: 8700,
          reason: revision == 2 ? 'Correct the day' : null,
        ),
      );
    }
  } finally {
    await store.close();
  }
}
