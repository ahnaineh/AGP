import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/desktop_integrations.dart';
import 'package:agp/ui/heads_up/heads_up_card.dart';
import 'package:agp/ui/heads_up/heads_up_follow_up.dart';
import 'package:agp/ui/heads_up/heads_up_popups.dart';
import 'package:agp/ui/heads_up/heads_up_style.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _now =
    'capture-${DateTime.utc(2026, 12, 7, 10).microsecondsSinceEpoch}-b';
final _before =
    'capture-${DateTime.utc(2026, 11, 30, 10).microsecondsSinceEpoch}-a';

FinalizedSpeechTurn _turn(
  String text, {
  String? meeting,
  int at = 12000,
  String speaker = 'Speaker 1',
}) => (
  meetingId: meeting ?? _now,
  track: 'microphone',
  epoch: 'initial',
  connection: 1,
  speaker: speaker,
  startMs: at,
  endMs: at + 4000,
  text: text,
);

HeadsUpItem _item(
  String id,
  HeadsUpKind kind,
  String title,
  List<FinalizedSpeechTurn> turns, {
  Map<String, Object?>? facts,
}) => (
  id: id,
  meetingId: _now,
  editedTitle: null,
  dismissed: false,
  history: [
    (
      kind: kind,
      title: title,
      evidence: [for (final turn in turns) (turn: turn, quote: turn.text)],
      action: facts == null ? null : (name: kind.name, args: facts),
    ),
  ],
);

final _newKinds = [
  _item(
    'past',
    HeadsUpKind.pastConflict,
    'Beta launch: Friday or Monday',
    [
      _turn('Final call: we launch the beta on Monday instead.', at: 64000),
      _turn(
        'We agreed to launch the beta on Friday.',
        meeting: _before,
        at: 302000,
      ),
    ],
    facts: {
      'item': 'a',
      'earlier_item': 'b',
      'earlier_meeting': _before,
      'earlier_title': 'Launch the beta on Friday',
    },
  ),
  _item(
    'clash',
    HeadsUpKind.clash,
    'Clashes with “Budget call”',
    [_turn('Agreed: design review Wednesday 2 to 2:30.', at: 125000)],
    facts: {
      'item': 'c',
      'event_title': 'Budget call',
      'event_start': '2026-12-09T12:15:00.000Z',
      'event_end': '2026-12-09T13:00:00.000Z',
    },
  ),
  _item(
    'deadline',
    HeadsUpKind.deadline,
    'Send the agenda to Sam',
    [_turn("I'll send the agenda to Sam by Friday.", at: 188000)],
    facts: {
      'item': 'd',
      'owner': 'Ali',
      'due': '2026-12-11',
      'time_zone': 'Asia/Beirut',
      'yours': true,
    },
  ),
  _item(
    'question',
    HeadsUpKind.question,
    'Who owns the vendor contract?',
    [_turn('Who owns the vendor contract?', at: 240000, speaker: 'Speaker 2')],
    facts: {'asked_by': 'Speaker 2'},
  ),
  _item(
    'prep',
    HeadsUpKind.prep,
    '2 open items for “Quarterly planning”',
    [
      _turn('Sam will send the budget numbers.', meeting: _before, at: 50000),
      _turn('Who signs off the hiring plan?', meeting: _before, at: 90000),
    ],
    facts: {
      'event_title': 'Quarterly planning',
      'event_start': '2026-12-08T08:00:00.000Z',
      'titles': ['Send the budget numbers', 'Hiring plan sign-off'],
    },
  ),
];

Widget _app(Widget child, {Brightness brightness = Brightness.light}) {
  final tokens = AgpPalettes.warmEditorial.tokensFor(brightness);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAgpThemeData(tokens: tokens),
    home: MediaQuery(
      data: const MediaQueryData(
        size: Size(1000, 760),
        disableAnimations: true,
      ),
      child: Scaffold(backgroundColor: tokens.canvas, body: child),
    ),
  );
}

