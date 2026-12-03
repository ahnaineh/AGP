import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_meeting_picker.dart';
import 'package:agp/desktop_notes_dialog.dart';
import 'package:agp_memory/agp_memory.dart' show Meeting;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('recording titles and times show local time', (tester) async {
    final startedAt = DateTime.utc(2026, 12, 3, 23, 30);
    final meeting = recordingMeeting(
      'capture-${startedAt.microsecondsSinceEpoch}-a1',
      startedAt,
    );
    // The stored title and start stay UTC.
    expect(meeting.title, 'Recording • 2026-12-03T23:30:00.000Z');
    expect(meeting.startedAt.isUtc, isTrue);

    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final local = startedAt.toLocal();
    final labels = MaterialLocalizations.of(context);
    final time = labels.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    expect(
      meetingDisplayTitle(context, meeting),
      'Recording · ${labels.formatShortMonthDay(local)}, $time',
    );
    // A title the user wrote is shown as written.
    final named = Meeting(
      id: meeting.id,
      title: 'Recording • Budget review',
      startedAt: startedAt,
      timezone: 'UTC',
    );
    expect(meetingDisplayTitle(context, named), 'Recording • Budget review');
    expect(
      formatRecordingTime(context, startedAt),
      '${labels.formatMediumDate(local)}, $time',
    );
  });
}
