// Failures at the real desktop interface: a mocked model talks to a real
// DesktopController, and the real chat widgets show the outcome.
//
// Set AGP_INTERFACE_FAILURE_SCREENS to a directory to also write the PNGs in
// docs/evaluation/interface-failures. Normal runs write nothing.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse, planningSource;

const _screensEnv = 'AGP_INTERFACE_FAILURE_SCREENS';
const _surface = ValueKey('interface-failure-surface');
const _question = 'Who books the telescope room?';
const _bookingLine = 'Jon: I will book the telescope room by Tuesday.';

/// Long enough to be split into several chunks, so a citation pins a span
/// inside the transcript rather than the whole of it.
const _transcript =
    'SYNTHETIC EXPLORATION FIXTURE. No real people or meeting.\n\n'
    'Mira: The observatory open evening is Friday, November 20.\n'
    'Ana: Parking opens at six. The lower car park holds forty cars, and '
    'the overflow field is only usable if it has not rained that week.\n'
    'Mira: The shuttle from the station runs every twenty minutes until '
    'ten. We should print the timetable on the back of the flyer.\n'
    'Ana: Catering is soup and bread from the village hall kitchen. They '
    'need final numbers by the Monday before.\n'
    'Mira: Volunteers meet at five for a safety briefing. Everyone gets a '
    'red torch and a lanyard. Nobody goes on the roof without a second '
    'person.\n'
    'Ana: If it is cloudy we move to the lecture theatre and run the '
    'planetarium show twice, at seven and at eight thirty.\n'
    'Mira: The poster draft is fine apart from the date, which says the '
    'twenty-first. Please fix that before it goes to print.\n'
    'Ana: First aid is covered by the campus team until eleven.\n'
    'Mira: We still need to decide whether to invite the school group. '
    'The invitation is not approved yet.\n'
    '$_bookingLine\n'
    'Jon: Keep the budget at 300 dollars. We did not approve buying a new '
    'telescope.\n'
    'Ana: The mirror on the small reflector needs cleaning. I can do it on '
    'the Sunday before, with gloves and the proper kit.\n'
    'Mira: Signs to the dome should be lit. Last year people walked into '
    'the hedge. Ana will check the battery lanterns.\n'
    'Ana: Tickets are free but we cap the evening at one hundred and fifty '
    'people. The booking page closes on the Wednesday.\n'
    'Mira: Photographs are fine in the lobby but not in the dome during '
    'observing, because flashes ruin everyone\'s dark adaptation.\n'
    'Ana: Lost property goes to the front desk and stays there for a '
    'month.\n'
    'Mira: Next meeting is the Thursday after, same room, ten o\'clock.';

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

/// The model's final JSON reply.
http.Response _reply(String text, {List<String> cites = const []}) =>
    openAiResponse(
      message(
        jsonEncode({'answer': text, 'status': 'answered', 'citations': cites}),
      ),
    );

http.Response _search() => openAiResponse(
  call('agp_search', {'query': 'book telescope room'}, 'search'),
);

/// An OpenAI Responses reply cut off by the output limit. This is the
/// Responses form of Chat Completions' `finish_reason: length`.
http.Response _truncated(String text) => http.Response(
  jsonEncode({
    'model': 'explicit-model-id',
    'status': 'incomplete',
    'incomplete_details': {'reason': 'max_output_tokens'},
    'usage': {'input_tokens': 3000, 'output_tokens': 140},
    'output': [
      {
        'type': 'message',
        'role': 'assistant',
        'status': 'incomplete',
        'content': [
          {'type': 'output_text', 'text': text},
        ],
      },
    ],
  }),
  200,
);

/// The transcript spans a saved answer cites.
List<SourceRef> _evidence(SavedTurn turn) => [
  for (final ref in turn.answer!['evidence'] as List)
    SourceRef.fromJson(ref as Map<String, dynamic>),
];

/// The tool results the host sent back in [body].
List<Map<String, Object?>> _toolOutputs(String body) => [
  for (final item in (jsonDecode(body) as Map)['input'] as List)
    if (item is Map && item['type'] == 'function_call_output')
      jsonDecode(item['output'] as String) as Map<String, Object?>,
];

