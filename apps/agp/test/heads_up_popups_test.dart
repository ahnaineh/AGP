import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/ui/duo/duo_mark.dart';
import 'package:agp/ui/heads_up/heads_up_card.dart';
import 'package:agp/ui/heads_up/heads_up_popups.dart';
import 'package:agp/ui/heads_up/heads_up_style.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _meeting = 'capture-1';

FinalizedSpeechTurn _turn(
  String text, {
  int at = 12000,
  String speaker = 'Speaker 1',
}) => (
  meetingId: _meeting,
  track: 'microphone',
  epoch: 'initial',
  connection: 1,
  speaker: speaker,
  startMs: at,
  endMs: at + 2400,
  text: text,
);

HeadsUpRevision _revision(
  HeadsUpKind kind,
  String title,
  List<(String, int, String)> quotes, {
  HeadsUpAction? action,
}) => (
  kind: kind,
  title: title,
  action: action,
  evidence: [
    for (final (text, at, speaker) in quotes)
      (turn: _turn(text, at: at, speaker: speaker), quote: text),
  ],
);

HeadsUpItem _item(
  String id,
  List<HeadsUpRevision> history, {
  bool dismissed = false,
  String? editedTitle,
}) => (
  id: id,
  meetingId: _meeting,
  editedTitle: editedTitle,
  dismissed: dismissed,
  history: history,
);

HeadsUpItem _simple(
  String id,
  HeadsUpKind kind,
  String title, {
  String quote = 'We should do it.',
  int at = 12000,
}) => _item(id, [
  _revision(kind, title, [(quote, at, 'Speaker 1')]),
]);

/// The meeting fixture used for the list renders: one item of every kind.
final _everyKind = <HeadsUpItem>[
  _item('conflict', [
    _revision(HeadsUpKind.conflict, 'Venue date needs confirmation', [
      ('The venue is booked for Monday.', 64000, 'Maya'),
      ('My confirmation says Tuesday.', 71000, 'Omar'),
    ]),
  ]),
  _item('corrected', [
    _revision(HeadsUpKind.agreed, 'Launch review on Friday', [
      ('Yes, Friday works for the launch review.', 20000, 'Omar'),
    ]),
    _revision(HeadsUpKind.corrected, 'Launch review moved to Monday', [
      ('Correction, the launch review is Monday.', 52000, 'Maya'),
    ]),
  ]),
  _item('agreed', [
    _revision(HeadsUpKind.agreed, 'Ship the beta to ten customers', [
      ('Agreed, we ship the beta to ten customers.', 33000, 'Lina'),
    ]),
  ]),
  _item('action', [
    _revision(HeadsUpKind.action, 'Send the agenda to everyone', [
      ('I will send the agenda to everyone tonight.', 41000, 'Omar'),
    ]),
  ]),
  _item('proposal', [
    _revision(HeadsUpKind.proposal, 'Try a shorter stand-up', [
      ('Maybe we could try a fifteen minute stand-up.', 88000, 'Lina'),
    ]),
  ]),
];

class _Source extends ChangeNotifier {
  String? meeting = _meeting;
  List<HeadsUpItem> items = [];

  void set(List<HeadsUpItem> next) {
    items = next;
    notifyListeners();
  }

  void stop() {
    meeting = null;
    notifyListeners();
  }
}

Widget _app(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool reduceMotion = false,
  Size size = const Size(1000, 760),
}) {
  final tokens = AgpPalettes.warmEditorial.tokensFor(brightness);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAgpThemeData(tokens: tokens),
    home: MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: reduceMotion),
      child: Scaffold(backgroundColor: tokens.canvas, body: child),
    ),
  );
}

Widget _stack(
  _Source source, {
  List<HeadsUpItem>? opened,
  List<HeadsUpItem>? dismissed,
  List<HeadsUpItem>? calendar,
}) => Stack(
  children: [
    // Stand-in for the bottom-centre recording pill.
    const Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.all(16),
        child: SizedBox(
          key: ValueKey('recording-controls'),
          width: 320,
          height: 48,
        ),
      ),
    ),
    Positioned(
      top: 12,
      right: 16,
      left: 16,
      bottom: 96,
      child: Align(
        alignment: Alignment.topRight,
        child: HeadsUpPopupStack(
          listenable: source,
          meeting: () => source.meeting,
          items: (meeting) => meeting == source.meeting ? source.items : [],
          onOpen: (item) => opened?.add(item),
          onDismiss: (item) => dismissed?.add(item),
          onCalendarDraft: (item) => calendar?.add(item),
        ),
      ),
    ),
  ],
);

