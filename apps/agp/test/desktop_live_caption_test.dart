import 'dart:math';

import 'package:agp/desktop_live_caption.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

LiveCaptionLine line(
  String text, {
  String track = 'microphone',
  String epoch = 'initial',
  int connection = 1,
  String speaker = 'Speaker 1',
  int atMs = 0,
  bool interim = false,
  int? endMs,
}) => (
  turn: (
    meetingId: 'capture-1',
    track: track,
    epoch: epoch,
    connection: connection,
    speaker: speaker,
    startMs: atMs,
    endMs: endMs ?? atMs + 500,
    text: text,
  ),
  at: Duration(milliseconds: atMs),
  interim: interim,
);

List<String> texts(LiveCaptions captions) => [
  for (final line in captions.lines) line.turn.text,
];

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

LiveCaptions captionsOf(List<LiveCaptionLine> lines) =>
    LiveCaptions()..put('-', '-', lines);

Widget _panel(
  LiveCaptions captions, {
  ThemeData? theme,
  bool announce = false,
  ValueChanged<bool>? onAnnounceChanged,
}) => MaterialApp(
  theme: theme,
  home: _CaptionHarness(
    captions: captions,
    announce: announce,
    onAnnounceChanged: onAnnounceChanged,
  ),
);

class _CaptionHarness extends StatefulWidget {
  const _CaptionHarness({
    required this.captions,
    required this.announce,
    this.onAnnounceChanged,
  });

  final LiveCaptions captions;
  final bool announce;
  final ValueChanged<bool>? onAnnounceChanged;

  @override
  State<_CaptionHarness> createState() => _CaptionHarnessState();
}

class _CaptionHarnessState extends State<_CaptionHarness> {
  bool _open = true;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        LiveCaptionAnnouncements(
          captions: widget.captions,
          enabled: widget.announce && _open,
        ),
        LiveTranscriptPanel(
          captions: widget.captions,
          announce: widget.announce,
          onAnnounceChanged: widget.onAnnounceChanged,
          open: _open,
          onOpenChanged: (value) => setState(() => _open = value),
        ),
      ],
    ),
  );
}

