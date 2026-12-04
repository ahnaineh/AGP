import 'package:agp/ui/duo/duo_geometry.dart';
import 'package:agp/ui/duo/duo_mark.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(
  Widget child, {
  bool disableAnimations = false,
  Brightness brightness = Brightness.light,
}) {
  return MaterialApp(
    theme: UiPreferences.defaults.themeDataFor(brightness),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: disableAnimations),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

DuoMarkPainter _painterOf(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(DuoMark),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as DuoMarkPainter;
}

void main() {
  group('DuoMark', () {
    testWidgets('paints with theme colours: you = accent, Duo = companion', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const DuoMark(size: 48)));
      final tokens = AgpThemeTokens.of(tester.element(find.byType(DuoMark)));
      final painter = _painterOf(tester);
      expect(painter.you, tokens.accent);
      expect(painter.duo, tokens.companion);
      expect(painter.ink, tokens.companionInk);
      expect(painter.detail, DuoDetail.full);
      expect(tester.getSize(find.byType(DuoMark)), const Size.square(48));
    });

    testWidgets('dark themes use the dark companion and canvas-coloured eyes', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const DuoMark(size: 48), brightness: Brightness.dark),
      );
      final tokens = AgpThemeTokens.of(tester.element(find.byType(DuoMark)));
      expect(tokens.isDark, isTrue);
      final painter = _painterOf(tester);
      expect(painter.duo, tokens.companion);
      expect(painter.ink, tokens.canvas);
    });

    testWidgets('drops the smile at 24 px and the face at 16 px', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const DuoMark(size: 24)));
      expect(_painterOf(tester).detail, DuoDetail.small);
      await tester.pumpWidget(_host(const DuoMark(size: 16)));
      expect(_painterOf(tester).detail, DuoDetail.marksOnly);
      await tester.pumpWidget(_host(const DuoMark(size: 25)));
      expect(_painterOf(tester).detail, DuoDetail.full);
    });

    testWidgets('idle Duo blinks about every 4 s and leans every ~6 s', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const DuoMark(size: 48)));
      expect(_painterOf(tester).blink, 0);
      expect(_painterOf(tester).lean, 0);

      await tester.pump(DuoMark.blinkEvery);
      await tester.pump(const Duration(milliseconds: 90));
      expect(_painterOf(tester).blink, greaterThan(0.5));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_painterOf(tester).blink, 0);

      await tester.pump(
        DuoMark.leanEvery -
            DuoMark.blinkEvery -
            const Duration(milliseconds: 290),
      );
      await tester.pump(const Duration(milliseconds: 1000));
      expect(_painterOf(tester).lean, 1);
      // The one-shot animation settles: pumpAndSettle must not hang.
      await tester.pumpAndSettle();
      expect(_painterOf(tester).lean, 0);
    });

    testWidgets('stays still under reduced motion', (tester) async {
      await tester.pumpWidget(
        _host(const DuoMark(size: 48), disableAnimations: true),
      );
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        expect(_painterOf(tester).blink, 0);
        expect(_painterOf(tester).lean, 0);
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('stays still when TickerMode is off or animate is false', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const TickerMode(enabled: false, child: DuoMark(size: 48))),
      );
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_painterOf(tester).blink, 0);
      expect(_painterOf(tester).lean, 0);

      await tester.pumpWidget(_host(const DuoMark(size: 48, animate: false)));
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_painterOf(tester).blink, 0);
      expect(_painterOf(tester).lean, 0);
    });

    testWidgets('is decorative unless given a label', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(const DuoMark(size: 48)));
      expect(find.bySemanticsLabel('Duo'), findsNothing);
      await tester.pumpWidget(
        _host(const DuoMark(size: 48, semanticLabel: 'Duo')),
      );
      expect(find.bySemanticsLabel('Duo'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('renders in every palette and brightness', (tester) async {
      for (final palette in AgpPalettes.all) {
        for (final brightness in Brightness.values) {
          final tokens = palette.tokensFor(brightness);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAgpThemeData(tokens: tokens),
              themeAnimationDuration: Duration.zero,
              home: const Scaffold(body: DuoMark(size: 32, animate: false)),
            ),
          );
          final painter = _painterOf(tester);
          expect(painter.duo, tokens.companion, reason: palette.id);
          expect(tester.takeException(), isNull);
        }
      }
    });
  });

  group('DuoGeometry', () {
    test("Duo's head stays inside the 100 x 100 box at full lean", () {
      final box = Offset.zero & const Size.square(DuoGeometry.box);
      for (var step = 0; step <= 10; step++) {
        final degrees = DuoGeometry.leanDegrees * step / 10;
        final head = DuoGeometry.duoHeadBoundsAfterLean(degrees);
        expect(box.contains(head.topLeft), isTrue, reason: '$degrees');
        expect(box.contains(head.bottomRight), isTrue, reason: '$degrees');
      }
    });

    test('the two marks fit the box and meet at the tails', () {
      final you = DuoGeometry.youMark().getBounds();
      final duo = DuoGeometry.duoMark().getBounds();
      final box = Offset.zero & const Size.square(DuoGeometry.box);
      expect(box.contains(you.topLeft) && box.contains(you.bottomRight), true);
      expect(box.contains(duo.topLeft) && box.contains(duo.bottomRight), true);
      // Tails meet on the centre line, so the marks form a heart.
      expect(you.right, greaterThanOrEqualTo(50));
      expect(duo.left, lessThanOrEqualTo(50));
    });
  });
}
