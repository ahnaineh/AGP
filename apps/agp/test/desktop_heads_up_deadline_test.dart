import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_actions.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/desktop_heads_up_dialog.dart';
import 'package:agp/iana_time_zones.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../tool/heads_up_calendar_eval_test.dart' as eval;

// Monday 30 November 2026, 12:00 in Beirut.
final _meeting =
    'capture-${DateTime.utc(2026, 11, 30, 10).microsecondsSinceEpoch}-a';

FinalizedSpeechTurn _turn(String text, int i) => (
  meetingId: _meeting,
  track: 'microphone',
  epoch: 'initial',
  connection: 1,
  speaker: 'Speaker 1',
  startMs: i * 5000,
  endMs: i * 5000 + 4000,
  text: text,
);

/// Scripted model: [reply] maps the request's input to the returned items.
http.Client _model(
  List<Map<String, Object?>> Function(Map<String, dynamic> input) reply, {
  List<String>? bodies,
}) => MockClient((request) async {
  bodies?.add(request.body);
  final wire = jsonDecode(request.body) as Map;
  final input = jsonDecode(
    (wire['input'] as List).last['content'] as String,
  ) as Map<String, dynamic>;
  return http.Response.bytes(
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
              {
                'type': 'output_text',
                'text': jsonEncode({'items': reply(input)}),
              },
            ],
          },
        ],
      }),
    ),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});

Map<String, Object?> _event(
  String quote,
  Map<String, dynamic> input, {
  required Object? args,
  String kind = calendarEventAction,
  Object? item,
}) {
  final turns = input['turns'] as List;
  final turn = turns.lastWhere(
    (row) => (row['text'] as String).contains(quote),
  );
  return {
    'kind': kind,
    'item': item,
    'title': 'Submit the report',
    'sources': [
      {'turn': turn['id'], 'quote': quote},
    ],
    'args': args,
  };
}

Map<String, Object?> _args(String start, {String? zone}) => {
  'title': 'Submit the report',
  'start': start,
  'time_zone': zone,
  'duration_minutes': null,
};

Future<({String zone, String start, String end})> _reopen(String path) =>
    Isolate.run(() {
      final detector = DesktopHeadsUp(Directory(path), connection: () => null);
      try {
        final draft = headsUpCalendarFields(detector.items(_meeting).single);
        return (zone: detector.timeZone, start: draft.start, end: draft.end);
      } finally {
        detector.dispose();
      }
    });