void main() {
  group('LiveCaptions', () {
    test('orders final lines from both routes by when they were spoken', () {
      final captions = LiveCaptions()
        ..put('playbackStream', 'initial', [
          line('remote one', track: 'playbackStream', atMs: 1000),
          line('remote three', track: 'playbackStream', atMs: 3000),
        ])
        // The microphone provider delivers later, but its words came first.
        ..put('microphone', 'initial', [
          line('mic zero', atMs: 0),
          line('mic two', atMs: 2000),
        ]);
      expect(texts(captions), [
        'mic zero',
        'remote one',
        'mic two',
        'remote three',
      ]);
    });

    test('keeps one interim per route after the final lines', () {
      final captions = LiveCaptions()
        ..put('microphone', 'initial', [
          line('mic draft', atMs: 500, interim: true),
        ])
        ..put('playbackStream', 'initial', [
          line('remote draft', track: 'playbackStream', interim: true),
        ])
        ..put('microphone', 'initial', [
          line('mic draft two', atMs: 500, interim: true),
        ])
        ..put('playbackStream', 'initial', [
          line('remote final', track: 'playbackStream', atMs: 4000),
        ]);
      expect(texts(captions), ['remote final', 'mic draft two']);
      expect(captions.lines.last.interim, isTrue);
    });

    test('interim lines that start together keep their order', () {
      final captions = LiveCaptions();
      for (final text in ['one', 'two', 'three']) {
        captions
          ..put('playbackStream', 'initial', [
            line('remote $text', track: 'playbackStream', interim: true),
          ])
          ..put('microphone', 'initial', [line('mic $text', interim: true)]);
        expect(texts(captions), ['mic $text', 'remote $text']);
      }
    });

    test('counts final lines in arrival order, not display order', () {
      final captions = LiveCaptions()
        ..put('playbackStream', 'initial', [
          line('remote', track: 'playbackStream', atMs: 2000),
        ])
        ..put('microphone', 'initial', [line('late mic', atMs: 1000)])
        ..put('microphone', 'initial', [line('draft', interim: true)]);
      expect(texts(captions).first, 'late mic');
      expect(captions.newestFinal?.turn.text, 'late mic');
      expect(captions.finalCount, 2);
    });

    test('drops stale interim lines on pause, gap and stop', () {
      final captions = LiveCaptions()
        ..put('microphone', 'initial', [line('said', atMs: 0)])
        ..put('microphone', 'initial', [line('draft', interim: true)])
        ..put('playbackStream', 'resume-000000000001', [
          line(
            'other draft',
            track: 'playbackStream',
            epoch: 'resume-000000000001',
            interim: true,
          ),
        ]);
      captions.clearInterim(epoch: 'initial');
      expect(texts(captions), ['said', 'other draft']);
      captions.clearInterim(
        track: 'playbackStream',
        epoch: 'resume-000000000001',
      );
      expect(texts(captions), ['said']);
      captions.clear();
      expect(captions.lines, isEmpty);
    });

    test('keeps only the newest lines', () {
      final captions = LiveCaptions();
      for (var i = 0; i < maxLiveCaptionLines + 30; i++) {
        captions.put('microphone', 'initial', [line('line $i', atMs: i)]);
      }
      expect(captions.lines, hasLength(maxLiveCaptionLines));
      expect(captions.lines.first.turn.text, 'line 30');
      expect(captions.lines.last.turn.text, 'line ${maxLiveCaptionLines + 29}');
    });
  });

  test('speaker labels keep routes, resumes and connections apart', () {
    final labels = {
      liveCaptionSpeaker(line('a').turn),
      liveCaptionSpeaker(line('a', track: 'playbackStream').turn),
      liveCaptionSpeaker(line('a', epoch: 'resume-000000000002').turn),
      liveCaptionSpeaker(line('a', connection: 2).turn),
    };
    expect(labels, {
      'Microphone · Speaker 1',
      'App playback · Speaker 1',
      'Microphone · Speaker 1 · Resume 2',
      'Microphone · Speaker 1 · Connection 2',
    });
  });

  test('line direction follows the first letter', () {
    expect(captionDirection('الميزانية 3000 دولار'), TextDirection.rtl);
    expect(captionDirection('٣٠٠٠ دولار للميزانية'), TextDirection.rtl);
    expect(captionDirection('٣٠٠٠'), TextDirection.rtl);
    expect(captionDirection('3000 علي will send it'), TextDirection.rtl);
    expect(captionDirection('Ali will send التقرير'), TextDirection.ltr);
    expect(captionDirection('٣٠٠٠ dollars'), TextDirection.ltr);
    expect(captionDirection('42 ...'), TextDirection.ltr);
    expect(captionDirection('ـــ نعم'), TextDirection.rtl);
    expect(captionDirection('ـ OK'), TextDirection.rtl);
  });

  testWidgets('Arabic lines read right to left with their digits in order', (
    tester,
  ) async {
    const arabic = 'الميزانية ٣٠٠٠ مع Ali';
    await tester.pumpWidget(
      _panel(
        captionsOf([
          line('Budget is ready.', atMs: 0),
          line(arabic, track: 'playbackStream', atMs: 900, interim: true),
        ]),
      ),
    );
    final text = tester.widget<Text>(find.text(arabic));
    expect(text.textDirection, TextDirection.rtl);
    final draft = (text.textSpan! as TextSpan).children!.single as TextSpan;
    expect(draft.style!.fontStyle, FontStyle.italic);
    final english = tester.widget<Text>(find.text('Budget is ready.'));
    expect(english.textDirection, TextDirection.ltr);

    // The first Arabic letter starts at the right edge, and the digits keep
    // their left-to-right order inside the right-to-left line.
    final painter = TextPainter(
      text: TextSpan(text: arabic, style: text.style),
      textDirection: TextDirection.rtl,
    )..layout(maxWidth: 1000);
    double x(int index) =>
        painter.getOffsetForCaret(TextPosition(offset: index), Rect.zero).dx;
    final digits = arabic.indexOf('٣');
    expect(x(0), greaterThan(painter.width / 2));
    expect(x(digits), lessThan(x(digits + 3)));
    expect(x(arabic.indexOf('Ali')), lessThan(x(digits)));
    painter.dispose();
  });

  testWidgets('every line has a screen-reader label', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _panel(
        captionsOf([
          line('First words.', atMs: 0),
          line('draft', atMs: 3000, interim: true),
        ]),
      ),
    );
    expect(find.bySemanticsLabel('Speaker 1: First words.'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Speaker 1: draft (not final)'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Live transcript'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('announcements are off until the user turns them on', (
    tester,
  ) async {
    final captions = captionsOf([line('First.', atMs: 0)]);
    bool? turnedOn;
    await tester.pumpWidget(
      _panel(captions, onAnnounceChanged: (value) => turnedOn = value),
    );
    captions.put('microphone', 'initial', [line('Second.', atMs: 1000)]);
    await tester.pumpWidget(
      _panel(captions, onAnnounceChanged: (value) => turnedOn = value),
    );
    expect(tester.takeAnnouncements(), isEmpty);
    await tester.tap(find.byTooltip(RegExp('^Read new lines aloud')));
    expect(turnedOn, isTrue);
  });

  testWidgets('announcements are paced, follow arrival and stop when folded', (
    tester,
  ) async {
    final captions = captionsOf([line('First.', atMs: 0)]);
    Future<void> add(LiveCaptionLine line) async {
      captions.put(line.turn.track, line.turn.epoch, [line]);
      await tester.pumpWidget(
        _panel(captions, announce: true, onAnnounceChanged: (_) {}),
      );
    }

    await tester.pumpWidget(
      _panel(captions, announce: true, onAnnounceChanged: (_) {}),
    );
    // Lines already on screen are not announced again.
    expect(tester.takeAnnouncements(), isEmpty);

    await add(line('Second.', track: 'playbackStream', atMs: 3000));
    await add(line('Third.', atMs: 4000));
    var said = tester.takeAnnouncements();
    expect(said.map((a) => a.message), ['App playback · Speaker 1: Second.']);
    expect(said.single.assertiveness, Assertiveness.polite);
    // The newest final line is announced once the quiet interval ends.
    await tester.pump(liveCaptionAnnounceInterval);
    said = tester.takeAnnouncements();
    expect(said.map((a) => a.message), ['Microphone · Speaker 1: Third.']);
    await tester.pump(liveCaptionAnnounceInterval);

    // A late microphone final sorts before lines already read, but it is
    // still the newest arrival.
    await add(line('مرحبا', atMs: 1000));
    said = tester.takeAnnouncements();
    expect(said.map((a) => a.message), ['Microphone · Speaker 1: مرحبا']);
    expect(said.single.textDirection, TextDirection.rtl);
    await tester.pump(liveCaptionAnnounceInterval);

    // Nothing is read while the panel is folded, nor after unfolding it.
    await tester.tap(find.byTooltip('Hide live transcript'));
    await tester.pump();
    await add(line('Hidden.', atMs: 5000));
    await tester.tap(find.byTooltip('Show live transcript'));
    await tester.pump(liveCaptionAnnounceInterval);
    expect(tester.takeAnnouncements(), isEmpty);
  });

  testWidgets('caption text has enough contrast in every theme', (
    tester,
  ) async {
    for (final palette in AgpPalettes.all) {
      for (final brightness in Brightness.values) {
        final tokens = palette.tokensFor(brightness);
        await tester.pumpWidget(
          _panel(
            captionsOf([
              line('final', atMs: 0),
              line('draft', atMs: 600, interim: true),
            ]),
            theme: buildAgpThemeData(tokens: tokens),
          ),
        );
        // MaterialApp animates between themes; read the settled colours.
        await tester.pumpAndSettle();
        final background = tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(LiveTranscriptPanel),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color!;
        final paragraph = tester.widget<Text>(find.text('final draft'));
        final draft =
            (paragraph.textSpan! as TextSpan).children!.last as TextSpan;
        for (final (label, color) in [
          ('final', paragraph.style!.color!),
          ('draft', draft.style!.color!),
          (
            'speaker',
            tester.widget<Text>(find.text('Speaker 1')).style!.color!,
          ),
          (
            'title',
            tester.widget<Text>(find.text('Live transcript')).style!.color!,
          ),
        ]) {
          expect(
            _contrast(color, background),
            greaterThanOrEqualTo(4.5),
            reason: '${palette.id} $brightness "$label"',
          );
        }
      }
    }
  });

  testWidgets(
    'confirmed fragments flow together and replace the draft in place',
    (tester) async {
      final captions = captionsOf([
        line('We approved', endMs: 400),
        line('Monday?', atMs: 400, interim: true),
      ]);
      await tester.pumpWidget(_panel(captions));
      final before = tester.widget<Text>(find.text('We approved Monday?'));
      final runs = (before.textSpan! as TextSpan).children!.cast<TextSpan>();
      expect(runs.map((span) => span.text), ['We approved', ' Monday?']);
      expect(runs.first.style, isNull);
      expect(runs.last.style?.fontStyle, FontStyle.italic);

      captions.put('microphone', 'initial', [
        line('Thursday.', atMs: 400, endMs: 750),
        line('I’ll tell the team.', atMs: 800, speaker: 'Speaker 2'),
        line('They’re ready.', atMs: 2600, speaker: 'Speaker 2'),
      ]);
      await tester.pumpWidget(_panel(captions));
      final confirmed = tester.widget<Text>(find.text('We approved Thursday.'));
      expect(
        (confirmed.textSpan! as TextSpan).children!.cast<TextSpan>().map(
          (span) => span.style,
        ),
        everyElement(isNull),
      );
      expect(find.textContaining('Monday?'), findsNothing);
      expect(find.text('I’ll tell the team.'), findsOneWidget);
      expect(find.text('They’re ready.'), findsOneWidget);
      expect(find.text('Speaker 2'), findsNWidgets(2));
      expect(find.textContaining('Microphone ·'), findsNothing);
      await tester.tap(find.text('Details'));
      await tester.pump();
      expect(find.text('Microphone · Speaker 1'), findsOneWidget);
      expect(find.text('Microphone · Speaker 2'), findsNWidgets(2));
    },
  );

  testWidgets('the panel can be folded away', (tester) async {
    await tester.pumpWidget(_panel(captionsOf([line('hello')])));
    await tester.tap(find.byTooltip('Hide live transcript'));
    await tester.pump();
    expect(find.text('hello'), findsNothing);
    await tester.tap(find.byTooltip('Show live transcript'));
    await tester.pump();
    expect(find.text('hello'), findsOneWidget);
  });
}
