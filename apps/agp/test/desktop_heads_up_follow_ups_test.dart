import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Monday 30 November 2026, 12:00 in Beirut, and one week later.
final _earlier =
    'capture-${DateTime.utc(2026, 11, 30, 10).microsecondsSinceEpoch}-a';
final _later =
    'capture-${DateTime.utc(2026, 12, 7, 10).microsecondsSinceEpoch}-b';

FinalizedSpeechTurn _turn(
  String meeting,
  String text,
  int i, {
  String track = 'microphone',
  String speaker = 'Speaker 1',
}) => (
  meetingId: meeting,
  track: track,
  epoch: 'initial',
  connection: 1,
  speaker: speaker,
  startMs: i * 5000,
  endMs: i * 5000 + 4000,
  text: text,
);

http.Response _reply(Object payload) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'model': 'gpt-6.1-terra',
      'status': 'completed',
      'output': [
        {
          'type': 'message',
          'role': 'assistant',
          'status': 'completed',
          'content': [
            {'type': 'output_text', 'text': jsonEncode(payload)},
          ],
        },
      ],
    }),
  ),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// A scripted Heads Up model. Live checks answer from [detect] (turn text →
/// kind and title); each follow-up request type has its own reply.
class _Model {
  _Model(this.detect);

  final Map<String, (String, String)> detect;
  Object Function(Map<String, dynamic> input)? pastConflict;
  Object Function(Map<String, dynamic> input)? wrapUp;
  Object Function(Map<String, dynamic> input)? slack;
  final requests = <String>[];

  late final http.Client client = MockClient((request) async {
    final wire = jsonDecode(request.body) as Map;
    final input = jsonDecode(
      (wire['input'] as List).last['content'] as String,
    ) as Map<String, dynamic>;
    if (input.containsKey('new_turns')) {
      requests.add('detect');
      final turns = input['turns'] as List;
      return _reply({
        'items': [
          for (final id in input['new_turns'] as List)
            if (detect[turns.singleWhere((t) => t['id'] == id)['text']] case (
              final kind,
              final title,
            ))
              {
                'kind': kind,
                'item': null,
                'title': title,
                'sources': [
                  {
                    'turn': id,
                    'quote': turns.singleWhere((t) => t['id'] == id)['text'],
                  },
                ],
                'args': null,
              },
        ],
      });
    }
    if (input.containsKey('new_decision')) {
      requests.add('past');
      return _reply(pastConflict!(input));
    }
    if (input.containsKey('actions')) {
      requests.add('wrap');
      return _reply(wrapUp!(input));
    }
    if (input.containsKey('facts')) {
      requests.add('slack');
      return _reply(slack!(input));
    }
    throw StateError('Unexpected request: $input');
  });
}

class _Calendar implements HeadsUpCalendar {
  @override
  bool connected = true;
  final scheduled = <HeadsUpCalendarEvent>[];
  int reads = 0;

  @override
  Future<List<HeadsUpCalendarEvent>> events(
    DateTime from,
    DateTime until,
  ) async {
    reads++;
    return [
      for (final event in scheduled)
        if (event.start.isBefore(until) && event.end.isAfter(from)) event,
    ];
  }
}

HeadsUpCalendarEvent _event(
  String title,
  DateTime start,
  DateTime end, {
  List<String> attendees = const [],
}) => (
  id: 'event-${title.hashCode}',
  title: title,
  start: start,
  end: end,
  attendees: attendees,
  link: Uri.parse('https://calendar.google.com/calendar/event?eid=abc'),
);

