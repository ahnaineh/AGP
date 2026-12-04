import 'package:agp/ui/duo/duo_geometry.dart';
import 'package:agp/ui/duo/duo_loader.dart';
import 'package:agp/ui/duo/duo_mark.dart';
import 'package:agp/ui/duo/duo_reaction.dart';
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
      expect(painter.colors.you, tokens.accent);
      expect(painter.colors.duo, tokens.companion);
      expect(painter.colors.ink, tokens.companionInk);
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
      expect(painter.colors.duo, tokens.companion);
      expect(painter.colors.ink, tokens.canvas);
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
          expect(painter.colors.duo, tokens.companion, reason: palette.id);
          expect(tester.takeException(), isNull);
        }
      }
    });
  });

  group('DuoMark poses', () {
    Finder poseFinder(DuoPose pose) => find.byWidgetPredicate(
      (w) =>
          w is CustomPaint &&
          w.painter is DuoMarkPainter &&
          (w.painter! as DuoMarkPainter).pose == pose,
    );

    testWidgets('every pose renders at chrome and empty-state sizes', (
      tester,
    ) async {
      for (final pose in DuoPose.values) {
        for (final size in const [16.0, 24.0, 48.0, 96.0]) {
          await tester.pumpWidget(_host(DuoMark(size: size, pose: pose)));
          // Let the previous pose finish fading out.
          await tester.pump(DuoMark.poseTransition);
          expect(poseFinder(pose), findsOneWidget, reason: '$pose @ $size');
          expect(tester.getSize(find.byType(DuoMark)), Size.square(size));
          expect(tester.takeException(), isNull);
        }
      }
      // Dark themes too.
      for (final pose in DuoPose.values) {
        await tester.pumpWidget(
          _host(DuoMark(size: 48, pose: pose), brightness: Brightness.dark),
        );
        await tester.pump(DuoMark.poseTransition);
        expect(poseFinder(pose), findsOneWidget);
      }
    });

    testWidgets('every pose is static under reduced motion', (tester) async {
      for (final pose in DuoPose.values) {
        await tester.pumpWidget(
          _host(DuoMark(size: 48, pose: pose), disableAnimations: true),
        );
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(seconds: 2));
          final painter =
              tester.widget<CustomPaint>(poseFinder(pose)).painter!
                  as DuoMarkPainter;
          expect(painter.beat, 0, reason: '$pose');
          expect(painter.blink, 0, reason: '$pose');
          expect(painter.lean, 0, reason: '$pose');
        }
        expect(tester.binding.hasScheduledFrame, isFalse, reason: '$pose');
      }
    });

    testWidgets('animated poses play a short beat and then settle', (
      tester,
    ) async {
      for (final pose in const [
        DuoPose.listening,
        DuoPose.searching,
        DuoPose.found,
        DuoPose.headsUp,
        DuoPose.waving,
      ]) {
        await tester.pumpWidget(_host(DuoMark(size: 48, pose: pose)));
        await tester.pump(const Duration(milliseconds: 250));
        final painter =
            tester.widget<CustomPaint>(poseFinder(pose)).painter!
                as DuoMarkPainter;
        expect(painter.beat, greaterThan(0), reason: '$pose');
        // One-shot beats: pumpAndSettle must not hang.
        await tester.pumpAndSettle();
      }
    });

    testWidgets('switching pose cross-fades within 200-400 ms', (tester) async {
      await tester.pumpWidget(_host(const DuoMark(size: 48)));
      await tester.pumpWidget(
        _host(const DuoMark(size: 48, pose: DuoPose.notFound)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      // Both poses are on screen mid-transition.
      expect(poseFinder(DuoPose.idle), findsOneWidget);
      expect(poseFinder(DuoPose.notFound), findsOneWidget);
      expect(DuoMark.poseTransition.inMilliseconds, inInclusiveRange(200, 400));
      await tester.pump(DuoMark.poseTransition);
      expect(poseFinder(DuoPose.idle), findsNothing);
      expect(poseFinder(DuoPose.notFound), findsOneWidget);
    });

    testWidgets('switching pose is instant under reduced motion', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const DuoMark(size: 48), disableAnimations: true),
      );
      await tester.pumpWidget(
        _host(
          const DuoMark(size: 48, pose: DuoPose.error),
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(poseFinder(DuoPose.idle), findsNothing);
      expect(poseFinder(DuoPose.error), findsOneWidget);
    });
  });

  group('DuoLoader', () {
    DuoLoaderPainter loaderPainter(WidgetTester tester) =>
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(DuoLoader),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as DuoLoaderPainter;

    testWidgets('bobs while shown and is labelled Loading', (tester) async {
      final handle = tester.ensureSemantics();
      for (final size in const [16.0, 24.0, 48.0]) {
        await tester.pumpWidget(_host(DuoLoader(size: size)));
        expect(tester.getSize(find.byType(DuoLoader)), Size.square(size));
        await tester.pump(const Duration(milliseconds: 225));
        expect(loaderPainter(tester).lift, greaterThan(0.5));
        await tester.pump(const Duration(milliseconds: 640));
        expect(loaderPainter(tester).lift, lessThan(0.5));
      }
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pumpWidget(
        _host(const DuoLoader(semanticLabel: 'Loading sources')),
      );
      expect(find.bySemanticsLabel('Loading sources'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('is still under reduced motion and when TickerMode is off', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const DuoLoader(size: 32), disableAnimations: true),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(loaderPainter(tester).lift, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      // Settles, unlike a looping spinner.
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        _host(const TickerMode(enabled: false, child: DuoLoader(size: 32))),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(loaderPainter(tester).lift, 0);
    });

    testWidgets('inline loader sits at the start of a full-width row', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const SizedBox(width: 300, child: DuoLoader.inline())),
      );
      final box = tester.getRect(find.byType(DuoLoader));
      final loader = tester.getRect(
        find.descendant(
          of: find.byType(DuoLoader),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(loader.size, const Size.square(20));
      expect(loader.left, box.left);
    });

    testWidgets('DuoProgressBar keeps the real value in Duo\'s colour', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 300,
            child: DuoProgressBar(value: 0.4, semanticsLabel: 'Indexing'),
          ),
        ),
      );
      final tokens = AgpThemeTokens.of(tester.element(find.byType(DuoMark)));
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 0.4);
      expect(bar.color, tokens.companion);
      expect(bar.semanticsLabel, 'Indexing');
      expect(find.byType(DuoMark), findsOneWidget);

      // Unknown progress falls back to the loader, never a fake value.
      await tester.pumpWidget(
        _host(const SizedBox(width: 300, child: DuoProgressBar(value: null))),
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(DuoLoader), findsOneWidget);
    });
  });

  group('DuoReaction', () {
    testWidgets('shows briefly, fades out and calls onFinished', (
      tester,
    ) async {
      var finished = 0;
      await tester.pumpWidget(_host(DuoReaction(onFinished: () => finished++)));
      expect(find.byType(DuoMark), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2000));
      expect(find.byType(DuoMark), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.byType(DuoMark), findsNothing);
      expect(finished, 1);
    });

    testWidgets('disappears without fading under reduced motion', (
      tester,
    ) async {
      var finished = 0;
      await tester.pumpWidget(
        _host(
          DuoReaction(onFinished: () => finished++),
          disableAnimations: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 2700));
      await tester.pump();
      expect(find.byType(DuoMark), findsNothing);
      expect(finished, 1);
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
