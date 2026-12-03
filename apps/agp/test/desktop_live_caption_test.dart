import 'dart:math';

import 'package:agp/desktop_live_caption.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

final _zero = DateTime.utc(2026, 12, 3, 10);

LiveCaptionLine line(
  String text, {
  String track = 'microphone',
  String epoch = 'initial',
  int connection = 1,
  String speaker = 'Speaker 1',
  int atMs = 0,
  bool interim = false,
}) => (
  turn: (
    meetingId: 'capture-1',
    track: track,
    epoch: epoch,
    connection: connection,
    speaker: speaker,
    startMs: atMs,
    endMs: atMs + 500,
    text: text,
  ),
  at: _zero.add(Duration(milliseconds: atMs)),
  interim: interim,
);

List<String> texts(LiveCaptions captions) => [
  for (final line in captions.lines) line.turn.text,
];

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

Widget _panel(List<LiveCaptionLine> lines, {ThemeData? theme}) => MaterialApp(
  theme: theme,
  home: Scaffold(body: LiveTranscriptPanel(lines: lines)),
);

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
  });

  testWidgets('Arabic lines read right to left with their digits in order', (
    tester,
  ) async {
    const arabic = 'الميزانية ٣٠٠٠ مع Ali';
    await tester.pumpWidget(
      _panel([
        line('Budget is ready.', atMs: 0),
        line(arabic, track: 'playbackStream', atMs: 900, interim: true),
      ]),
    );
    final text = tester.widget<Text>(find.text(arabic));
    expect(text.textDirection, TextDirection.rtl);
    expect(text.style?.fontStyle, FontStyle.italic);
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

  testWidgets('screen readers get one label per line and paced announcements', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final lines = [line('First words.', atMs: 0)];
    await tester.pumpWidget(_panel(lines));
    expect(
      find.bySemanticsLabel('Microphone · Speaker 1: First words.'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Live transcript'), findsOneWidget);
    // Lines already on screen are not announced again.
    expect(tester.takeAnnouncements(), isEmpty);

    lines.add(line('Second.', track: 'playbackStream', atMs: 1000));
    await tester.pumpWidget(_panel([...lines]));
    lines.add(line('Third.', atMs: 2000));
    await tester.pumpWidget(_panel([...lines]));
    lines.add(line('draft', atMs: 3000, interim: true));
    await tester.pumpWidget(_panel([...lines]));
    expect(
      find.bySemanticsLabel('Microphone · Speaker 1: draft (not final)'),
      findsOneWidget,
    );
    var said = tester.takeAnnouncements();
    expect(said.map((a) => a.message), ['App playback · Speaker 1: Second.']);
    expect(said.single.assertiveness, Assertiveness.polite);

    // The newest final line is announced once the quiet interval ends.
    await tester.pump(liveCaptionAnnounceInterval);
    said = tester.takeAnnouncements();
    expect(said.map((a) => a.message), ['Microphone · Speaker 1: Third.']);
    await tester.pump(liveCaptionAnnounceInterval);
    expect(tester.takeAnnouncements(), isEmpty);

    lines.add(line('مرحبا', atMs: 4000));
    await tester.pumpWidget(_panel([...lines]));
    said = tester.takeAnnouncements();
    expect(said.single.textDirection, TextDirection.rtl);
    await tester.pump(liveCaptionAnnounceInterval);
    handle.dispose();
  });

  testWidgets('caption text has enough contrast in every theme', (
    tester,
  ) async {
    for (final palette in AgpPalettes.all) {
      for (final brightness in Brightness.values) {
        final tokens = palette.tokensFor(brightness);
        await tester.pumpWidget(
          _panel([
            line('final', atMs: 0),
            line('draft', atMs: 1, interim: true),
          ], theme: buildAgpThemeData(tokens: tokens)),
        );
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
        for (final label in [
          'final',
          'draft',
          'Microphone · Speaker 1',
          'Live transcript',
        ]) {
          final color = tester.widget<Text>(find.text(label)).style!.color!;
          expect(
            _contrast(color, background),
            greaterThanOrEqualTo(4.5),
            reason: '${palette.id} $brightness "$label"',
          );
        }
      }
    }
  });

  testWidgets('the panel can be folded away', (tester) async {
    await tester.pumpWidget(_panel([line('hello')]));
    await tester.tap(find.byTooltip('Hide live transcript'));
    await tester.pump();
    expect(find.text('hello'), findsNothing);
    await tester.tap(find.byTooltip('Show live transcript'));
    await tester.pump();
    expect(find.text('hello'), findsOneWidget);
  });
}