/// The handle the host gave the passage with the booking line.
String _bookingCite(String body) =>
    _toolOutputs(body)
            .expand((out) => out['passages'] as List? ?? const [])
            .cast<Map<String, Object?>>()
            .firstWhere(
              (p) => (p['text']! as String).contains(_bookingLine),
            )['cite']
        as String;

/// The model's final reply, citing the booking passage it was shown.
http.Response _bookingReply(String body) => _reply(
  'Jon will book the telescope room by Tuesday [${_bookingCite(body)}].',
  cites: [_bookingCite(body)],
);

void main() {
  final screens = Platform.environment[_screensEnv];
  if (screens == null) {
    TestWidgetsFlutterBinding.ensureInitialized();
  } else {
    _ScreenshotBinding();
  }
  setUpAll(() async {
    if (screens == null) return;
    final lato = FontLoader('Lato');
    for (final style in ['Regular', 'Semibold', 'Bold']) {
      lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
    }
    await lato.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  late Directory dir;
  late DesktopController c;
  late String transcript;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-interface-failures-');
    c = await DesktopController.open(dir);
    await c.importTranscript(
      meeting: Meeting(
        id: 'synthetic-planning',
        title: 'Synthetic • Observatory planning',
        startedAt: DateTime.utc(2026, 11, 1, 10),
        timezone: 'UTC',
      ),
      sourceId: planningSource,
      revision: 1,
      text: _transcript,
    );
    transcript = _transcript;
    c.configure(offlineProvider());
  });
  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });

  /// Runs one Send through the controller against a scripted model.
  Future<List<String>> send(
    WidgetTester tester,
    Future<http.Response> Function(int n, String body) model, {
    String question = _question,
    bool allMeetings = false,
  }) async {
    final bodies = <String>[];
    await tester.runAsync(
      () => c.ask(
        question,
        // "All meetings" in the chat's scope menu.
        useExplicitScope: allMeetings,
        client: MockClient((r) async {
          bodies.add(r.body);
          return model(bodies.length, r.body);
        }),
      ),
    );
    return bodies;
  }

  Future<void> settle(WidgetTester tester, [Finder? until]) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (until == null || until.evaluate().isNotEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();
  }

  Future<void> showChat(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: _surface,
        child: AgpApp(controller: c),
      ),
    );
    await settle(tester);
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (screens == null) return;
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byKey(_surface)) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('$screens/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
      image.dispose();
    });
  }

  /// Opens the turn's only citation in the Evidence Inspector.
  Future<void> openCitation(WidgetTester tester) async {
    await tester.tap(find.text('Sources (1)'));
    await settle(tester, find.textContaining(_bookingLine));
  }

  group('1. malformed tool call', () {
    for (final kind in ['invalid JSON', 'wrong schema']) {
      testWidgets('$kind gets invalid_arguments, then a cited answer', (
        tester,
      ) async {
        final bodies = await send(tester, (n, body) async {
          return switch (n) {
            1 => openAiResponse(
              kind == 'invalid JSON'
                  ? {
                      ...call('agp_search', {}, 'bad'),
                      'arguments': '{"query": "telescope',
                    }
                  : call('agp_search', {'query': 42}, 'bad'),
            ),
            2 => _search(),
            _ => _bookingReply(body),
          };
        });

        // The host told the model what was wrong, and the model recovered.
        expect(bodies, hasLength(3));
        expect(_toolOutputs(bodies[1]).single['error'], 'invalid_arguments');
        final turn = c.turns.single;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(turn.answer!['recoveredErrors'], 1);
        expect(
          turn.answer!['text'],
          'Jon will book the telescope room by Tuesday [1].',
        );

        // The saved citation reopens the exact transcript span.
        final ref = _evidence(turn).single;
        expect(ref.sourceId, planningSource);
        expect(ref.revision, 1);
        final span = transcript.substring(ref.startUtf16!, ref.endUtf16!);
        expect(span, contains(_bookingLine));
        expect(
          ref.startUtf16! > 0 || ref.endUtf16! < transcript.length,
          isTrue,
          reason: 'the citation pins a span, not the whole transcript',
        );
        // It is the passage the model was shown and cited.
        final cite = _bookingCite(bodies[2]);
        final shown = (_toolOutputs(bodies[2]).last['passages'] as List)
            .cast<Map<String, Object?>>()
            .singleWhere((p) => p['cite'] == cite);
        expect(shown['text'], span);
        final reopened = (await tester.runAsync(
          () => readSavedExcerpt(c.memory, ref),
        ))!;
        expect(reopened.excerpt.text, span);
        expect(reopened.newerRevision, isFalse);

        // The user sees the answer, and the citation opens that span.
        await showChat(tester);
        expect(
          find.textContaining('Jon will book the telescope room by Tuesday'),
          findsWidgets,
        );
        expect(find.byType(OutlinedButton), findsNothing);
        await openCitation(tester);
        expect(find.textContaining(_bookingLine), findsWidgets);
        expect(find.textContaining('Historical citation'), findsNothing);
        // The reply footer counts the recovered mistake.
        final footerModel = find
            .descendant(
              of: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics &&
                    (widget.properties.label ?? '').startsWith(
                      'Model details: ',
                    ),
              ),
              matching: find.byType(IconButton),
            )
            .first;
        await tester.tap(footerModel);
        await settle(tester);
        expect(find.textContaining('1 recovered mistake'), findsOneWidget);
        if (kind == 'invalid JSON') {
          await capture(tester, '01-malformed-tool-call');
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('2. fabricated citation', () {
    testWidgets('S99 is refused, and the corrected answer is saved', (
      tester,
    ) async {
      final bodies = await send(tester, (n, body) async {
        if (n == 1) return _search();
        final cite = _bookingCite(body);
        return n == 2
            ? _reply(
                'Jon books the room [$cite]. The budget is 900 dollars [S99].',
                cites: [cite, 'S99'],
              )
            : _reply('Jon books the room [$cite].', cites: [cite]);
      });
      expect(bodies, hasLength(3));
      expect(bodies[2], contains('citation handles you were not given'));
      final turn = c.turns.single;
      expect(turn.status, RunStatus.succeeded);
      expect(turn.answer!['text'], 'Jon books the room [1].');
      expect(turn.answer!['citationOrder'], [_bookingCite(bodies[2])]);
      expect(_evidence(turn).single.sourceId, planningSource);
      expect(turn.limitations, isEmpty);

      await showChat(tester);
      expect(find.textContaining('Jon books the room'), findsWidgets);
      expect(find.textContaining('900'), findsNothing);
      expect(find.text('Sources (1)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('S99 that never goes away is stripped and disclosed', (
      tester,
    ) async {
      final bodies = await send(tester, (n, body) async {
        if (n == 1) return _search();
        final cite = _bookingCite(body);
        return _reply(
          'Jon books the room [$cite]. The budget is 900 dollars [S99].',
          cites: [cite, 'S99'],
        );
      });
      // The host asked again until its recovery budget ran out.
      expect(bodies.length, greaterThan(2));
      expect(bodies.last, contains('citation handles you were not given'));
      final turn = c.turns.single;
      expect(turn.status, RunStatus.succeeded);
      // The invented claim is no longer cited, so it is not a full answer.
      expect(turn.answer!['status'], 'partial');
      // No saved citation points at a span the model was never shown.
      expect(turn.answer!['citationOrder'], [_bookingCite(bodies.last)]);
      expect(_evidence(turn).map((ref) => ref.sourceId), [planningSource]);
      expect(turn.encodedAnswer, isNot(contains('S99')));
      expect(
        turn.answer!['text'],
        'Jon books the room [1]. The budget is 900 dollars.',
      );
      const disclosure =
          'Removed 1 citation(s) to evidence the assistant was not shown.';
      expect(turn.limitations, [disclosure]);

      // The uncited claim stays, but the user is told why it has no source.
      await showChat(tester);
      expect(find.text(disclosure), findsOneWidget);
      expect(find.text('Sources (1)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('3. empty or truncated final reply', () {
    testWidgets('an empty reply every time fails with Try again', (
      tester,
    ) async {
      final bodies = await send(
        tester,
        (n, _) async => openAiResponse(message('')),
      );
      expect(bodies.length, greaterThan(1));
      final turn = c.turns.single;
      expect(turn.status, RunStatus.failed);
      expect(turn.reason, 'model_protocol');
      expect(turn.encodedAnswer, isEmpty);
      expect(c.canRetry(turn.runId), isTrue);

      await showChat(tester);
      expect(find.text(turn.failureDescription), findsOneWidget);
      final tryAgain = find.widgetWithText(OutlinedButton, 'Try again');
      expect(tryAgain, findsOneWidget);

      // Try again recovers once the provider answers properly.
      await tester.runAsync(
        () => c.retry(
          turn.runId,
          client: MockClient(
            (_) async => _reply('Jon will book the telescope room.'),
          ),
        ),
      );
      expect(c.turns.single.status, RunStatus.succeeded);
      await settle(tester);
      expect(tryAgain, findsNothing);
      expect(find.text('Jon will book the telescope room.'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a reply cut off once is asked again and repaired', (
      tester,
    ) async {
      final bodies = await send(
        tester,
        (n, _) async => n == 1
            ? _truncated('{"answer":"Jon will book the tele')
            : _reply('Jon will book the telescope room.'),
      );
      expect(bodies, hasLength(2));
      expect(bodies[1], contains('Your reply was cut off'));
      final turn = c.turns.single;
      expect(turn.status, RunStatus.succeeded);
      expect(turn.answer!['status'], 'answered');
      expect(turn.answer!['text'], 'Jon will book the telescope room.');
      expect(turn.answer!['recoveredErrors'], 1);
    });

    testWidgets('a reply cut off every time is saved only as partial', (
      tester,
    ) async {
      const fragment = '{"answer":"Jon will book the tele';
      await send(tester, (n, _) async => _truncated(fragment));
      final turn = c.turns.single;
      // Never saved as a complete, cited answer.
      expect(turn.answer!['status'], 'partial');
      expect(_evidence(turn), isEmpty);
      expect(turn.answer!['citationOrder'], isEmpty);
      const note = 'The reply had no verified structure or citations.';
      expect(turn.limitations, [note]);
      // Only the readable part of the answer is kept, not the raw JSON.
      expect(turn.status, RunStatus.succeeded);
      expect(turn.answer!['text'], 'Jon will book the tele');

      // A second question whose replies are all empty fails instead.
      await send(
        tester,
        (n, _) async => openAiResponse(message('')),
        question: 'When is the open evening?',
      );
      final empty = c.turns.last;
      expect(empty.status, RunStatus.failed);
      expect(empty.encodedAnswer, isEmpty);

      await showChat(tester);
      expect(find.text(note), findsOneWidget);
      expect(find.textContaining('Jon will book the tele'), findsWidgets);
      expect(find.textContaining('{"answer"'), findsNothing);
      expect(find.textContaining('Sources ('), findsNothing);
      expect(find.text(empty.failureDescription), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Try again'), findsOneWidget);
      await capture(tester, '03-truncated-reply');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('4. stale state: meeting deleted mid-answer', () {
    testWidgets('the answer is withheld, and Try again works after '
        're-import', (tester) async {
      final meeting = c.meetings.single;
      Future<void>? deletion;
      final bodies = await send(tester, (n, body) async {
        if (n == 1) return _search();
        // The user deletes the meeting while the model writes its reply.
        deletion = c.deleteMeeting(meeting.id);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return _bookingReply(body);
      });
      await tester.runAsync(() => deletion!);
      expect(bodies, hasLength(2));
      expect(c.meetings, isEmpty);
      final turn = c.turns.single;
      expect(turn.status, RunStatus.cancelled);
      expect(turn.reason, 'evidence_withdrawn');
      // Nothing was published.
      expect(turn.encodedAnswer, isEmpty);
      expect(turn.answer, isNull);
      expect(c.canRetry(turn.runId), isTrue);

      await showChat(tester);
      const withheld =
          'A meeting the answer relied on was deleted or excluded while '
          'answering, so the answer was withheld.';
      expect(find.text(withheld), findsOneWidget);
      expect(find.text('Answer cancelled.'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Try again'), findsOneWidget);
      await capture(tester, '04-source-deleted');

      // Import the transcript again, then Try again.
      const reimported = 'synthetic-planning-transcript-reimported';
      await tester.runAsync(() async {
        await c.importTranscript(
          meeting: Meeting(
            id: 'synthetic-planning-reimported',
            title: meeting.title,
            startedAt: meeting.startedAt,
            timezone: meeting.timezone,
          ),
          sourceId: reimported,
          revision: 1,
          text: transcript,
        );
        var n = 0;
        await c.retry(
          turn.runId,
          client: MockClient(
            (r) async => ++n == 1 ? _search() : _bookingReply(r.body),
          ),
        );
      });
      final retried = c.turns.single;
      expect(retried.runId, turn.runId);
      expect(retried.status, RunStatus.succeeded, reason: retried.reason);
      expect(_evidence(retried).single.sourceId, reimported);
      await settle(tester);
      expect(find.text(withheld), findsNothing);
      expect(find.text('Sources (1)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('4b. deletion and Stop race the answer', () {
    testWidgets('a deletion while the answer commits withholds it', (
      tester,
    ) async {
      final meeting = c.meetings.single;
      Future<void>? deletion;
      c.beforeAnswerCommit = () async {
        c.beforeAnswerCommit = null;
        // The publication holds the archive transaction. A deletion started
        // outside it must still stop the answer before it commits.
        deletion = Zone.root.run(() => c.deleteMeeting(meeting.id));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      };
      // "All meetings": the answer depends on the meeting only through the
      // passage it was shown.
      await send(
        tester,
        (n, body) async => n == 1 ? _search() : _bookingReply(body),
        allMeetings: true,
      );
      await tester.runAsync(() => deletion!);
      expect(c.meetings, isEmpty);
      final turn = c.turns.single;
      expect(turn.status, RunStatus.cancelled);
      expect(turn.reason, 'evidence_withdrawn');
      // The chat saved no answer.
      expect(turn.encodedAnswer, isEmpty);
      expect(turn.answer, isNull);
    });

    for (final (first, then) in [
      ('Stop', 'deletion'),
      ('Stop', 'retention expiry'),
      ('deletion', 'Stop'),
    ]) {
      testWidgets('$first, then $then, keeps the first reason', (tester) async {
        final meeting = c.meetings.single;
        Future<void>? deletion;
        void act(String what) => switch (what) {
          'Stop' => c.cancel(),
          _ => deletion = c.deleteMeeting(
            meeting.id,
            byRetention: what == 'retention expiry',
          ),
        };
        await send(tester, (n, body) async {
          if (n == 1) return _search();
          act(first);
          act(then);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return _bookingReply(body);
        });
        await tester.runAsync(() => deletion!);
        final turn = c.turns.single;
        expect(turn.status, RunStatus.cancelled);
        expect(turn.answer, isNull);
        final stopped = first == 'Stop';
        expect(turn.reason, stopped ? 'cancelled' : 'evidence_withdrawn');

        await showChat(tester);
        expect(
          find.text('Answer cancelled.'),
          stopped ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('5. stale state: transcript revised mid-answer', () {
    testWidgets('the citation stays on the cited revision and says so', (
      tester,
    ) async {
      Object? userEdit;
      final bodies = await send(tester, (n, body) async {
        if (n == 1) return _search();
        // The edit dialog cannot change a transcript while Duo answers.
        try {
          await c.changeTranscript(
            (await c.memory.readSource(planningSource))!.input,
            text: transcript.replaceFirst('Jon: I will', 'Mira: I will'),
            reason: 'Speaker fix',
          );
        } on ArgumentError catch (e) {
          userEdit = e;
        }
        // A background writer (live transcription) supersedes revision 1.
        final first = (await c.memory.readSource(planningSource))!.input;
        await c.memory.ingest(
          SourceInput(
            eventId: 'revision-2',
            sourceId: planningSource,
            revision: 2,
            kind: SourceKind.transcript,
            finalized: true,
            content: transcript.replaceFirst('Tuesday', 'Wednesday'),
            recordedAt: first.recordedAt,
            ingestedAt: DateTime.now().toUtc(),
            meetingId: first.meetingId,
            reason: 'Late correction',
          ),
        );
        return _bookingReply(body);
      });
      expect(bodies, hasLength(2));
      expect(
        userEdit,
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          'Wait for current workspace work to finish.',
        ),
      );
      final turn = c.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final ref = _evidence(turn).single;
      expect(ref.revision, 1);
      expect(ref.historical, isTrue);
      final reopened = (await tester.runAsync(
        () => readSavedExcerpt(c.memory, ref),
      ))!;
      expect(reopened.excerpt.text, contains(_bookingLine));
      expect(reopened.newerRevision, isTrue);

      await showChat(tester);
      await openCitation(tester);
      expect(find.textContaining('Historical citation'), findsOneWidget);
      expect(find.textContaining('by Wednesday'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