Future<void> _loadFont(WidgetTester tester) => tester.runAsync(() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  final lato = FontLoader('Lato');
  for (final weight in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(read('assets/fonts/Lato-$weight.ttf'));
  }
  await lato.load();
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final icons = File(
    '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  }
});

/// Writes a PNG of [key] when AGP_HEADS_UP_SCREENS names a directory.
Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final dir = Platform.environment['AGP_HEADS_UP_SCREENS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('heads-up-ui-'));
  tearDown(() => workspace.deleteSync(recursive: true));

  test('every new kind has its own style, group and fact line', () {
    final tokens = AgpPalettes.warmEditorial.tokensFor(Brightness.light);
    final labels = {
      for (final kind in HeadsUpKind.values)
        HeadsUpKindStyle.of(kind, tokens).label,
    };
    expect(labels, hasLength(HeadsUpKind.values.length));
    expect(headsUpKindOrder.toSet(), HeadsUpKind.values.toSet());
    expect(
      headsUpDetectedKinds,
      isNot(contains(HeadsUpKind.deadline)),
      reason: 'The live detector schema keeps its five kinds.',
    );
    expect(headsUpFactLine(_newKinds[2]), 'Owner Ali · Due 2026-12-11 · Yours');
    expect(headsUpFactLine(_newKinds[0]), 'Earlier: Launch the beta on Friday');
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'the list shows the new kinds and their actions ($brightness)',
      (tester) async {
        await _loadFont(tester);
        await tester.binding.setSurfaceSize(const Size(760, 1700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final boundary = GlobalKey();
        final opened = <String>[];
        final done = <String>[];
        await tester.pumpWidget(
          _app(
            brightness: brightness,
            RepaintBoundary(
              key: boundary,
              child: Builder(
                builder: (context) => ColoredBox(
                  color: AgpThemeTokens.of(context).canvas,
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: headsUpListChildren(
                      context: context,
                      items: _newKinds,
                      grouping: HeadsUpGrouping.kind,
                      card: (item) => HeadsUpItemCard(
                        key: ValueKey(item.id),
                        item: item,
                        status: item.id == 'deadline'
                            ? HeadsUpStatus.fresh
                            : HeadsUpStatus.seen,
                        draft: headsUpCalendarFields(item),
                        state: (
                          done: false,
                          snoozedUntil: null,
                          remindAt: null,
                        ),
                        onToggleDone: () => done.add(item.id),
                        onSnooze: (_) {},
                        onRemind: (_) {},
                        onSlackDraft: () {},
                        onOpenMeeting: (id, _) => opened.add(id),
                        onToggleDismiss: () {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        for (final label in [
          'BEFORE YOUR MEETINGS',
          'CONFLICTS WITH EARLIER MEETINGS',
          'CALENDAR CLASHES',
          'DEADLINES',
          'OPEN QUESTIONS',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('Owner Ali · Due 2026-12-11 · Yours'), findsOneWidget);
        // Both quotes of the conflict and the two prep quotes open meetings.
        expect(find.text('Open in meeting'), findsNWidgets(4));
        await tester.tap(find.text('Open in meeting').at(1));
        expect(opened, isNotEmpty);
        await tester.tap(find.text('Mark done').first);
        expect(done, hasLength(1));
        expect(find.text('Slack follow-up'), findsNWidgets(5));
        expect(find.text('Remind me'), findsNWidgets(5));
        await tester.tap(find.text('Snooze').first);
        await tester.pump();
        expect(find.text('Tomorrow 09:00'), findsOneWidget);
        await tester.tapAt(Offset.zero);
        await tester.pump();
        await _capture(
          tester,
          boundary,
          'heads-up-new-kinds-${brightness.name}',
        );
      },
    );
  }

  testWidgets('a stored item resurfaces as a pop-up and can be marked done', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 8, 9);
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => null,
      clock: () => now,
    );
    addTearDown(detector.dispose);
    final item = detector.debugInsert(_newKinds[2]);
    detector.remindAt(item, now.add(const Duration(minutes: 5)));
    final finished = <HeadsUpItem>[];
    await tester.pumpWidget(
      _app(
        HeadsUpPopupStack(
          listenable: detector,
          meeting: () => null,
          items: detector.items,
          reminders: detector.takeReminders,
          onOpen: (_) {},
          onDone: finished.add,
          onSnooze: (_) {},
        ),
      ),
    );
    expect(find.byType(HeadsUpPopupCard), findsNothing);
    await tester.runAsync(() async {
      now = now.add(const Duration(minutes: 6));
      await detector.checkReminders();
    });
    await tester.pump();
    expect(find.text('HEADS UP · REMINDER · DEADLINE'), findsOneWidget);
    expect(find.text('Owner Ali · Due 2026-12-11 · Yours'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(finished.single.id, item.id);
    expect(find.byType(HeadsUpPopupCard), findsNothing);
  });

  testWidgets('reminders found before the pop-ups mount still show once', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 8, 9);
    final detector = DesktopHeadsUp(
      workspace,
      connection: () => null,
      clock: () => now,
    );
    final item = detector.debugInsert(_newKinds[2]);
    detector.remindAt(item, now.subtract(const Duration(minutes: 1)));
    // The scheduler's first pass never runs inside the caller's frame.
    detector.startReminders(every: const Duration(hours: 1));
    expect(detector.reminders, isEmpty);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.runAsync(detector.checkReminders);
    expect(detector.reminders, hasLength(1));

    Widget stack(Key key) => _app(
      HeadsUpPopupStack(
        key: key,
        listenable: detector,
        meeting: () => null,
        items: detector.items,
        reminders: detector.takeReminders,
        onOpen: (_) {},
      ),
    );
    await tester.pumpWidget(stack(const ValueKey(1)));
    expect(find.text('HEADS UP · REMINDER · DEADLINE'), findsOneWidget);
    // A remounted stack does not repeat it.
    await tester.pumpWidget(stack(const ValueKey(2)));
    expect(find.byType(HeadsUpPopupCard), findsNothing);
    await tester.pump(const Duration(seconds: 9));
    // Stops the scheduler timer before the test ends.
    detector.dispose();
  });

  group('Slack follow-up', () {
    Future<List<SlackMessageAction>> run(
      WidgetTester tester, {
      required bool autoAccept,
      required Future<void> Function() act,
    }) async {
      final detector = DesktopHeadsUp(workspace, connection: () => null);
      final integrations = DesktopIntegrations(workspace);
      addTearDown(() {
        detector.dispose();
        integrations.dispose();
      });
      final sent = <SlackMessageAction>[];
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showHeadsUpSlackFollowUp(
                context,
                detector: detector,
                item: _newKinds[2],
                integrations: integrations,
                autoAccept: autoAccept,
                draft: Future.value('Sam, the agenda is coming Friday.'),
                send: (action) async {
                  sent.add(action);
                  return const IntegrationReceipt(
                    outcome: IntegrationOutcome.sent,
                  );
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Sam, the agenda is coming Friday.'),
        findsOneWidget,
        reason: 'Duo fills in its draft.',
      );
      await tester.enterText(
        find.byKey(const ValueKey('heads-up-slack-channel')),
        'C0123456789',
      );
      await tester.pump();
      await act();
      await tester.pump();
      return sent;
    }

    testWidgets('Ask me: Cancel sends nothing', (tester) async {
      final sent = await run(
        tester,
        autoAccept: false,
        act: () async {
          expect(find.text('Review'), findsOneWidget);
          expect(
            find.text('You review the exact message before it is sent.'),
            findsOneWidget,
          );
          await tester.tap(find.text('Cancel'));
        },
      );
      expect(sent, isEmpty);
    });

    testWidgets('Auto-accept: Send posts the edited message', (tester) async {
      final sent = await run(
        tester,
        autoAccept: true,
        act: () async {
          await tester.enterText(
            find.byKey(const ValueKey('heads-up-slack-text')),
            'Sam, agenda on Friday.',
          );
          await tester.pump();
          await tester.tap(find.text('Send'));
        },
      );
      expect(sent.single.target, 'C0123456789');
      expect(sent.single.text, 'Sam, agenda on Friday.');
    });
  });
}