void main() {
  late Directory workspace;
  final chat = SessionProvider(
    LiveProvider.openai,
    'gpt-6.1-terra',
    'synthetic',
  );
  setUp(() => workspace = Directory.systemTemp.createTempSync('heads-up-fu-'));
  tearDown(() => workspace.deleteSync(recursive: true));

  DesktopHeadsUp open(
    _Model model, {
    HeadsUpCalendar? calendar,
    DateTime Function()? clock,
    List<String>? notified,
    bool connected = true,
  }) {
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => connected ? chat : null,
      client: model.client,
      calendar: calendar,
      clock: clock,
      interval: Duration.zero,
      notify: notified == null
          ? null
          : (title, body) async => notified.add('$title: $body'),
    );
    addTearDown(detector.dispose);
    detector
      ..setEnabled(true)
      ..setTimeZone('Asia/Beirut');
    return detector;
  }

  Future<void> say(DesktopHeadsUp detector, FinalizedSpeechTurn turn) async {
    detector.acceptFinalizedTurns([turn]);
    await detector.drain();
  }

  HeadsUpItem only(DesktopHeadsUp detector, String meeting, HeadsUpKind kind) =>
      detector
          .items(meeting)
          .singleWhere((item) => item.history.last.kind == kind);

  group('conflict across meetings', () {
    const friday = 'We agreed to launch the beta on Friday.';
    const monday = 'Final call: we launch the beta on Monday instead.';
    const coffee = 'We agreed to order more coffee.';
    final model = _Model({
      friday: ('agreed', 'Launch the beta on Friday'),
      monday: ('agreed', 'Launch the beta on Monday'),
      coffee: ('agreed', 'Order more coffee'),
    });

    test('a confirmed contradiction shows both quotes and meetings', () async {
      final asked = <Map<String, dynamic>>[];
      model.pastConflict = (input) {
        asked.add(input);
        return {
          'results': [
            {
              'earlier': 0,
              'contradicts': true,
              'title': 'Beta launch: Friday or Monday',
            },
          ],
        };
      };
      final detector = open(model);
      await say(detector, _turn(_earlier, friday, 0));
      // Nothing earlier to compare with, so no extra request.
      expect(model.requests, ['detect']);
      await say(detector, _turn(_later, coffee, 0));
      // "Order more coffee" shares no topic with the beta launch.
      expect(model.requests, ['detect', 'detect']);
      await say(detector, _turn(_later, monday, 1));
      expect(model.requests.last, 'past');
      expect(asked.single['earlier_decisions'], hasLength(1));

      final conflict = only(detector, _later, HeadsUpKind.pastConflict);
      expect(headsUpTitle(conflict), 'Beta launch: Friday or Monday');
      expect(
        conflict.history.last.evidence.map((e) => (e.turn.meetingId, e.quote)),
        [(_later, monday), (_earlier, friday)],
      );
      expect(headsUpFacts(conflict)!['earlier_meeting'], _earlier);
      // Earlier meetings get nothing new.
      expect(detector.items(_earlier).map((item) => item.history.last.kind), [
        HeadsUpKind.agreed,
      ]);
    });

    test('a rejected candidate adds nothing and is not asked again', () async {
      final model = _Model({
        friday: ('agreed', 'Launch the beta on Friday'),
        monday: ('agreed', 'Launch the beta on Monday'),
      });
      model.pastConflict = (_) => {
        'results': [
          {'earlier': 0, 'contradicts': false, 'title': ''},
          // An out-of-range index is ignored too.
          {'earlier': 4, 'contradicts': true, 'title': 'Invented'},
        ],
      };
      final detector = open(model);
      await say(detector, _turn(_earlier, friday, 0));
      await say(detector, _turn(_later, monday, 0));
      expect(detector.items(_later).map((item) => item.history.last.kind), [
        HeadsUpKind.agreed,
      ]);
      // The live detector never sees follow-up kinds in its schema or items.
      expect(model.requests.where((r) => r == 'past'), hasLength(1));
    });
  });

  group('calendar clash', () {
    const review =
        'Agreed: review on December 2, 2030 from 2 pm to 2:30 pm UTC.';
    final model = _Model({review: ('agreed', 'Design review')});

    test('an agreed time that overlaps an event is flagged once', () async {
      final calendar = _Calendar()
        ..scheduled.add(
          _event(
            'Budget call',
            DateTime.utc(2030, 12, 2, 14, 15),
            DateTime.utc(2030, 12, 2, 15),
          ),
        );
      final detector = open(model, calendar: calendar);
      await say(detector, _turn(_earlier, review, 0));
      final clash = only(detector, _earlier, HeadsUpKind.clash);
      expect(headsUpTitle(clash), 'Clashes with “Budget call”');
      expect(headsUpFacts(clash)!['event_title'], 'Budget call');
      expect(clash.history.last.evidence.single.quote, review);
      expect(calendar.reads, 1);
    });

    test('free time and a disconnected calendar are silent', () async {
      final free = _Calendar()
        ..scheduled.add(
          _event(
            'Lunch',
            DateTime.utc(2030, 12, 2, 12),
            DateTime.utc(2030, 12, 2, 13),
          ),
        );
      final detector = open(model, calendar: free);
      await say(detector, _turn(_earlier, review, 0));
      expect(detector.items(_earlier), hasLength(1));

      final off = _Calendar()..connected = false;
      final other = DesktopHeadsUp(
        Directory.systemTemp.createTempSync('heads-up-off-'),
        connection: () => chat,
        client: model.client,
        calendar: off,
        interval: Duration.zero,
      )..setEnabled(true);
      addTearDown(other.dispose);
      await say(other, _turn(_earlier, review, 0));
      expect(off.reads, 0);
      expect(other.items(_earlier), hasLength(1));
    });
  });

  group('deadline nudges', () {
    const commit = "I'll send the agenda to Sam by Friday.";
    _Model scripted() =>
        _Model({commit: ('action', 'Send the agenda')})
          ..wrapUp = (input) => {
            'deadlines': [
              {'action': 0, 'owner': 'Ali', 'due': '2026-12-04'},
            ],
            'questions': <Object?>[],
          };

    test('fires the day before and when overdue, once per stage', () async {
      final model = scripted();
      var now = DateTime.utc(2026, 12, 1, 8);
      final notified = <String>[];
      final detector = open(model, clock: () => now, notified: notified);
      await say(detector, _turn(_earlier, commit, 0));
      await detector.finishMeeting(_earlier);
      final deadline = only(detector, _earlier, HeadsUpKind.deadline);
      expect(headsUpFacts(deadline), containsPair('owner', 'Ali'));
      expect(headsUpFacts(deadline), containsPair('due', '2026-12-04'));
      // The user said "I'll" on the microphone.
      expect(headsUpFacts(deadline), containsPair('yours', true));

      Future<List<String>> pass(DateTime at) async {
        now = at;
        final before = detector.reminders.length;
        await detector.checkReminders();
        return [
          for (final r in detector.reminders.skip(before)) r.reason.label,
        ];
      }

      expect(await pass(DateTime.utc(2026, 12, 2, 12)), isEmpty);
      // 09:00 Beirut on Thursday is 07:00 UTC.
      expect(await pass(DateTime.utc(2026, 12, 3, 7)), ['Due tomorrow']);
      expect(await pass(DateTime.utc(2026, 12, 3, 15)), isEmpty);
      // Friday ends at 22:00 UTC in Beirut.
      expect(await pass(DateTime.utc(2026, 12, 4, 21, 59)), isEmpty);
      expect(await pass(DateTime.utc(2026, 12, 4, 22)), ['Overdue']);
      expect(await pass(DateTime.utc(2026, 12, 6)), isEmpty);
      expect(notified, [
        'Due tomorrow: Send the agenda · Yours',
        'Overdue: Send the agenda · Yours',
      ]);

      // Stages are remembered across restarts.
      final reopened = DesktopHeadsUp(
        workspace,
        connection: () => chat,
        clock: () => DateTime.utc(2026, 12, 8),
      );
      addTearDown(reopened.dispose);
      await reopened.checkReminders();
      expect(reopened.reminders, isEmpty);
    });

    test('first seen overdue nudges once, and done stops it', () async {
      final model = scripted();
      var now = DateTime.utc(2026, 12, 10);
      final detector = open(model, clock: () => now);
      await say(detector, _turn(_earlier, commit, 0));
      await detector.finishMeeting(_earlier);
      await detector.checkReminders();
      expect(detector.reminders.map((r) => r.reason), [
        HeadsUpResurface.overdue,
      ]);
      final deadline = only(detector, _earlier, HeadsUpKind.deadline);
      expect(detector.nudged(deadline), {
        HeadsUpResurface.dueSoon,
        HeadsUpResurface.overdue,
      });
      detector.markDone(deadline, true);
      now = now.add(const Duration(days: 1));
      await detector.checkReminders();
      expect(detector.reminders, hasLength(1));
    });

    test('an action without an owner or date gets no deadline', () async {
      final model = _Model({commit: ('action', 'Send the agenda')})
        ..wrapUp = (_) => {
          'deadlines': [
            {'action': 0, 'owner': '', 'due': '2026-12-04'},
            {'action': 0, 'owner': 'Ali', 'due': '2026-02-31'},
          ],
          'questions': <Object?>[],
        };
      final detector = open(model);
      await say(detector, _turn(_earlier, commit, 0));
      await detector.finishMeeting(_earlier);
      expect(detector.items(_earlier).map((item) => item.history.last.kind), [
        HeadsUpKind.action,
      ]);
      // The meeting is wrapped up once.
      await detector.finishMeeting(_earlier);
      expect(model.requests.where((r) => r == 'wrap'), hasLength(1));
    });
  });

  test('an unanswered question becomes an open question', () async {
    const question = 'Who owns the vendor contract?';
    final model = _Model({})
      ..wrapUp = (input) {
        final turns = input['turns'] as List;
        final id = turns.singleWhere((t) => t['text'] == question)['id'];
        return {
          'deadlines': <Object?>[],
          'questions': [
            {'turn': id, 'quote': question, 'title': 'Who owns the contract?'},
            // A quote that is not in the turn is dropped.
            {'turn': id, 'quote': 'Who signs it?', 'title': 'Invented'},
          ],
        };
      };
    final detector = open(model);
    await say(detector, _turn(_earlier, question, 0, speaker: 'Speaker 2'));
    await say(detector, _turn(_earlier, "Let's move on to hiring.", 1));
    await detector.finishMeeting(_earlier);
    final open_ = only(detector, _earlier, HeadsUpKind.question);
    expect(headsUpTitle(open_), 'Who owns the contract?');
    expect(open_.history.last.evidence.single.quote, question);
    expect(headsUpFacts(open_), {'asked_by': 'Speaker 2'});
  });

  group('before your meeting', () {
    const budget = 'Sam will send the budget numbers.';
    const venue = 'Pat will book the venue.';
    final model = _Model({
      budget: ('action', 'Send the budget numbers'),
      venue: ('action', 'Book the venue'),
    });

    test('gathers open items for the same people or topic', () async {
      var now = DateTime.utc(2026, 12, 8, 9, 52);
      final calendar = _Calendar()
        ..scheduled.add(
          _event(
            'Quarterly planning',
            DateTime.utc(2026, 12, 8, 10),
            DateTime.utc(2026, 12, 8, 11),
            attendees: ['sam@example.test'],
          ),
        );
      final detector = open(model, calendar: calendar, clock: () => now);
      await say(detector, _turn(_earlier, budget, 0));
      await say(detector, _turn(_earlier, venue, 1));
      await detector.checkReminders();
      final prep = only(detector, _earlier, HeadsUpKind.prep);
      expect(headsUpTitle(prep), '1 open item for “Quarterly planning”');
      expect(headsUpFacts(prep)!['titles'], ['Send the budget numbers']);
      expect(detector.reminders.single.reason, HeadsUpResurface.beforeMeeting);

      now = now.add(const Duration(minutes: 1));
      await detector.checkReminders();
      expect(detector.reminders, hasLength(1));
    });

    test(
      'skips events too far away, with nothing open, or no calendar',
      () async {
        var now = DateTime.utc(2026, 12, 8, 9, 30);
        final calendar = _Calendar()
          ..scheduled.addAll([
            _event(
              'Budget review',
              DateTime.utc(2026, 12, 8, 10),
              DateTime.utc(2026, 12, 8, 11),
            ),
            _event(
              'Dentist',
              DateTime.utc(2026, 12, 8, 9, 38),
              DateTime.utc(2026, 12, 8, 9, 50),
            ),
          ]);
        final detector = open(model, calendar: calendar, clock: () => now);
        await say(detector, _turn(_earlier, budget, 0));
        await detector.checkReminders();
        // Budget review is 30 minutes away; the dentist shares nothing.
        expect(detector.reminders, isEmpty);
        calendar.connected = false;
        now = DateTime.utc(2026, 12, 8, 9, 52);
        final reads = calendar.reads;
        await detector.checkReminders();
        expect(calendar.reads, reads);
        expect(detector.reminders, isEmpty);
      },
    );
  });

  group('card actions', () {
    const commit = 'Pat will book the venue.';
    final model = _Model({commit: ('action', 'Book the venue')});

    test('done and snooze persist and hide the item from the count', () async {
      var now = DateTime.utc(2026, 12, 8, 9);
      final detector = open(model, clock: () => now);
      await say(detector, _turn(_earlier, commit, 0));
      final item = detector.items(_earlier).single;
      expect(detector.count(_earlier), 1);

      detector.markDone(item, true);
      expect(detector.isResting(item), isTrue);
      expect(detector.count(_earlier), 0);
      final reopened = DesktopHeadsUp(workspace, connection: () => null);
      addTearDown(reopened.dispose);
      expect(reopened.itemState(item).done, isTrue);
      detector.markDone(item, false);

      detector.snooze(item, now.add(const Duration(hours: 1)));
      expect(detector.count(_earlier), 0);
      now = now.add(const Duration(minutes: 30));
      await detector.checkReminders();
      expect(detector.reminders, isEmpty);
      now = now.add(const Duration(hours: 1));
      await detector.checkReminders();
      expect(detector.reminders.single.reason, HeadsUpResurface.snoozeEnded);
      expect(detector.isResting(item), isFalse);
      expect(detector.count(_earlier), 1);
    });

    test('Remind me fires one desktop notification at the time', () async {
      var now = DateTime.utc(2026, 12, 8, 9);
      final notified = <String>[];
      final detector = open(model, clock: () => now, notified: notified);
      await say(detector, _turn(_earlier, commit, 0));
      final item = detector.items(_earlier).single;
      detector.remindAt(item, now.add(const Duration(minutes: 10)));
      await detector.checkReminders();
      expect(notified, isEmpty);
      now = now.add(const Duration(minutes: 11));
      await detector.checkReminders();
      await detector.checkReminders();
      expect(notified, ['Reminder: Book the venue']);
      expect(detector.itemState(item).remindAt, isNull);

      detector.setReminderOptions(notifications: false);
      detector.remindAt(item, now);
      await detector.checkReminders();
      expect(notified, hasLength(1));
      expect(detector.reminders, hasLength(2));
    });

    test('Duo drafts the Slack message, or falls back offline', () async {
      final model = _Model({commit: ('action', 'Book the venue')})
        ..slack = (input) {
          expect(input['quotes'], [commit]);
          return {'text': 'Pat, can you confirm the venue booking?'};
        };
      final detector = open(model);
      await say(detector, _turn(_earlier, commit, 0));
      final item = detector.items(_earlier).single;
      expect(
        await detector.draftSlackFollowUp(item),
        'Pat, can you confirm the venue booking?',
      );
      final offline = DesktopHeadsUp(workspace, connection: () => null);
      addTearDown(offline.dispose);
      expect(
        await offline.draftSlackFollowUp(item),
        'Follow-up from our meeting: Book the venue',
      );
    });

    test('deleting a meeting removes its follow-up state', () async {
      final detector = open(model);
      await say(detector, _turn(_earlier, commit, 0));
      final item = detector.items(_earlier).single;
      detector.markDone(item, true);
      detector.deleteMeeting(_earlier);
      expect(detector.itemState(item).done, isFalse);
    });
  });

  group('review fixes', () {
    const friday = 'We agreed to launch the beta on Friday.';
    const monday = 'Final call: we launch the beta on Monday instead.';

    test(
      'deleting the earlier meeting removes its quotes everywhere',
      () async {
        final model =
            _Model({
                friday: ('agreed', 'Launch the beta on Friday'),
                monday: ('agreed', 'Launch the beta on Monday'),
              })
              ..pastConflict = (_) => {
                'results': [
                  {
                    'earlier': 0,
                    'contradicts': true,
                    'title': 'Beta launch day',
                  },
                ],
              };
        final detector = open(model);
        await say(detector, _turn(_earlier, friday, 0));
        await say(detector, _turn(_later, monday, 0));
        final conflict = only(detector, _later, HeadsUpKind.pastConflict);
        detector.markDone(conflict, true);

        detector.deleteMeeting(_earlier);
        final left = [for (final m in detector.meetings) ...detector.items(m)];
        expect(left.map((item) => item.history.last.kind), [
          HeadsUpKind.agreed,
        ]);
        expect(
          left.expand((item) => item.history).expand((r) => r.evidence),
          everyElement(
            predicate<HeadsUpEvidence>((e) => e.turn.meetingId != _earlier),
          ),
        );
        expect(detector.itemState(conflict).done, isFalse);
        // Nothing of the deleted meeting stays in the store file.
        final bytes = File('${workspace.path}/heads-up-v1.sqlite')
            .readAsBytesSync();
        expect(
          utf8.decode(bytes, allowMalformed: true),
          isNot(contains(friday)),
        );
      },
    );

    test(
      'a meeting deleted during the conflict check leaves no quote',
      () async {
        late final DesktopHeadsUp detector;
        final model =
            _Model({
                friday: ('agreed', 'Launch the beta on Friday'),
                monday: ('agreed', 'Launch the beta on Monday'),
              })
              ..pastConflict = (_) {
                // The earlier meeting goes while the model is answering.
                detector.deleteMeeting(_earlier);
                return {
                  'results': [
                    {'earlier': 0, 'contradicts': true, 'title': 'Beta day'},
                  ],
                };
              };
        detector = open(model);
        await say(detector, _turn(_earlier, friday, 0));
        await say(detector, _turn(_later, monday, 0));
        expect(model.requests.last, 'past');

        expect(detector.items(_earlier), isEmpty);
        expect(detector.items(_later).map((item) => item.history.last.kind), [
          HeadsUpKind.agreed,
        ]);
        final bytes = File('${workspace.path}/heads-up-v1.sqlite')
            .readAsBytesSync();
        expect(
          utf8.decode(bytes, allowMalformed: true),
          isNot(contains(friday)),
        );
      },
    );

    test('switching Heads Up off stops queued follow-up checks', () async {
      const price = 'We agreed to price the plan at ten dollars.';
      const reprice = 'Final call: the plan price is twelve dollars.';
      late final DesktopHeadsUp detector;
      final model =
          _Model({
              friday: ('agreed', 'Launch the beta on Friday'),
              monday: ('agreed', 'Launch the beta on Monday'),
              price: ('agreed', 'Price the plan at ten dollars'),
              reprice: ('agreed', 'Price the plan at twelve dollars'),
            })
            ..pastConflict = (_) {
              // Turned off while the first of two checks is in flight.
              detector.setEnabled(false);
              return {'results': <Object?>[]};
            };
      detector = open(model);
      detector.acceptFinalizedTurns([
        _turn(_earlier, friday, 0),
        _turn(_earlier, price, 1),
      ]);
      await detector.drain();
      detector.acceptFinalizedTurns([
        _turn(_later, monday, 0),
        _turn(_later, reprice, 1),
      ]);
      await detector.drain();
      // Both new decisions had a candidate; only the first was sent.
      expect(model.requests, ['detect', 'detect', 'past']);
    });

    test('deleting one source meeting redacts it from a prep card', () async {
      const budget = 'Sam will send the budget numbers.';
      const slides = 'Sam will share the planning slides.';
      final model = _Model({
        budget: ('action', 'Send the budget numbers'),
        slides: ('action', 'Share the planning slides'),
      });
      final calendar = _Calendar()
        ..scheduled.add(
          _event(
            'Quarterly planning',
            DateTime.utc(2026, 12, 8, 10),
            DateTime.utc(2026, 12, 8, 11),
            attendees: ['sam@example.test'],
          ),
        );
      final detector = open(
        model,
        calendar: calendar,
        clock: () => DateTime.utc(2026, 12, 8, 9, 52),
      );
      await say(detector, _turn(_earlier, budget, 0));
      await say(detector, _turn(_later, slides, 0));
      await detector.checkReminders();
      HeadsUpItem prep() => [
        for (final m in detector.meetings) ...detector.items(m),
      ].singleWhere((item) => item.history.last.kind == HeadsUpKind.prep);
      final owner = prep().meetingId;
      final other = owner == _earlier ? _later : _earlier;
      expect(prep().history.last.evidence, hasLength(2));

      detector.deleteMeeting(other);
      final redacted = prep();
      expect(redacted.history.last.evidence.map((e) => e.turn.meetingId), [
        owner,
      ]);
      expect(headsUpTitle(redacted), '1 open item for “Quarterly planning”');
      expect(headsUpFacts(redacted)!['titles'], [
        owner == _earlier
            ? 'Send the budget numbers'
            : 'Share the planning slides',
      ]);
      expect(
        detector.reminders.where((r) => r.item.meetingId == other),
        isEmpty,
      );
    });

    test('the wrap-up waits until speech finalization is done', () async {
      const early = 'Who owns the vendor contract?';
      const late = 'Pat owns the vendor contract.';
      final seen = <String>[];
      final model = _Model({})
        ..wrapUp = (input) {
          seen.addAll([
            for (final t in input['turns'] as List) t['text'] as String,
          ]);
          return {'deadlines': <Object?>[], 'questions': <Object?>[]};
        };
      final detector = open(model);
      await say(detector, _turn(_earlier, early, 0));
      final transcribed = Completer<void>();
      final done = detector.finishMeeting(
        _earlier,
        untilTranscribed: () => transcribed.future,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(model.requests, isNot(contains('wrap')));
      // The final turn arrives while finalization runs.
      detector.acceptFinalizedTurns([_turn(_earlier, late, 1)]);
      transcribed.complete();
      await done;
      expect(seen, [early, late]);
    });

    test('a done action gets no deadline and stops its nudges', () async {
      const commit = "I'll send the agenda to Sam by Friday.";
      const second = 'Pat will book the venue by Thursday.';
      final model = _Model({
        commit: ('action', 'Send the agenda'),
        second: ('action', 'Book the venue'),
      });
      final offered = <List<Object?>>[];
      model.wrapUp = (input) {
        final actions = input['actions'] as List;
        offered.add([for (final a in actions) a['title']]);
        return {
          'deadlines': [
            for (final (i, _) in actions.indexed)
              {'action': i, 'owner': 'Ali', 'due': '2026-12-04'},
          ],
          'questions': <Object?>[],
        };
      };
      var now = DateTime.utc(2026, 12, 1, 8);
      final detector = open(model, clock: () => now);
      await say(detector, _turn(_earlier, commit, 0));
      await say(detector, _turn(_earlier, second, 1));
      final agenda = detector
          .items(_earlier)
          .singleWhere((item) => headsUpTitle(item) == 'Send the agenda');
      detector.markDone(agenda, true);
      await detector.finishMeeting(_earlier);
      expect(offered.single, ['Book the venue']);
      final deadline = only(detector, _earlier, HeadsUpKind.deadline);
      expect(headsUpTitle(deadline), 'Book the venue');

      // Finishing the action itself, not the deadline card, also stops it.
      final venue = detector
          .items(_earlier)
          .singleWhere(
            (item) =>
                item.history.last.kind == HeadsUpKind.action &&
                headsUpTitle(item) == 'Book the venue',
          );
      detector.markDone(venue, true);
      now = DateTime.utc(2026, 12, 6);
      await detector.checkReminders();
      expect(detector.reminders, isEmpty);
    });
  });
}
