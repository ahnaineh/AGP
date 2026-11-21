import 'package:agp_chat/agp_chat.dart';

import 'desktop_notes.dart';

/// The recording outbox and chat writer are independent. A crash between
/// append and acknowledgment replays the same canonical activity ID.
Future<void> flushRecordingTimeline(
  DesktopNotes notes,
  ChatStore chat,
  WriterToken writer,
  String branch,
) async {
  for (final item in notes.pendingEvents()) {
    await chat.recordMeetingActivity(
      writer,
      branchId: branch,
      activity: MeetingActivity(
        eventId: '${item.meetingId}-${item.phase}',
        meetingId: item.meetingId,
        kind: switch (item.phase) {
          'started' => MeetingActivityKind.recordingStarted,
          'ended' => MeetingActivityKind.recordingEnded,
          'recap' => MeetingActivityKind.recordingRecap,
          _ => throw StateError('Unknown recording event'),
        },
        occurredAt: DateTime.parse(item.occurredAt),
        recordingText: item.text,
      ),
    );
    notes.acknowledge(item.sequence);
  }
}
