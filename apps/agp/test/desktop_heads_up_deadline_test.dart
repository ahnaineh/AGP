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

HeadsUpItem _deadlineItem(
  String text, {
  String? quote,
  DateTime? recordedAt,
  String epoch = 'initial',
  int offset = 0,
}) {
  final micros =
      (recordedAt ?? DateTime.utc(2026, 11, 30, 12)).microsecondsSinceEpoch;
  final meeting = 'capture-$micros-a';
  return (
    id: 'id',
    meetingId: meeting,
    editedTitle: null,
    dismissed: false,
    history: [
      (
        kind: HeadsUpKind.action,
        title: 'Submit the project',
        evidence: [
          (
            quote: quote ?? text,
            turn: (
              meetingId: meeting,
              track: 'microphone',
              epoch: epoch,
              connection: 1,
              speaker: 'Speaker 2',
              startMs: offset,
              endMs: offset + 2000,
              text: text,
            ),
          ),
        ],
      ),
    ],
  );
}

void main() {
  test('a clipped citation uses the spoken time zone', () {
    const quote = 'Submit on Wednesday at 5 PM';
    final fields = headsUpCalendarFields(
      _deadlineItem('$quote Pacific time.', quote: quote),
      deadlineTimezone: 'Asia/Beirut',
    );
    expect(fields.start, '2026-12-02T17:00-08:00');
    expect(fields.end, '2026-12-02T17:15-08:00');
    expect(fields.timezone, 'America/Los_Angeles');
  });

  test(
    'a summer recording retains daylight offsets beyond the 10-year data',
    () {
      final fields = headsUpCalendarFields(
        _deadlineItem(
          'Submit on Thursday at noon Pacific time.',
          recordedAt: DateTime.utc(2032, 6, 28, 18),
        ),
      );
      expect(fields.start, '2032-07-01T12:00-07:00');
    },
  );

  test('a later correction in the cited turn supersedes the clipped date', () {
    const quote = 'Submit on Wednesday at 5 PM.';
    final fields = headsUpCalendarFields(
      _deadlineItem(
        '$quote Correction, make that Friday at noon.',
        quote: quote,
      ),
      deadlineTimezone: 'Asia/Beirut',
    );
    expect(fields.start, '2026-12-04T12:00+02:00');
    expect(fields.end, '2026-12-04T12:15+02:00');
  });

  test('a correction retains the spoken zone unless it replaces it', () {
    const quote = 'Submit on Wednesday at 5 PM';
    const turn = '$quote Pacific time. Correction, make that Friday at noon';
    final inherited = headsUpCalendarFields(
      _deadlineItem('$turn.', quote: quote),
    );
    expect(inherited.start, '2026-12-04T12:00-08:00');
    final replaced = headsUpCalendarFields(
      _deadlineItem('$turn UTC.', quote: quote),
    );
    expect(replaced.start, '2026-12-04T12:00+00:00');
  });

  test(
    'a clipped citation with an ambiguous qualifier or correction stays blank',
    () {
      const quote = 'Submit on Wednesday at 5 PM';
      for (final turn in [
        '$quote CST.',
        '$quote. Correction, make that Friday.',
        '$quote. Send the invoice on Friday at noon.',
      ]) {
        final fields = headsUpCalendarFields(
          _deadlineItem(turn, quote: quote),
          deadlineTimezone: 'Asia/Beirut',
        );
        expect(fields.start, isEmpty, reason: turn);
        expect(fields.end, isEmpty, reason: turn);
      }
    },
  );

  test('a resumed turn without a wall-clock anchor stays blank', () {
    final item = _deadlineItem(
      'Submit on Monday at 5 PM.',
      recordedAt: DateTime.utc(2026, 11, 29, 21, 59),
      epoch: 'resume-000000000001',
      offset: 20000,
    );
    final fields = headsUpCalendarFields(item, deadlineTimezone: 'Asia/Beirut');
    expect(fields.start, isEmpty);
    expect(fields.end, isEmpty);
  });

  test(
    'the resumed route wall clock selects the weekday after reopen',
    () async {
      const text = 'Submit on Sunday at 5 PM.';
      final item = _deadlineItem(
        text,
        recordedAt: DateTime.utc(2026, 11, 29, 21, 59),
        epoch: 'resume-000000000001',
        offset: 20000,
      );
      final evidence = item.history.last.evidence.single;
      final workspace = Directory.systemTemp.createTempSync('calendar-anchor-');
      addTearDown(() => workspace.deleteSync(recursive: true));
      final chat = SessionProvider(
        LiveProvider.openai,
        'gpt-6.1-terra',
        'synthetic',
      );
      final model = MockClient(
        (request) async => replyToHeadsUp(
          request,
          script: [...headsUpScript.take(3), (text: text, speaker: 2)],
        ),
      );
      addTearDown(model.close);
      final detector = DesktopHeadsUp(
        workspace,
        connection: () => chat,
        client: model,
      );
      try {
        detector.setEnabled(true);
        detector.acceptFinalizedTurns([
          evidence.turn,
        ], frameZeroAt: DateTime.utc(2026, 11, 29, 22, 4));
        await detector.drain();
      } finally {
        detector.dispose();
      }
      final reopened = DesktopHeadsUp(workspace, connection: () => null);
      addTearDown(reopened.dispose);
      final saved = reopened.items(item.meetingId).single;
      expect(
        reopened.turnWallTime(saved.history.last.evidence.single.turn),
        DateTime.utc(2026, 11, 29, 22, 4, 20),
      );
      final fields = headsUpCalendarFields(
        saved,
        deadlineTimezone: 'Asia/Beirut',
        turnWallTime: reopened.turnWallTime,
      );
      expect(fields.start, '2026-12-06T17:00+02:00');
      expect(fields.end, '2026-12-06T17:15+02:00');
      reopened.deleteMeeting(item.meetingId);
      expect(reopened.turnWallTime(evidence.turn), isNull);
    },
  );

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
