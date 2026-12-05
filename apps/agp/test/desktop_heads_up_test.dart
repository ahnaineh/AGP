import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/desktop_heads_up_dialog.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'support/heads_up_fixture.dart';

FinalizedSpeechTurn _turn(
  int i, {
  String meeting = 'capture-1780000000000000-a',
}) {
  final script = headsUpScript[i];
  return (
    meetingId: meeting,
    track: 'microphone',
    epoch: 'initial',
    connection: 1,
    speaker: 'Speaker ${script.speaker}',
    startMs: i * 1000,
    endMs: i * 1000 + 900,
    text: script.text,
  );
}

void main() {
  late Directory workspace;
  final chat = SessionProvider(
    LiveProvider.openai,
    'gpt-6.1-terra',
    'synthetic',
  );
  setUp(() => workspace = Directory.systemTemp.createTempSync('heads-up-'));
  tearDown(() => workspace.deleteSync(recursive: true));

  test('Calendar fields use exact times and explicit invitation addresses', () {
    HeadsUpCalendarFields extract(String text, {String? quote}) {
      final source = _turn(0);
      return headsUpCalendarFields((
        id: 'item',
        meetingId: source.meetingId,
        editedTitle: null,
        dismissed: false,
        history: [
          (
            kind: HeadsUpKind.agreed,
            title: 'Venue booking',
            action: null,
            evidence: [
              (
                turn: (
                  meetingId: source.meetingId,
                  track: source.track,
                  epoch: source.epoch,
                  connection: source.connection,
                  speaker: source.speaker,
                  startMs: source.startMs,
                  endMs: source.endMs,
                  text: text,
                ),
                quote: quote ?? text,
              ),
            ],
          ),
        ],
      ));
    }

    final full = extract(
      'Book December 2, 2030 from 2 pm to 2:30 pm UTC. Invite sam@example.test.',
    );
    expect(full.start, '2030-12-02T14:00Z');
    expect(full.end, '2030-12-02T14:30Z');
    expect(full.timezone, 'UTC');
    expect(full.attendees, ['sam@example.test']);
    final ambiguous = extract(
      'Book next Friday at two CST. Invite Sam and pat@example.test.',
    );
    expect(ambiguous.start, isEmpty);
    expect(ambiguous.timezone, isEmpty);
    expect(ambiguous.attendees, isEmpty);
    expect(
      extract(
        'Do not invite sam@example.test.',
        quote: 'invite sam@example.test',
      ).attendees,
      isEmpty,
    );
    expect(
      extract('Book April 31, 2030 from 2 pm to 3 pm UTC.').start,
      isEmpty,
    );
  });

  test('revisions keep their identity and user edits through later model results and reopen', () async {
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => chat,
      client: MockClient((r) async => replyToHeadsUp(r)),
    );
    final meeting = _turn(0).meetingId;
    Future<HeadsUpItem?> check(int turn, HeadsUpKind kind) async {
      detector.acceptFinalizedTurns([_turn(turn)]);
      await detector.drain();
      return detector
          .items(meeting)
          .where((item) => item.history.last.kind == kind)
          .firstOrNull;
    }

    expect(await check(0, HeadsUpKind.proposal), isNull);
    detector.setEnabled(true);
    final proposal = (await check(0, HeadsUpKind.proposal))!;
    expect(detector.count(meeting), 0);
    final agreement = (await check(1, HeadsUpKind.agreed))!;
    expect(agreement.id, proposal.id);
    detector.edit(agreement, 'Venue follow-up');
    final correction = (await check(2, HeadsUpKind.corrected))!;
    expect(correction.id, proposal.id);
    expect(headsUpTitle(correction), 'Venue follow-up');
    detector.dismiss(correction, true);
    final action = (await check(3, HeadsUpKind.action))!;
    detector.acceptFinalizedTurns([_turn(3)]);
    await detector.drain();
    final conflict = (await check(4, HeadsUpKind.conflict))!;
    expect(conflict.dismissed, true);
    expect(
      conflict.history.last.evidence.map((source) => source.turn.speaker),
      ['Speaker 1', 'Speaker 2'],
    );
    expect(detector.count(meeting), 1);
    expect(detector.metrics(meeting).map((r) => r['outcome']), [
      'published',
      'published',
      'edited',
      'published',
      'dismissed',
      'published',
      'published',
    ]);
    detector.dispose();

    final reopened = DesktopHeadsUp(workspace, connection: () => null);
    addTearDown(reopened.dispose);
    expect(reopened.enabled, true);
    expect(reopened.items(meeting).map((item) => item.id).toSet(), {
      proposal.id,
      action.id,
    });
    final saved = reopened
        .items(meeting)
        .singleWhere((item) => item.id == proposal.id);
    expect(saved.history.map((revision) => revision.kind), [
      HeadsUpKind.proposal,
      HeadsUpKind.agreed,
      HeadsUpKind.corrected,
      HeadsUpKind.conflict,
    ]);
    expect(saved.dismissed, true);
    expect(headsUpTitle(saved), 'Venue follow-up');
  });

  test(
    'a pinned route recovers from a schema rejection and remembers it',
    () async {
      const key = 'offline-heads-up-credential';
      const otherKey = 'sk-or-v1-synthetic-diagnostic-key';
      final route = SessionProvider(
        LiveProvider.openrouter,
        'example/heads-up-model',
        key,
        upstream: 'example-upstream',
      );
      final usage = DesktopUsage(workspace);
      addTearDown(usage.dispose);
      final formats = <bool>[];
      final client = MockClient((request) async {
        expect(request.url.host, 'openrouter.ai');
        final wire = jsonDecode(request.body) as Map;
        expect(wire['provider'], {
          'only': [route.upstream],
          'allow_fallbacks': false,
          'require_parameters': true,
        });
        final nativeSchema = wire.containsKey('response_format');
        formats.add(nativeSchema);
        if (nativeSchema) {
          expect(wire['response_format']['json_schema']['strict'], true);
          return http.Response(
            jsonEncode({
              'error': {
                'code': 404,
                'message':
                    'No endpoints found that can handle the requested '
                    'parameters. $key $otherKey ${'padding ' * 100}',
              },
            }),
            404,
          );
        }
        final messages = wire['messages'] as List;
        final instructions = messages.where((m) => m['role'] == 'system');
        final schemaInstruction = instructions.first['content'] as String;
        final schema = jsonDecode(schemaInstruction.split('\n').last) as Map;
        expect(schema['properties'], contains('items'));
        final prompt = jsonDecode(messages.last['content'] as String) as Map;
        final id = (prompt['new_turns'] as List).single;
        final turn = (prompt['turns'] as List).singleWhere(
          (t) => t['id'] == id,
        );
        final quote = turn['text'] as String;
        return http.Response(
          jsonEncode({
            'model': route.modelId,
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'role': 'assistant',
                  'content': quote == _turn(6).text
                      ? '{"items":['
                      : jsonEncode({
                          'items': [
                            {
                              'kind': 'action',
                              'title': quote,
                              'item': null,
                              'sources': [
                                {'turn': id, 'quote': quote},
                              ],
                            },
                          ],
                        }),
                },
              },
            ],
            'usage': {'cost': 0.001},
          }),
          200,
        );
      });
      addTearDown(client.close);
      final detector = DesktopHeadsUp(
        workspace,
        connection: () => route,
        client: client,
        beginUsage: usage.begin,
      );
      addTearDown(detector.dispose);
      detector.setEnabled(true);
      final meeting = _turn(0).meetingId;

      detector.acceptFinalizedTurns([_turn(0)]);
      await detector.drain();
      expect(
        detector.items(meeting).single.history.last.evidence.single.quote,
        _turn(0).text,
      );
      expect(detector.issue, isNull);
      expect(formats, [true, false]);
      final journal = Directory(p.join(workspace.path, 'heads-up-requests'))
          .listSync()
          .whereType<File>()
          .single;
      final records = journal
          .readAsLinesSync()
          .map((line) => jsonDecode(line) as Map)
          .toList();
      final errorBody =
          records.singleWhere(
                (row) => row['event'] == 'http_error',
              )['error_body']
              as String;
      expect(errorBody, contains('No endpoints found'));
      expect(errorBody, contains('[redacted] [redacted]'));
      expect(errorBody.length, lessThanOrEqualTo(500));
      expect(journal.readAsStringSync(), isNot(contains(key)));
      expect(journal.readAsStringSync(), isNot(contains(otherKey)));
      final firstOutcome = records.firstWhere(
        (row) => row['event'] == 'outcome',
      );
      expect(firstOutcome['attempt'], 1);
      expect(firstOutcome['charge'], 'not_charged');
      final now = DateTime.now();
      final totals = usage
          .report(
            from: now.subtract(const Duration(days: 1)),
            through: now.add(const Duration(days: 1)),
          )
          .features[UsageFeature.headsUp]!;
      expect(totals.requests, 2);
      expect(totals.failures, 1);
      expect(totals.incompleteCost, isFalse);
      expect(totals.cost, 0.001);

      detector.acceptFinalizedTurns([_turn(3)]);
      await detector.drain();
      expect(detector.items(meeting), hasLength(2));
      expect(formats, [true, false, false]);

      detector.acceptFinalizedTurns([_turn(6)]);
      await detector.drain();
      expect(formats, [true, false, false, false]);
      expect(detector.items(meeting), hasLength(2));
      expect(detector.metrics(meeting).last['outcome'], 'invalid_response');
      expect(
        detector.issue,
        'Heads-up skipped a result with invalid evidence.',
      );
    },
  );

  test('Heads Up explains an unavailable pinned route when the retry fails', () async {
    final route = SessionProvider(
      LiveProvider.openrouter,
      'example/unavailable-model',
      'offline-heads-up-credential',
      upstream: 'example-upstream',
    );
    final formats = <bool>[];
    final client = MockClient((request) async {
      final nativeSchema = (jsonDecode(request.body) as Map).containsKey(
        'response_format',
      );
      formats.add(nativeSchema);
      return http.Response(
        jsonEncode({
          'error': {
            'message':
                'No endpoints found that can handle the requested parameters.',
          },
        }),
        404,
      );
    });
    addTearDown(client.close);
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => route,
      client: client,
    );
    addTearDown(detector.dispose);
    detector.setEnabled(true);
    detector.acceptFinalizedTurns([_turn(0)]);
    await detector.drain();
    expect(formats, [true, false]);
    expect(detector.items(_turn(0).meetingId), isEmpty);
    expect(detector.issue, contains('OpenRouter found no endpoint'));
    expect(detector.issue, contains(route.upstream));
    expect(detector.issue, endsWith('Try another provider route.'));
  });

  test(
    'rejects invented evidence without publishing a partial batch',
    () async {
      final detector = DesktopHeadsUp(
        workspace,
        connection: () => chat,
        client: MockClient((request) async {
          final real = replyToHeadsUp(request);
          final wire = jsonDecode(real.body) as Map;
          final message =
              ((wire['output'] as List).single['content'] as List).single
                  as Map;
          final payload = jsonDecode(message['text'] as String) as Map;
          final items = payload['items'] as List;
          items.add({
            'kind': 'action',
            'title': 'Invented quote',
            'item': null,
            'sources': [
              {'turn': 0, 'quote': 'I never said this.'},
            ],
          });
          message['text'] = jsonEncode(payload);
          return http.Response(jsonEncode(wire), 200);
        }),
      );
      addTearDown(detector.dispose);
      detector.setEnabled(true);
      detector.acceptFinalizedTurns([_turn(0)]);
      await detector.drain();
      expect(detector.items(_turn(0).meetingId), isEmpty);
      expect(
        detector.metrics(_turn(0).meetingId).single['outcome'],
        'invalid_response',
      );
    },
  );

  test('connection changes fence late results and prevent sending prior turns to the new route', () async {
    final requested = Completer<void>();
    final finish = Completer<void>();
    var current = chat;
    var calls = 0;
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => current,
      client: MockClient((request) async {
        calls++;
        if (calls == 1) {
          requested.complete();
          await finish.future;
        }
        return replyToHeadsUp(request);
      }),
    );
    addTearDown(detector.dispose);
    detector.setEnabled(true);
    detector.acceptFinalizedTurns([_turn(0)]);
    final draining = detector.drain();
    await requested.future;
    current = SessionProvider(
      LiveProvider.openai,
      'gpt-6.1-terra',
      'other-synthetic',
    );
    finish.complete();
    await draining;
    detector.acceptFinalizedTurns([_turn(3)]);
    await detector.drain();
    expect(calls, 1);
    expect(detector.items(_turn(0).meetingId), isEmpty);
    expect(detector.metrics(_turn(0).meetingId).single['outcome'], 'cancelled');

    final next = _turn(3, meeting: 'capture-1780000000999999-b');
    detector.acceptFinalizedTurns([next]);
    await detector.drain();
    expect(calls, 2);
    expect(
      detector.items(next.meetingId).single.history.last.kind,
      HeadsUpKind.action,
    );
  });

  test(
    'bounds the pending queue and each request window during a burst',
    () async {
      final widths = <int>[];
      final detector = DesktopHeadsUp(
        workspace,
        connection: () => chat,
        client: MockClient(
          (request) async => replyToHeadsUp(
            request,
            seen: (input) => widths.add((input['new_turns'] as List).length),
          ),
        ),
      );
      addTearDown(detector.dispose);
      detector.setEnabled(true);
      final neutral = _turn(6);
      detector.acceptFinalizedTurns([
        for (var i = 0; i < 30; i++)
          (
            meetingId: neutral.meetingId,
            track: neutral.track,
            epoch: neutral.epoch,
            connection: neutral.connection,
            speaker: neutral.speaker,
            startMs: i * 1000,
            endMs: i * 1000 + 300,
            text: neutral.text,
          ),
      ]);
      await detector.drain();
      expect(widths, [4, 4, 4, 4, 4, 4]);
      expect(detector.count(neutral.meetingId), 0);
      final metrics = detector.metrics(neutral.meetingId);
      expect(metrics.where((row) => row['outcome'] == 'overflow').length, 6);
      expect(metrics.where((row) => row['outcome'] == 'quiet').length, 6);
    },
  );

  test('does not count an update rolled back by a storage failure', () async {
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => chat,
      client: MockClient((request) async => replyToHeadsUp(request)),
    );
    addTearDown(detector.dispose);
    detector.setEnabled(true);
    final db = sqlite3.open(p.join(workspace.path, 'heads-up-v1.sqlite'));
    try {
      db.execute('''
        CREATE TRIGGER fail_published BEFORE INSERT ON metrics
        WHEN NEW.outcome = 'published'
        BEGIN
          SELECT RAISE(ABORT, 'synthetic storage failure');
        END;''');
    } finally {
      db.close();
    }
    final turn = _turn(0);
    detector.acceptFinalizedTurns([turn]);
    await detector.drain();
    expect(detector.items(turn.meetingId), isEmpty);
    final metric = detector.metrics(turn.meetingId).single;
    expect(metric['outcome'], 'storage_error');
    expect(metric['accepted'], 0);
  });

  testWidgets(
    'calendar review passes the stable action ID and validated fields only after user confirmation',
    (tester) async {
      final detector = DesktopHeadsUp(
        workspace,
        connection: () => chat,
        client: MockClient((request) async => replyToHeadsUp(request)),
      );
      addTearDown(detector.dispose);
      final sent = <HeadsUpCalendarDraft>[];
      final actionTurn = _turn(3);
      await tester.runAsync(() async {
        detector.setEnabled(true);
        detector.acceptFinalizedTurns([actionTurn]);
        await detector.drain();
      });
      final item = detector.items(actionTurn.meetingId).single;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showHeadsUp(
                  context,
                  detector,
                  meetingId: item.meetingId,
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
      await tester.tap(find.text('Send the agenda'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Calendar draft'));
      await tester.tap(find.text('Calendar draft'));
      await tester.pumpAndSettle();
      final confirm = find.text('Open in calendar review');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(sent, isEmpty);

      final anchor = find.byType(TextFormField);
      Future<void> enter(int index, String value) async {
        await tester.ensureVisible(anchor.at(index));
        await tester.enterText(anchor.at(index), value);
      }

      await enter(1, '2026-12-03T10:00+02:00');
      await enter(2, '2026-12-03T09:00+02:00');
      await enter(3, 'Asia/Beirut');
      await enter(4, 'one@example.test, two@example.test');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.text('End must be after start.'), findsOneWidget);

      await enter(2, '2026-12-03T11:00+02:00');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(sent.single.attendees, ['one@example.test', 'two@example.test']);
      expect(
        (
          id: sent.single.itemId,
          title: sent.single.title,
          start: sent.single.start,
          end: sent.single.end,
          timezone: sent.single.timezone,
        ),
        (
          id: item.id,
          title: 'Send the agenda',
          start: '2026-12-03T10:00+02:00',
          end: '2026-12-03T11:00+02:00',
          timezone: 'Asia/Beirut',
        ),
      );
    },
  );
  testWidgets('Open from a pop-up scrolls to an item far down the list', (
    tester,
  ) async {
    // Thirty actions: the last one starts well below the dialog's first
    // screen and its cache extent.
    const count = 30;
    FinalizedSpeechTurn turn(int i) => (
      meetingId: 'capture-1780000000000000-a',
      track: 'microphone',
      epoch: 'initial',
      connection: 1,
      speaker: 'Speaker 1',
      startMs: i * 1000,
      endMs: i * 1000 + 900,
      text: 'I will finish task number $i today.',
    );
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => chat,
      client: MockClient((request) async {
        final wire = jsonDecode(request.body) as Map;
        final input = jsonDecode(
          (wire['input'] as List).last['content'] as String,
        ) as Map;
        final turns = input['turns'] as List;
        final updates = [
          for (final id in input['new_turns'] as List)
            if (turns.singleWhere((row) => row['id'] == id) case final row)
              {
                'kind': 'action',
                'title':
                    'Task ${RegExp(r'\d+').firstMatch(row['text'] as String)![0]}',
                'item': null,
                'sources': [
                  {'turn': id, 'quote': row['text']},
                ],
              },
        ];
        return http.Response(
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
                    'text': jsonEncode({'items': updates}),
                  },
                ],
              },
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(detector.dispose);
    await tester.runAsync(() async {
      detector.setEnabled(true);
      for (var i = 0; i < count; i++) {
        detector.acceptFinalizedTurns([turn(i)]);
        await detector.drain();
      }
    });
    final meeting = turn(0).meetingId;
    final items = detector.items(meeting);
    expect(items, hasLength(count));
    // Grouped by kind, all actions keep the detector's order: the last one
    // is at the bottom of the list.
    final target = items.last;
    await tester.binding.setSurfaceSize(const Size(900, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showHeadsUp(
                context,
                detector,
                meetingId: meeting,
                focusItemId: target.id,
              ),
              child: const Text('Open review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    final title = find.text(target.history.last.title);
    expect(title, findsOneWidget);
    final box = tester.getRect(title);
    expect(
      box.top >= 0 && box.bottom <= 560,
      isTrue,
      reason: 'the focused item is scrolled into view, at $box',
    );
    expect(title.hitTestable(), findsOneWidget);
  });
}
