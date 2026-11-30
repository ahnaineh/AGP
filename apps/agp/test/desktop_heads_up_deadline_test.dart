import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/desktop_heads_up_dialog.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'support/heads_up_fixture.dart';

void main() {
  testWidgets(
    'spoken deadline shows its source and prefills a reviewed event',
    (tester) async {
      const quote = 'We need to submit the final project on Wednesday at 5 PM.';
      const title = 'Submit final project';
      const offset = 872000;
      final monday = DateTime.utc(2026, 11, 30, 10);
      final meeting = 'capture-${monday.microsecondsSinceEpoch}-a';
      final workspace = Directory.systemTemp.createTempSync('calendar-probe-');
      addTearDown(() => workspace.deleteSync(recursive: true));
      final chat = SessionProvider(
        LiveProvider.openai,
        'gpt-6.1-terra',
        'synthetic',
      );
      final detector = DesktopHeadsUp(
        workspace,
        connection: () => chat,
        client: MockClient(
          (request) async => replyToHeadsUp(
            request,
            script: [...headsUpScript.take(3), (text: quote, speaker: 2)],
            titles: const {3: title},
          ),
        ),
      );
      addTearDown(detector.dispose);
      await tester.runAsync(() async {
        detector.setEnabled(true);
        detector.setDeadlineTimezone('Asia/Beirut');
        detector.acceptFinalizedTurns([
          (
            meetingId: meeting,
            track: 'microphone',
            epoch: 'initial',
            connection: 1,
            speaker: 'Speaker 2',
            startMs: offset,
            endMs: offset + 900,
            text: quote,
          ),
        ]);
        await detector.drain();
      });
      final item = detector.items(meeting).single;
      expect(item.history.last.title, title);
      expect(item.history.last.evidence.single.quote, quote);
      expect(item.history.last.evidence.single.turn.startMs, offset);
      final fields = headsUpCalendarFields(item);
      expect(fields.start, isEmpty);
      expect(fields.end, isEmpty);
      expect(fields.timezone, isEmpty);
      expect(detector.count(meeting), 1);
      final sent = <HeadsUpCalendarDraft>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showHeadsUp(
                  context,
                  detector,
                  meetingId: meeting,
                  onCalendarDraft: (draft) async => sent.add(draft),
                ),
                child: const Text('Open review'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open review'));
      await tester.pumpAndSettle();
      expect(find.textContaining('December 2'), findsOneWidget);
      expect(find.textContaining('14:32'), findsOneWidget);
      expect(find.text('“$quote”'), findsOneWidget);
      final approve = find.text('Approve event');
      await tester.ensureVisible(approve);
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.text('2026-12-02T17:00+02:00'), findsOneWidget);
      expect(find.text('2026-12-02T17:15+02:00'), findsOneWidget);
      await tester.tap(find.text('Open in calendar review'));
      await tester.pumpAndSettle();
      expect(sent.single.start, '2026-12-02T17:00+02:00');
      expect(sent.single.timezone, 'Asia/Beirut');
    },
  );

  test('ambiguous, tentative and conflicting timings require manual input', () {
    String resolve(List<String> quotes, {DateTime? recorded}) {
      final micros =
          (recorded ?? DateTime.utc(2026, 11, 30)).microsecondsSinceEpoch;
      final meeting = 'capture-$micros-a';
      return headsUpCalendarFields((
        id: 'id',
        meetingId: meeting,
        editedTitle: null,
        dismissed: false,
        history: [
          (
            kind: HeadsUpKind.action,
            title: 'Submit',
            evidence: [
              for (final quote in quotes)
                (
                  quote: quote,
                  turn: (
                    meetingId: meeting,
                    track: 'microphone',
                    epoch: 'initial',
                    connection: 1,
                    speaker: 'Speaker 2',
                    startMs: 0,
                    endMs: 2000,
                    text: quote,
                  ),
                ),
            ],
          ),
        ],
      ), deadlineTimezone: 'America/New_York').start;
    }

    expect(resolve(['We might submit on Wednesday at 5 PM.']), isEmpty);
    expect(
      resolve(['We need to submit on Wednesday at 5 PM or Thursday at 5 PM.']),
      isEmpty,
    );
    expect(
      resolve(['Submit on Wednesday at 5 PM.', 'Submit on Thursday at 5 PM.']),
      isEmpty,
    );
    expect(
      resolve([
        'Submit on Wednesday at 5 PM.',
      ], recorded: DateTime.utc(2026, 12, 2, 10)),
      isEmpty,
    );
    expect(
      resolve([
        'Submit on Sunday at 1:30 AM.',
      ], recorded: DateTime.utc(2026, 10, 30, 12)),
      isEmpty,
    );
    expect(
      resolve([
        'Submit on Sunday at 2:30 AM.',
      ], recorded: DateTime.utc(2026, 3, 6, 12)),
      isEmpty,
    );
  });
}
