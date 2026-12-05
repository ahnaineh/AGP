import 'dart:io';

import 'package:agp/ui/find/find_palette.dart';
import 'package:agp/ui/shell/agp_sidebar.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/chat/chat_view.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/settings/privacy_data_section.dart';
import 'package:agp/ui/settings/settings_overlay.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<({Directory dir, DesktopController controller})> openWorkspace(
    WidgetTester tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('agp_ui_redesign_'),
    );
    final controller = (await tester.runAsync(
      () => DesktopController.open(dir!),
    ))!;
    addTearDown(() async {
      // Settings can leave a pending provider check; do not let it hold
      // teardown open.
      await tester.runAsync(
        () => controller.close().timeout(
          const Duration(seconds: 5),
          onTimeout: () {},
        ),
      );
      if (dir != null && dir.existsSync()) {
        await tester.runAsync(() => dir.delete(recursive: true));
      }
    });
    return (dir: dir!, controller: controller);
  }

  testWidgets(
    'Settings transitions from centered sheet at 1200x800 to full-canvas at 700x700 and updates shell theme live',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      final env = await openWorkspace(tester);
      final prefs = UiPreferencesStore.inMemory(
        initial: UiPreferences.defaults.copyWith(themeMode: ThemeMode.light),
      );
      addTearDown(prefs.dispose);

      await tester.pumpWidget(
        AgpApp(controller: env.controller, uiPreferences: prefs),
      );
      await tester.pumpAndSettle();

      // UiPreferencesStore is attached to DesktopController for live chat tool updates.
      expect(env.controller.uiPreferences, same(prefs));

      // Initial theme tokens reflect the default Avocado light palette.
      final initialTokens = AgpThemeTokens.of(
        tester.element(find.text('Ask').first),
      );
      expect(initialTokens.canvas, AgpPalettes.avocado.lightTokens.canvas);

      // Open Settings at 1200x800 -> inline centered sheet overlay (never AlertDialog).
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workspace settings'), findsOneWidget);

      final sheetSurface = find.byKey(SettingsOverlayHost.surfaceKey);
      expect(sheetSurface, findsOneWidget);
      final wideSheetSize = tester.getSize(sheetSurface);
      // The sheet floats over the whole 1200px window, sidebar included,
      // and is narrower and shorter than the window.
      expect(wideSheetSize.width, lessThan(1200));
      expect(wideSheetSize.height, lessThan(800));
      final sheetLeft = tester.getTopLeft(sheetSurface).dx;
      final sidebarRight = tester.getTopRight(find.byType(AgpSidebar)).dx;
      expect(sheetLeft, lessThan(sidebarRight));

      // Resize to 700x700 -> switches seamlessly to full-canvas edge-to-edge Settings.
      tester.view.physicalSize = const Size(700, 700);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workspace settings'), findsOneWidget);
      final narrowSurfaceSize = tester.getSize(sheetSurface);
      expect(narrowSurfaceSize.width, closeTo(700, 1));

      // Switch palette to Studio Neutral inside Appearance settings -> live shell update.
      // Settings opens on AI models, so pick Appearance first.
      await tester.tap(find.text('Appearance').first);
      await tester.pumpAndSettle();
      final moreThemes = find.text('More themes (7)');
      await tester.ensureVisible(moreThemes);
      await tester.tap(moreThemes);
      await tester.pumpAndSettle();
      final studioCard = find.byKey(
        const ValueKey<String>('palette-card-studio_neutral'),
      );
      await tester.ensureVisible(studioCard);
      await tester.tap(studioCard);
      await tester.pumpAndSettle();

      expect(prefs.preferences.lightThemeId, 'studio_neutral');
      final updatedTokens = AgpThemeTokens.of(
        tester.element(find.text('Workspace settings')),
      );
      expect(
        updatedTokens.canvas,
        AgpPalettes.studioNeutral.lightTokens.canvas,
      );
      expect(
        updatedTokens.accent,
        AgpPalettes.studioNeutral.lightTokens.accent,
      );

      // Close Settings via Escape and verify live theme applies across Chat shell too.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Workspace settings'), findsNothing);
      final chatTokens = AgpThemeTokens.of(
        tester.element(find.text('Ask').first),
      );
      expect(chatTokens.canvas, AgpPalettes.studioNeutral.lightTokens.canvas);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Navigating Chat, Meetings, Memory, and Settings produces zero AlertDialogs and zero RenderFlex overflows across 360x540..1280x900',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final env = await openWorkspace(tester);
      await tester.runAsync<void>(() => env.controller.seedSynthetic());

      const viewports = <Size>[
        Size(360, 540),
        Size(390, 640),
        Size(700, 700),
        Size(1000, 900),
        Size(1200, 800),
        Size(1280, 900),
      ];

      tester.view.physicalSize = viewports.first;
      await tester.pumpWidget(AgpApp(controller: env.controller));
      await tester.pumpAndSettle();

      Future<void> tapNav(String label) async {
        final target = find.text(label).first;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      for (final size in viewports) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();

        // Chat destination. Import moved out of the sidebar to Meetings.
        await tapNav('Ask');
        expect(find.text('Import a meeting'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);

        // Meetings destination
        await tapNav('Meetings');
        if (size.width < AgpSidebar.desktopBreakpoint) {
          // Without the expanded sidebar, the page keeps its own list,
          // transcript search and Import.
          expect(
            find.text('Find exact words across transcripts'),
            findsOneWidget,
          );
          expect(find.text('Import a meeting'), findsOneWidget);
        } else {
          // The expanded sidebar lists the meetings, with search in its
          // show (≡) menu and Import in its add (+) menu.
          expect(find.byKey(SidebarMeetingList.showMenuKey), findsOneWidget);
          expect(find.byKey(SidebarMeetingList.addMenuKey), findsOneWidget);
        }
        expect(find.byType(AlertDialog), findsNothing);

        // Memory opens as Settings › Memory.
        await tapNav('Memory');
        expect(find.text('Workspace settings'), findsOneWidget);
        expect(find.text('Add memory'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Settings destination (inline overlay/full-canvas, never AlertDialog)
        await tapNav('Settings');
        expect(find.text('Workspace settings'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);

        // Escape closes Settings
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Workspace settings'), findsNothing);

        expect(
          tester.takeException(),
          isNull,
          reason: 'Unexpected exception or RenderFlex overflow at $size',
        );
      }

      // Ctrl+3 jumps straight to Settings › Memory, even when Settings last
      // showed another page; Ctrl+1 returns to Chat.
      await tapNav('Settings');
      await tapNav('Appearance');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Workspace settings'), findsOneWidget);
      expect(find.text('Add memory'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        findsOneWidget,
      );

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'items moved out of the sidebar stay reachable from their new homes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final env = await openWorkspace(tester);
      await tester.runAsync<void>(() => env.controller.seedSynthetic());
      final prefs = UiPreferencesStore.inMemory();
      addTearDown(prefs.dispose);
      await tester.pumpWidget(
        AgpApp(controller: env.controller, uiPreferences: prefs),
      );
      await tester.pumpAndSettle();

      Finder inSidebar(Finder finder) =>
          find.descendant(of: find.byType(AgpSidebar), matching: finder);
      Future<void> ctrlK(String query) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, query);
        await tester.pumpAndSettle();
      }

      // The sidebar is Record/Ask or find, the destinations, the meeting
      // list and Settings: nothing else.
      expect(inSidebar(find.text('Import a meeting')), findsNothing);
      expect(inSidebar(find.text('Saved answers')), findsNothing);
      expect(inSidebar(find.text('On this device')), findsNothing);
      expect(inSidebar(find.byIcon(Icons.lock_outline_rounded)), findsNothing);
      expect(
        inSidebar(find.byIcon(Icons.brightness_auto_outlined)),
        findsNothing,
      );

      // Import: the sidebar's add (+) menu and Ctrl+K.
      await tester.tap(find.byKey(SidebarMeetingList.addMenuKey));
      await tester.pumpAndSettle();
      expect(find.text('Import a meeting…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await ctrlK('import');
      expect(
        find.descendant(
          of: find.byType(FindPalette),
          matching: find.text('Import a meeting'),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Saved answers: Ctrl+K opens the saved view in Ask.
      await ctrlK('bookmarked');
      await tester.tap(find.text('Show saved answers'));
      await tester.pumpAndSettle();
      expect(find.text('Saved answers'), findsOneWidget);

      // New question: visible in the Ask header and leaves the saved view.
      await tester.tap(find.byKey(ChatView.newQuestionKey));
      await tester.pumpAndSettle();
      expect(find.text('Saved answers'), findsNothing);

      // Theme: Ctrl+K Switch theme.
      await ctrlK('theme');
      await tester.tap(find.text('Switch theme'));
      await tester.pumpAndSettle();
      expect(prefs.preferences.themeMode, ThemeMode.light);

      // "On this device": the top of Settings › Privacy & data.
      await tester.tap(inSidebar(find.text('Settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Privacy & data').first);
      await tester.pumpAndSettle();
      expect(find.byType(OnThisDeviceNote), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'^On this device\. Recordings')),
        findsOneWidget,
      );

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