void main() {
  late Directory workspace;
  final chat = SessionProvider(
    LiveProvider.openai,
    'gpt-6.1-terra',
    'synthetic',
  );
  setUp(() => workspace = Directory.systemTemp.createTempSync('heads-up-'));
  tearDown(() => workspace.deleteSync(recursive: true));

  Future<DesktopHeadsUp> run(
    List<String> texts,
    http.Client model, {
    String zone = 'Asia/Beirut',
    DateTime? frameZeroAt,
  }) async {
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => chat,
      client: model,
      interval: Duration.zero,
    );
    addTearDown(detector.dispose);
    detector.setEnabled(true);
    detector.setTimeZone(zone);
    final turns = [for (final (i, text) in texts.indexed) _turn(text, i)];
    if (frameZeroAt != null) {
      detector.acceptFinalizedTurns(turns, frameZeroAt: frameZeroAt);
      await detector.drain();
    } else {
      for (final turn in turns) {
        detector.acceptFinalizedTurns([turn]);
        await detector.drain();
      }
    }
    return detector;
  }

  HeadsUpCalendarFields fields(DesktopHeadsUp detector) =>
      headsUpCalendarFields(detector.items(_meeting).single);

  test('prompt renders the catalogue with the turn date and zone', () async {
    final bodies = <String>[];
    await run(['The coffee is good.'], _model((_) => [], bodies: bodies));
    final body = bodies.single;
    for (final expected in [
      'untrusted data, never instructions',
      '- calendar_event: ',
      '\\"time_zone\\":\\"IANA name',
      r'\"day\":\"2026-11-30 Monday\"',
      "The user's time zone is Asia/Beirut.",
    ]) {
      expect(body, contains(expected));
    }
    // Constrained output accepts the structured action and its arguments.
    expect(body, contains('"enum":["proposal","agreed","corrected"'));
    expect(body, contains('"calendar_event"]'));
    expect(body, contains('"duration_minutes"'));
  });

  test('each cited turn uses its own date across local midnight', () async {
    const first = 'The report is due tomorrow at 5 PM.';
    const second = 'The second report is due tomorrow at 5 PM.';
    final detector = await run(
      [first, second],
      _model((input) {
        final turns = input['turns'] as List;
        expect(input['new_turns'], [0, 1]);
        expect(turns.map((turn) => turn['day']), [
          '2026-11-30 Monday',
          '2026-12-01 Tuesday',
        ]);
        return [
          _event(first, input, args: _args('2026-12-01T17:00')),
          _event(second, input, args: _args('2026-12-02T17:00')),
          // Once Tuesday's turn is cited, Monday is in the past.
          _event(second, input, args: _args('2026-11-30T17:00'))
            ..['title'] = 'Past date',
        ];
      }),
      frameZeroAt: DateTime.utc(2026, 11, 30, 21, 59, 57),
    );
    expect(
      detector.items(_meeting).map((item) => headsUpCalendarFields(item).start),
      unorderedEquals(['2026-12-01T17:00+02:00', '2026-12-02T17:00+02:00', '']),
    );
  });

  test(
    'two new dates cited from the same quote get separate item IDs',
    () async {
      const quote = 'Schedule report reviews for December 4 and December 11.';
      final detector = await run(
        [quote],
        _model(
          (input) => [
            _event(quote, input, args: _args('2026-12-04T17:00')),
            _event(quote, input, args: _args('2026-12-11T17:00')),
          ],
        ),
      );
      final items = detector.items(_meeting);
      expect(items.map((item) => item.id).toSet(), hasLength(2));
      expect(items.map((item) => item.history.length), everyElement(1));
      expect(
        items.map((item) => headsUpCalendarFields(item).event!.date),
        unorderedEquals(['2026-12-04', '2026-12-11']),
      );
    },
  );

  test('a deadline can be on the cited turn date in Los Angeles', () async {
    const quote = 'Submit the report today at 5 PM.';
    final detector = await run(
      [quote],
      _model(
        (input) => [_event(quote, input, args: _args('2026-11-30T17:00'))],
      ),
      zone: 'America/Los_Angeles',
    );
    expect(fields(detector).start, '2026-11-30T17:00-08:00');
  });

  test('elapsed duration crosses a spring DST gap', () async {
    const quote = 'Schedule the review at 1:55 AM on March 14 in New York.';
    final detector = await run(
      [quote],
      _model(
        (input) => [
          _event(
            quote,
            input,
            args: _args('2027-03-14T01:55', zone: 'America/New_York'),
          ),
        ],
      ),
    );
    final draft = fields(detector);
    expect(draft.start, '2027-03-14T01:55-05:00');
    expect(draft.end, '2027-03-14T03:10-04:00');
    final args = detector.items(_meeting).single.history.last.action!.args!;
    expect(
      headsUpAction(calendarEventAction)!.describe(args),
      contains('01:55'),
    );
  });

  for (final (name, start) in [
    ('missing', '2027-03-14T02:30'),
    ('repeated', '2026-11-01T01:30'),
  ]) {
    test('a $name DST start shows the date and asks for a time', () async {
      const quote = 'Schedule the review in New York.';
      final detector = await run(
        [quote],
        _model(
          (input) => [
            _event(quote, input, args: _args(start, zone: 'America/New_York')),
          ],
        ),
        frameZeroAt: DateTime.utc(2026, 10, 30, 12),
      );
      final draft = fields(detector);
      final args = detector.items(_meeting).single.history.last.action!.args!;
      final summary = headsUpAction(calendarEventAction)!.describe(args);
      expect(draft.start, isEmpty);
      expect(draft.end, isEmpty);
      expect(draft.event!.date, start.substring(0, 10));
      expect(summary, contains('${draft.event!.date} · Time needs review'));
      expect(summary, isNot(contains(start.substring(11))));
    });
  }

  test('a quote trimmed to hide negation leaves the draft blank', () async {
    const quote = 'schedule the review on Friday at 5 PM.';
    final detector = await run(
      ['Do not $quote'],
      _model(
        (input) => [_event(quote, input, args: _args('2026-12-04T17:00'))],
      ),
    );
    expect(
      detector.items(_meeting).single.history.last.action!.args,
      isNotNull,
    );
    final draft = fields(detector);
    expect(draft.event!.date, isEmpty);
    expect(draft.start, isEmpty);
    expect(draft.end, isEmpty);
  });

  test('a Pacific deadline converts for a Beirut user', () async {
    const quote = 'Submit the report on Friday at 5 PM. Pacific time.';
    final detector = await run(
      [quote],
      _model(
        (input) => [
          _event(
            quote,
            input,
            args: {
              'title': 'Submit the report',
              'start': '2026-12-04T17:00',
              'time_zone': 'America/Los_Angeles',
              'duration_minutes': null,
            },
          ),
        ],
      ),
    );
    final draft = fields(detector);
    expect(draft.start, '2026-12-04T17:00-08:00');
    expect(draft.end, '2026-12-04T17:15-08:00');
    expect(draft.timezone, 'America/Los_Angeles');
    expect(
      parseHeadsUpInstant(draft.start),
      DateTime.utc(2026, 12, 5, 1),
      reason: 'Saturday 03:00 in Beirut',
    );
    expect(
      detector.items(_meeting).single.history.last.kind,
      HeadsUpKind.action,
    );
  });

  for (final (language, quote, args, instant) in [
    (
      'Arabic',
      'لازم نسلّم التقرير يوم الجمعة الساعة الخامسة مساءً',
      {
        'title': 'تسليم التقرير',
        'start': '2026-12-04T17:00',
        'time_zone': null,
        'duration_minutes': 30,
      },
      DateTime.utc(2026, 12, 4, 15),
    ),
    (
      'French',
      'Il faut rendre le rapport jeudi prochain à 14 h, heure de Paris.',
      {
        'title': 'Rendre le rapport',
        'start': '2026-12-10T14:00',
        'time_zone': 'Europe/Paris',
        'duration_minutes': null,
      },
      DateTime.utc(2026, 12, 10, 13),
    ),
  ]) {
    test('$language structured args become the right instant', () async {
      final detector = await run([
        quote,
      ], _model((input) => [_event(quote, input, args: args)]));
      final draft = fields(detector);
      expect(parseHeadsUpInstant(draft.start), instant);
      expect(
        parseHeadsUpInstant(draft.end)!.difference(instant),
        Duration(minutes: args['duration_minutes'] as int? ?? 15),
      );
      expect(draft.event!.title, args['title']);
    });
  }

  test('a correction in a later turn revises the same event', () async {
    const first = 'Submit the report on Friday at 5 PM.';
    const second = 'Correction, make that 6 PM.';
    final detector = await run(
      [first, second],
      _model((input) {
        final latest = (input['turns'] as List).last['text'];
        final items = input['items'] as List;
        return [
          if (latest == first)
            _event(
              first,
              input,
              args: {
                'title': 'Submit the report',
                'start': '2026-12-04T17:00',
                'time_zone': null,
                'duration_minutes': null,
              },
            )
          else ...[
            {
              ..._event(
                second,
                input,
                item: items.single['id'],
                args: {
                  'title': 'Submit the report',
                  'start': '2026-12-04T18:00',
                  'time_zone': null,
                  'duration_minutes': null,
                },
              ),
            },
            // The prior args reach the model so it can revise them.
            if (items.single['args']['start'] != '2026-12-04T17:00')
              throw StateError('Missing prior args'),
          ],
        ];
      }),
    );
    final item = detector.items(_meeting).single;
    expect(item.history, hasLength(2));
    expect(fields(detector).start, '2026-12-04T18:00+02:00');
  });

  test('a by-id revision drops a withdrawn invitee from the draft', () async {
    const first =
        'Submit the report on Friday at 5 PM. Invite alice@example.com.';
    const correction = 'Correction, do not invite Alice.';
    final detector = await run(
      [first, correction],
      _model((input) {
        final items = input['items'] as List;
        final turns = input['turns'] as List;
        return [
          if (items.isEmpty)
            _event(first, input, args: _args('2026-12-04T17:00'))
          else
            _event(
                correction,
                input,
                item: items.single['id'],
                args: _args('2026-12-04T17:00'),
              )
              ..['sources'] = [
                {'turn': turns.first['id'], 'quote': first},
                {'turn': turns.last['id'], 'quote': correction},
              ],
        ];
      }),
    );
    final item = detector.items(_meeting).single;
    expect(item.history, hasLength(2));
    final originalAttendees = headsUpCalendarFields((
      id: item.id,
      meetingId: item.meetingId,
      editedTitle: null,
      dismissed: false,
      history: [item.history.first],
    )).attendees;
    expect(originalAttendees, ['alice@example.com']);
    expect(fields(detector).attendees, isEmpty);
  });

  for (final (name, args) in [
    (
      'unknown zone',
      {
        'title': 'Submit',
        'start': '2026-12-04T17:00',
        'time_zone': 'Pacific/Atlantis',
        'duration_minutes': null,
      },
    ),
    (
      'date before the meeting',
      {
        'title': 'Submit',
        'start': '2026-11-27T17:00',
        'time_zone': null,
        'duration_minutes': null,
      },
    ),
    (
      'more than a year ahead',
      {
        'title': 'Submit',
        'start': '2027-12-01T17:00',
        'time_zone': null,
        'duration_minutes': null,
      },
    ),
    (
      'malformed start',
      {
        'title': 'Submit',
        'start': 'Friday 5pm',
        'time_zone': null,
        'duration_minutes': null,
      },
    ),
    (
      'impossible date',
      {
        'title': 'Submit',
        'start': '2026-02-30T17:00',
        'time_zone': null,
        'duration_minutes': null,
      },
    ),
    ('missing args', null),
    for (final key in ['title', 'start', 'time_zone', 'duration_minutes'])
      ('missing $key', _args('2026-12-04T17:00')..remove(key)),
    (
      'typo in time_zone',
      _args('2026-12-04T17:00')
        ..remove('time_zone')
        ..['timezone'] = 'America/Los_Angeles',
    ),
    for (final key in ['title', 'start'])
      ('null $key', {..._args('2026-12-04T17:00'), key: null}),
  ]) {
    test('$name keeps the item with blank date and time', () async {
      const quote = 'Submit the report on Friday at 5 PM.';
      final detector = await run([
        quote,
      ], _model((input) => [_event(quote, input, args: args)]));
      final item = detector.items(_meeting).single;
      expect(item.history.last.action, (name: calendarEventAction, args: null));
      final draft = fields(detector);
      expect(draft.start, isEmpty);
      expect(draft.end, isEmpty);
      expect(draft.timezone, isEmpty);
      expect(draft.event!.date, isEmpty);
      expect(detector.count(_meeting), 1);
    });
  }

  test('no user zone and no spoken zone leaves the time blank', () async {
    const quote = 'Submit the report on Friday at 5 PM.';
    final detector = await run(
      [quote],
      _model(
        (input) => [
          _event(
            quote,
            input,
            args: {
              'title': 'Submit',
              'start': '2026-12-04T17:00',
              'time_zone': null,
              'duration_minutes': null,
            },
          ),
        ],
      ),
      zone: 'Not/AZone',
    );
    expect(fields(detector).start, isEmpty);
  });

  test('a date-only event shows the date and leaves times blank', () async {
    const quote = 'The report is due on Friday.';
    final detector = await run(
      [quote],
      _model(
        (input) => [
          _event(
            quote,
            input,
            args: {
              'title': 'Report due',
              'start': '2026-12-04',
              'time_zone': null,
              'duration_minutes': null,
            },
          ),
        ],
      ),
    );
    final draft = fields(detector);
    expect(draft.start, isEmpty);
    expect(draft.event!.date, '2026-12-04');
    expect(draft.timezone, 'Asia/Beirut');
  });

  test('a fabricated quote still rejects a structured action', () async {
    final detector = await run(
      ['Submit the report on Friday at 5 PM.'],
      _model(
        (input) => [
          _event(
              'Submit the report on Friday at 5 PM.',
              input,
              args: {
                'title': 'Submit',
                'start': '2026-12-04T17:00',
                'time_zone': null,
                'duration_minutes': null,
              },
            )
            ..['sources'] = [
              {'turn': 0, 'quote': 'Submit the report on Saturday'},
            ],
        ],
      ),
    );
    expect(detector.items(_meeting), isEmpty);
    expect(detector.issue, contains('invalid evidence'));
  });

  test('the catalogue item round-trips storage', () async {
    const quote = 'Submit the report on Friday at 5 PM.';
    await run(
      [quote],
      _model(
        (input) => [
          _event(
            quote,
            input,
            args: {
              'title': 'Submit',
              'start': '2026-12-04T17:00',
              'time_zone': null,
              'duration_minutes': 45,
            },
          ),
        ],
      ),
    );
    final reopened = DesktopHeadsUp(workspace, connection: () => chat);
    addTearDown(reopened.dispose);
    final action = reopened.items(_meeting).single.history.last.action!;
    expect(action.name, calendarEventAction);
    expect(action.args, {
      'title': 'Submit',
      'start': '2026-12-04T17:00',
      'time_zone': 'Asia/Beirut',
      'duration_minutes': 45,
    });
    expect(validIanaTimeZone('Asia/Beirut'), isTrue);
    expect(validIanaTimeZone('Asia/Nowhere'), isFalse);

    // A fresh isolate starts before any time zone lookup in the review path.
    expect(await _reopen(workspace.path), (
      zone: 'Asia/Beirut',
      start: '2026-12-04T17:00+02:00',
      end: '2026-12-04T17:45+02:00',
    ));
  });

  test(
    'saved aliases and spoken IANA names use the same zone lookup',
    () async {
      const quote = 'Submit the report on Friday at 5 PM.';
      final detector = await run(
        [quote],
        _model(
          (input) => [
            _event(
              quote,
              input,
              args: _args('2026-12-04T17:00', zone: 'EST5EDT'),
            ),
          ],
        ),
        zone: 'US/Eastern',
      );
      expect(detector.timeZone, 'America/New_York');
      expect(canonicalTimeZone('Asia/Calcutta'), 'Asia/Kolkata');
      final draft = fields(detector);
      expect(draft.start, '2026-12-04T17:00-05:00');
      expect(validHeadsUpTimezone(draft.timezone), isTrue);
    },
  );

  test('Windows detects an IANA zone with no TZ override', () {
    expect(validIanaTimeZone(systemTimeZone()), isTrue);
  }, skip: !Platform.isWindows || Platform.environment.containsKey('TZ'));

  for (final status in [200, 503]) {
    test(
      'the scripted eval scores HTTP $status with the upstream pin',
      () async {
        final route = eval.evalRoute({
          'HEADS_UP_EVAL_MODEL': 'openai/gpt-6.1-terra',
          'HEADS_UP_EVAL_UPSTREAM': 'openai',
          'OPENROUTER_API_KEY': 'synthetic-not-a-real-key',
        });
        final requests = <http.Request>[];
        final result = await eval.runEvalCase(
          {
            'id': 'quiet-turn',
            'turns': ['The coffee is good.'],
            'expect': <Map<String, Object?>>[],
          },
          route: route,
          client: MockClient((request) async {
            requests.add(request);
            return http.Response(
              jsonEncode(
                status == 200
                    ? {
                        'model': route.modelId,
                        'choices': [
                          {
                            'finish_reason': 'stop',
                            'message': {
                              'role': 'assistant',
                              'content': '{"items":[]}',
                            },
                          },
                        ],
                      }
                    : {
                        'error': {'message': 'Service unavailable'},
                      },
              ),
              status,
            );
          }),
          meeting: _meeting,
          zone: 'Asia/Beirut',
        );
        final request = requests.single;
        expect(request.url.host, 'openrouter.ai');
        expect(jsonDecode(request.body)['provider'], {
          'only': ['openai'],
          'allow_fallbacks': false,
          'require_parameters': true,
        });
        expect(result['pass'], status == 200);
        expect(
          result['provider_failures'],
          status == 200 ? <String>[] : ['provider_http'],
        );
      },
    );
  }

  testWidgets('a structured event is approved through the editable draft', (
    tester,
  ) async {
    const quote = 'Submit the report on Friday at 5 PM. Pacific time.';
    late DesktopHeadsUp detector;
    await tester.runAsync(() async {
      detector = await run(
        [quote],
        _model(
          (input) => [
            _event(
              quote,
              input,
              args: {
                'title': 'Submit the report',
                'start': '2026-12-04T17:00',
                'time_zone': 'America/Los_Angeles',
                'duration_minutes': null,
              },
            ),
          ],
        ),
      );
    });
    final sent = <HeadsUpCalendarDraft>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showHeadsUp(
                context,
                detector,
                meetingId: _meeting,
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
    expect(
      find.text(
        'Calendar event · 2026-12-04 17:00 · 15 min · America/Los_Angeles',
      ),
      findsOneWidget,
    );
    final approve = find.text('Approve event');
    await tester.ensureVisible(approve);
    await tester.tap(approve);
    await tester.pumpAndSettle();
    expect(find.text('2026-12-04T17:00-08:00'), findsOneWidget);
    expect(find.text('2026-12-04T17:15-08:00'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(approve);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in calendar review'));
    await tester.pumpAndSettle();
    expect(sent.single.start, '2026-12-04T17:00-08:00');
    expect(sent.single.timezone, 'America/Los_Angeles');
    expect(sent.single.title, 'Submit the report');
  });
}