Finder _popups() => find.byType(HeadsUpPopupCard);

Future<void> _loadFont(WidgetTester tester) => tester.runAsync(() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  final lato = FontLoader('Lato');
  for (final weight in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(read('assets/fonts/Lato-$weight.ttf'));
  }
  await lato.load();
  // Material icons ship with the Flutter SDK, not the app.
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final icons = File(
    '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  }
  await (FontLoader(
    'DejaVu Sans',
  )..addFont(read('assets/fonts/DejaVuSans.ttf'))).load();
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
  group('HeadsUpChangeTracker', () {
    test('baselines a meeting, then reports new and revised items', () {
      final tracker = HeadsUpChangeTracker();
      final first = _simple('a', HeadsUpKind.proposal, 'Book the venue');
      expect(tracker.update(_meeting, [first]), isEmpty);
      final revised = _item('a', [
        ...first.history,
        _revision(HeadsUpKind.agreed, 'Book the venue', [
          ('Yes, book it.', 15000, 'Speaker 2'),
        ]),
      ]);
      final added = _simple('b', HeadsUpKind.action, 'Send the agenda');
      final changes = tracker.update(_meeting, [added, revised]);
      expect(changes.map((c) => (c.item.id, c.updated)), [
        ('a', true),
        ('b', false),
      ]);
      expect(tracker.update(_meeting, [added, revised]), isEmpty);
      final dismissed = _simple('c', HeadsUpKind.action, 'Dismissed');
      expect(
        tracker.update(_meeting, [
          _item(dismissed.id, dismissed.history, dismissed: true),
          added,
          revised,
        ]),
        isEmpty,
      );
    });
  });

  testWidgets('a pop-up appears with Duo when a new item arrives', (
    tester,
  ) async {
    final source = _Source();
    await tester.pumpWidget(_app(_stack(source)));
    expect(_popups(), findsNothing);

    source.set([
      _simple(
        'decision',
        HeadsUpKind.agreed,
        'Ship the beta to ten customers',
        quote: 'Agreed, we ship the beta to ten customers.',
      ),
    ]);
    await tester.pump();
    expect(_popups(), findsOneWidget);
    expect(find.text('Ship the beta to ten customers'), findsOneWidget);
    expect(find.text('HEADS UP · DECISION'), findsOneWidget);
    expect(
      find.textContaining('Agreed, we ship the beta', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _popups(),
        matching: find.byWidgetPredicate(
          (w) => w is DuoMark && w.pose == DuoPose.headsUp,
        ),
      ),
      findsOneWidget,
    );

    // A new revision of the same item replaces its card and says so.
    source.set([
      _item('decision', [
        ...source.items.single.history,
        _revision(HeadsUpKind.corrected, 'Ship the beta to twelve customers', [
          ('Correction, twelve customers.', 30000, 'Speaker 2'),
        ]),
      ]),
    ]);
    await tester.pump();
    expect(_popups(), findsOneWidget);
    expect(find.text('HEADS UP · UPDATED · CORRECTION'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('pop-ups hide after 8 s unless hovered', (tester) async {
    final source = _Source();
    await tester.pumpWidget(_app(_stack(source)));
    source.set([_simple('a', HeadsUpKind.action, 'Send the agenda')]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    expect(_popups(), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(_popups(), findsNothing);

    source.set([
      ...source.items,
      _simple('b', HeadsUpKind.conflict, 'Venue date needs confirmation'),
    ]);
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(_popups()));
    await tester.pump(const Duration(seconds: 20));
    expect(_popups(), findsOneWidget, reason: 'hovering keeps it open');
    await mouse.moveTo(const Offset(5, 700));
    await tester.pump(const Duration(seconds: 9));
    expect(_popups(), findsNothing);
  });

  testWidgets('a card keeps its 8 s timer when newer cards stack above it', (
    tester,
  ) async {
    final source = _Source();
    await tester.pumpWidget(_app(_stack(source)));
    source.set([_simple('a', HeadsUpKind.action, 'Send the agenda')]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    // A newer card lands on top and pushes the first one down a slot.
    source.set([
      ...source.items,
      _simple('b', HeadsUpKind.conflict, 'Venue date needs confirmation'),
    ]);
    await tester.pump();
    expect(_popups(), findsNWidgets(2));
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Send the agenda'), findsNothing);
    expect(find.text('Venue date needs confirmation'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(_popups(), findsNothing);
  });

  testWidgets('Open, Dismiss and Calendar draft act on the item', (
    tester,
  ) async {
    final source = _Source();
    final opened = <HeadsUpItem>[];
    final dismissed = <HeadsUpItem>[];
    final calendar = <HeadsUpItem>[];
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        _stack(
          source,
          opened: opened,
          dismissed: dismissed,
          calendar: calendar,
        ),
      ),
    );
    source.set([
      _simple('proposal', HeadsUpKind.proposal, 'Try a shorter stand-up'),
      _simple('action', HeadsUpKind.action, 'Send the agenda'),
      _simple('agreed', HeadsUpKind.agreed, 'Ship the beta'),
    ]);
    await tester.pump();
    expect(_popups(), findsNWidgets(3));
    // Proposals cannot become calendar events.
    expect(find.text('Calendar draft'), findsNWidgets(2));

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(HeadsUpPopupCard, 'Send the agenda'),
        matching: find.text('Open'),
      ),
    );
    await tester.pump();
    expect(opened.single.id, 'action');
    expect(find.text('Send the agenda'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(HeadsUpPopupCard, 'Ship the beta'),
        matching: find.text('Calendar draft'),
      ),
    );
    await tester.pump();
    expect(calendar.single.id, 'agreed');

    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    expect(dismissed.single.id, 'proposal');
    expect(_popups(), findsNothing);
  });

  testWidgets('at most three pop-ups show, away from the recording controls', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = _Source();
    await tester.pumpWidget(_app(_stack(source)));
    source.set([
      for (var i = 0; i < 5; i++)
        _simple('item-$i', HeadsUpKind.action, 'Follow-up $i', at: i * 1000),
    ]);
    await tester.pump();
    expect(_popups(), findsNWidgets(3));
    expect(find.text('+2 more · Review all'), findsOneWidget);

    final controls = tester.getRect(
      find.byKey(const ValueKey('recording-controls')),
    );
    for (final card in tester.widgetList(_popups())) {
      final rect = tester.getRect(find.byWidget(card));
      expect(rect.overlaps(controls), isFalse);
    }

    // Closing one brings the next queued item in.
    await tester.tap(find.byTooltip('Hide').first);
    await tester.pump();
    expect(_popups(), findsNWidgets(3));
    expect(find.text('+1 more · Review all'), findsOneWidget);

    // A short window shows fewer cards rather than covering the controls.
    await tester.binding.setSurfaceSize(const Size(1000, 420));
    await tester.pump();
    expect(_popups(), findsOneWidget);
    expect(find.text('+3 more · Review all'), findsOneWidget);
    final pill = tester.getRect(
      find.byKey(const ValueKey('recording-controls')),
    );
    expect(tester.getRect(_popups()).overlaps(pill), isFalse);
    await tester.binding.setSurfaceSize(const Size(1000, 760));
    await tester.pump();

    // Stopping the recording clears the stack.
    source.stop();
    await tester.pump();
    expect(_popups(), findsNothing);
  });

  testWidgets('reduced motion shows pop-ups without animating', (tester) async {
    final source = _Source();
    await tester.pumpWidget(_app(_stack(source), reduceMotion: true));
    source.set([_simple('a', HeadsUpKind.action, 'Send the agenda')]);
    await tester.pump();
    expect(_popups(), findsOneWidget);
    expect(
      find.descendant(
        of: _popups(),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 9));
    expect(_popups(), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('the list renders every kind with status ($brightness)', (
      tester,
    ) async {
      await _loadFont(tester);
      await tester.binding.setSurfaceSize(const Size(760, 1500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final boundary = GlobalKey();
      var grouping = HeadsUpGrouping.kind;
      final statuses = {
        'conflict': HeadsUpStatus.fresh,
        'corrected': HeadsUpStatus.updated,
        'agreed': HeadsUpStatus.seen,
        'action': HeadsUpStatus.fresh,
        'proposal': HeadsUpStatus.dismissed,
      };
      final jumps = <FinalizedSpeechTurn>[];
      final items = [
        for (final item in _everyKind)
          item.id == 'proposal'
              ? _item(item.id, item.history, dismissed: true)
              : item,
      ];
      await tester.pumpWidget(
        _app(
          brightness: brightness,
          RepaintBoundary(
            key: boundary,
            child: StatefulBuilder(
              builder: (context, setState) => ColoredBox(
                color: AgpThemeTokens.of(context).canvas,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    HeadsUpToolbar(
                      grouping: grouping,
                      onGrouping: (value) => setState(() => grouping = value),
                      newCount: 3,
                      onMarkAllSeen: () {},
                    ),
                    const SizedBox(height: 12),
                    ...headsUpListChildren(
                      context: context,
                      items: items,
                      grouping: grouping,
                      card: (item) => HeadsUpItemCard(
                        key: ValueKey(item.id),
                        item: item,
                        status: statuses[item.id]!,
                        draft: headsUpCalendarFields(item),
                        onEditTitle: () {},
                        onToggleDismiss: () {},
                        onCalendarDraft: () {},
                        onJumpToTurn: jumps.add,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in [
        'CONFLICTS',
        'CORRECTIONS',
        'DECISIONS',
        'ACTIONS',
        'PROPOSALS',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      for (final label in ['Conflict', 'Correction', 'Decision', 'Action']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Proposal'), findsOneWidget);
      expect(find.text('New'), findsNWidgets(2));
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('Seen'), findsOneWidget);
      expect(find.text('Dismissed'), findsOneWidget);
      expect(find.text('Restore'), findsOneWidget);
      // Who, what and when.
      expect(find.text('Maya'), findsNWidgets(2));
      expect(find.text('“My confirmation says Tuesday.”'), findsOneWidget);
      // Decisions, corrections and actions offer a calendar draft.
      expect(find.text('Calendar draft'), findsNWidgets(3));
      expect(find.text('Details · 1 earlier'), findsOneWidget);
      await _capture(tester, boundary, 'heads-up-list-${brightness.name}');

      await tester.tap(find.byTooltip('Jump to 1:04 in the transcript'));
      expect(jumps.single.startMs, 64000);

      await tester.tap(find.text('Details · 1 earlier'));
      await tester.pumpAndSettle();
      expect(find.text('Superseded'), findsOneWidget);
      expect(find.text('Earlier versions'), findsOneWidget);

      await tester.tap(find.text('By time'));
      await tester.pumpAndSettle();
      expect(find.text('CONFLICTS'), findsNothing);
      final order = [
        for (final title in [
          'Try a shorter stand-up',
          'Venue date needs confirmation',
          'Launch review moved to Monday',
        ])
          tester.getTopLeft(find.text(title)).dy,
      ];
      expect(order, orderedEquals([...order]..sort()));
    });
  }

  testWidgets('the empty state shows Duo waving', (tester) async {
    await tester.pumpWidget(_app(const HeadsUpEmptyState(live: true)));
    expect(
      find.byWidgetPredicate((w) => w is DuoMark && w.pose == DuoPose.waving),
      findsOneWidget,
    );
    expect(find.text('No follow-ups to review yet.'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  for (final brightness in Brightness.values) {
    testWidgets('pop-up stack render ($brightness)', (tester) async {
      await _loadFont(tester);
      await tester.binding.setSurfaceSize(const Size(1000, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final boundary = GlobalKey();
      final source = _Source();
      await tester.pumpWidget(
        _app(
          brightness: brightness,
          reduceMotion: true,
          RepaintBoundary(
            key: boundary,
            child: Builder(
              builder: (context) => ColoredBox(
                color: AgpThemeTokens.of(context).canvas,
                child: _stack(source),
              ),
            ),
          ),
        ),
      );
      debugDisableShadows = false;
      source.set(_everyKind.take(4).toList());
      await tester.pump();
      expect(_popups(), findsNWidgets(3));
      await _capture(tester, boundary, 'heads-up-popups-${brightness.name}');
      debugDisableShadows = true;
      await tester.pump(const Duration(seconds: 9));
    });
  }
}
