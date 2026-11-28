import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_workspace.dart';
import 'package:agp/main.dart';
import 'package:agp/yari_feature_tour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'welcome opens on launch and logo returns without losing a chat draft',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory directory;
      late DesktopController controller;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('yari-welcome-');
        controller = await DesktopController.open(directory);
      });
      await tester.pumpWidget(
        AgpApp(controller: controller, showWelcome: true),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Your meetings,'), findsOneWidget);
      expect(find.text('Open chat'), findsOneWidget);
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      final composer = find.widgetWithText(
        TextField,
        'Ask Yari about your meetings…',
      );
      await tester.enterText(composer, 'Keep this draft');
      await tester.tap(find.byTooltip('Yari home'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Your meetings,'), findsOneWidget);
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      expect(find.text('Keep this draft'), findsOneWidget);
      await tester.tap(find.byTooltip('Yari home'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Or import a transcript'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.widgetWithText(TextField, 'Meeting title'),
        'Welcome import',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Transcript text'),
        'Synthetic welcome-navigation fixture. We agreed to revisit the schedule.',
      );
      final submit = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Import'))
          .onPressed!;
      await tester.runAsync(() async {
        await (Function.apply(submit, const []) as Future<void>);
      });
      await tester.pumpAndSettle();
      expect(find.text('Meetings library'), findsOneWidget);
      expect(find.text('Your meetings,'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await controller.close();
        await directory.delete(recursive: true);
      });
    },
  );

  testWidgets('reduced motion keeps the feature selection usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: workspaceTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: YariFeatureTour(onClose: () {}, onExplore: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find the answer'));
    await tester.pumpAndSettle();
    expect(find.text('“What did we decide?”'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('welcome remains reachable in a compact window', (tester) async {
    tester.view.physicalSize = const Size(360, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: workspaceTheme(Brightness.light),
        home: Scaffold(
          body: YariFeatureTour(onClose: () => opened = true, onExplore: () {}),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Your meetings,'), findsOneWidget);
    await tester.tap(find.text('Open chat'));
    expect(opened, isTrue);
    await tester.scrollUntilVisible(
      find.text('Find the answer'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Find the answer'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('welcome keeps moving beyond six seconds and can be paused', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: workspaceTheme(Brightness.light),
        home: Scaffold(
          body: YariFeatureTour(onClose: () {}, onExplore: () {}),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 8));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.tap(find.byTooltip('Pause welcome animation'));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tap(find.byTooltip('Play welcome animation'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
