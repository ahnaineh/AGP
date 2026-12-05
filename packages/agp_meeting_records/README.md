# agp_meeting_records

Manages revisioned meeting metadata in SQLite. `MeetingRecords` stores the organization of recordings, transcript segments, and speakers. `RecordingInterval`, `RecordingMembership`, and `MeetingSnapshot` describe the timeline and meeting state. Changes track revisions so callers can detect conflicting edits and refresh affected views.

```dart
import 'package:agp_meeting_records/agp_meeting_records.dart';

void main() {
  final records = MeetingRecords.open(':memory:');
  try {
    records.createMeeting('design-review');
    records.createRecording('recording-1', durationMs: 60 * 1000);
    print(records.readMembership('recording-1').intervals);
  } finally {
    records.close();
  }
}
```

From this directory, run `dart pub get --enforce-lockfile` and `dart test`. See the [desktop organizer guide](../../docs/design/subsystems/meeting-records/desktop-organizer.md) for user workflows.
