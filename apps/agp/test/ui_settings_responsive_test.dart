import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_settings_form.dart';
import 'package:agp/desktop_settings_page.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/settings/appearance_settings_section.dart';
import 'package:agp/ui/settings/models_and_keys_section.dart';
import 'package:agp/ui/settings/settings_overlay.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory workspace;
  late DesktopController controller;
  late UiPreferencesStore preferences;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('agp-settings-ui-');
    preferences = UiPreferencesStore.inMemory();
    controller = await DesktopController.open(
      workspace,
      uiPreferences: preferences,
    );
  });

  tearDown(() async {
    await controller.close();
    preferences.dispose();
    if (await workspace.exists()) {
      await workspace.delete(recursive: true);
    }
  });

  Widget buildApp({
    required Widget child,
    UiPreferencesStore? store,
  }) {
    final activeStore = store ?? preferences;
    return ValueListenableBuilder<UiPreferences>(
      valueListenable: activeStore,
      builder: (context, prefs, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        themeMode: prefs.themeMode,
        theme: prefs.themeDataFor(Brightness.light),
        darkTheme: prefs.themeDataFor(Brightness.dark),
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets(
    'SettingsOverlayHost renders centered sheet >= 900px and full canvas < 900px',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      var closes = 0;
      await tester.pumpWidget(
        buildApp(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const Center(child: Text('Underlying workspace')),
              SettingsOverlayHost(
                onClose: () => closes++,
                child: DesktopSettingsPage(
                  controller: controller,
                  profiles: null,
                  capture: null,
                  uiPreferences: preferences,
                  leave: () => closes++,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inline overlay, never an AlertDialog.
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workspace settings'), findsOneWidget);

      // Centered sheet at 1200x800 (~90% width = 1080, ~88% height = 704).
      final sheetSize = tester.getSize(
        find.byKey(SettingsOverlayHost.surfaceKey),
      );
      expect(sheetSize.width, closeTo(1080.0, 0.5));
      expect(sheetSize.height, closeTo(704.0, 0.5));
      final sheetTopLeft = tester.getTopLeft(
        find.byKey(SettingsOverlayHost.surfaceKey),
      );
      expect(sheetTopLeft.dx, closeTo(60.0, 0.5));
      expect(sheetTopLeft.dy, closeTo(48.0, 0.5));

      final decorated = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(SettingsOverlayHost.surfaceKey),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final box = decorated.decoration as BoxDecoration;
      expect(box.borderRadius, BorderRadius.circular(20.0));
      expect(box.border, isNotNull);
      expect(box.boxShadow, isNotEmpty);

      // Tapping scrim closes Settings.
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(closes, 1);

      // Tapping top-right close button closes Settings.
      await tester.tap(find.byKey(SettingsOverlayHost.closeButtonKey));
      await tester.pump();
      expect(closes, 2);

      // At exact 900px breakpoint -> still centered sheet (820x616).
      tester.view.physicalSize = const Size(900, 700);
      await tester.pumpAndSettle();
      final atBreakpoint = tester.getSize(
        find.byKey(SettingsOverlayHost.surfaceKey),
      );
      expect(atBreakpoint.width, closeTo(820.0, 0.5));
      expect(atBreakpoint.height, closeTo(616.0, 0.5));

      // Just below breakpoint (899px) -> full-canvas edge-to-edge.
      tester.view.physicalSize = const Size(899, 700);
      await tester.pumpAndSettle();
      final belowBreakpoint = tester.getSize(
        find.byKey(SettingsOverlayHost.surfaceKey),
      );
      expect(belowBreakpoint, const Size(899, 700));
      expect(
        tester.getTopLeft(find.byKey(SettingsOverlayHost.surfaceKey)),
        Offset.zero,
      );
      final fullDecorated = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(SettingsOverlayHost.surfaceKey),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final fullBox = fullDecorated.decoration as BoxDecoration;
      expect(fullBox.borderRadius, BorderRadius.zero);
      expect(fullBox.border, isNull);
      expect(fullBox.boxShadow, isEmpty);

      // Narrow 390x640 -> full-canvas edge-to-edge with zero overflow.
      tester.view.physicalSize = const Size(390, 640);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(SettingsOverlayHost.surfaceKey)),
        const Size(390, 640),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unsaved Settings drafts survive sheet <-> full-canvas resize and Visibility toggle',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final settingsKey = GlobalKey<DesktopSettingsPageState>();
      var visible = true;
      late StateSetter hostSetState;

      await tester.pumpWidget(
        buildApp(
          child: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return Stack(
                fit: StackFit.expand,
                children: [
                  const Center(child: Text('Chat canvas')),
                  Visibility(
                    visible: visible,
                    maintainState: true,
                    child: SettingsOverlayHost(
                      onClose: () => setState(() => visible = false),
                      child: DesktopSettingsPage(
                        key: settingsKey,
                        controller: controller,
                        profiles: null,
                        capture: null,
                        uiPreferences: preferences,
                        leave: () => setState(() => visible = false),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add connection'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      final nameField = find.widgetWithText(TextField, 'Connection name');
      await tester.enterText(nameField, 'Unsaved Acme Draft');
      await tester.pump();

      // Switch to another section, then resize across the 900px breakpoint.
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(390, 640);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(SettingsOverlayHost.surfaceKey)),
        const Size(390, 640),
      );

      // Hide and re-show via Visibility(maintainState: true).
      hostSetState(() => visible = false);
      await tester.pumpAndSettle();
      expect(find.text('Workspace settings'), findsNothing);

      hostSetState(() => visible = true);
      await tester.pumpAndSettle();

      // Return to Connections at 390x640 -> draft is still intact!
      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved Acme Draft'), findsOneWidget);

      // Resize back to centered sheet at 1200x800 -> draft is STILL intact!
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      expect(find.text('Unsaved Acme Draft'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Appearance section supports all 7 palettes, independent light/dark pickers, density, font scale, accent, shortcut, and reset',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        buildApp(
          child: SettingsOverlayHost(
            onClose: () {},
            child: DesktopSettingsPage(
              controller: controller,
              profiles: null,
              capture: null,
              uiPreferences: preferences,
              leave: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // All 7 curated palettes are shown, starting with Warm Editorial and Studio Neutral.
      for (final palette in AgpPalettes.all) {
        expect(
          find.byKey(ValueKey<String>('palette-card-${palette.id}')),
          findsOneWidget,
        );
        expect(find.text(palette.name), findsOneWidget);
      }
      final warmPos = tester.getTopLeft(
        find.byKey(const ValueKey<String>('palette-card-warm_editorial')),
      );
      final studioPos = tester.getTopLeft(
        find.byKey(const ValueKey<String>('palette-card-studio_neutral')),
      );
      final obsidianPos = tester.getTopLeft(
        find.byKey(const ValueKey<String>('palette-card-obsidian_rose')),
      );
      expect(warmPos.dy, lessThanOrEqualTo(studioPos.dy));
      expect(studioPos.dy, lessThan(obsidianPos.dy));

      // Theme mode segmented control: System -> Dark -> Light.
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(preferences.preferences.themeMode, ThemeMode.dark);

      // Pick dark palette independently (Midnight Slate).
      final midnightCard = find.byKey(
        const ValueKey<String>('palette-card-midnight_slate'),
      );
      await tester.ensureVisible(midnightCard);
      await tester.tap(midnightCard);
      await tester.pumpAndSettle();
      expect(preferences.preferences.darkThemeId, 'midnight_slate');
      expect(preferences.preferences.lightThemeId, 'warm_editorial');

      // Switch palette picker tab to Light theme without changing Dark theme.
      final lightTab = find.byKey(AppearanceSettingsSection.lightPickerTabKey);
      await tester.ensureVisible(lightTab);
      await tester.tap(lightTab);
      await tester.pumpAndSettle();

      final studioCard = find.byKey(
        const ValueKey<String>('palette-card-studio_neutral'),
      );
      await tester.ensureVisible(studioCard);
      await tester.tap(studioCard);
      await tester.pumpAndSettle();
      expect(preferences.preferences.lightThemeId, 'studio_neutral');
      expect(preferences.preferences.darkThemeId, 'midnight_slate');

      // Switch to Light mode and confirm live ThemeData updated to Studio Neutral light.
      final lightModeBtn = find.text('Light');
      await tester.ensureVisible(lightModeBtn);
      await tester.tap(lightModeBtn);
      await tester.pumpAndSettle();
      expect(preferences.preferences.themeMode, ThemeMode.light);
      final liveTokens = AgpThemeTokens.of(
        tester.element(find.text('Theme & appearance')),
      );
      expect(liveTokens.canvas, AgpPalettes.studioNeutral.lightTokens.canvas);

      // Custom accent swatch + Clear.
      final forestSwatch = find.byKey(
        const ValueKey<String>('accent-swatch-#2D6A4F'),
      );
      await tester.ensureVisible(forestSwatch);
      await tester.tap(forestSwatch);
      await tester.pumpAndSettle();
      expect(preferences.preferences.customAccentHex, '#2D6A4F');

      final clearAccent = find.byKey(AppearanceSettingsSection.clearAccentKey);
      await tester.ensureVisible(clearAccent);
      await tester.tap(clearAccent);
      await tester.pumpAndSettle();
      expect(preferences.preferences.customAccentHex, isNull);

      // Layout & density selector.
      final compactCard = find.byKey(const ValueKey<String>('density-compact'));
      await tester.ensureVisible(compactCard);
      await tester.tap(compactCard);
      await tester.pumpAndSettle();
      expect(preferences.preferences.density, UiDensity.compact);

      final spaciousCard = find.byKey(
        const ValueKey<String>('density-spacious'),
      );
      await tester.ensureVisible(spaciousCard);
      await tester.tap(spaciousCard);
      await tester.pumpAndSettle();
      expect(preferences.preferences.density, UiDensity.spacious);

      // Font scale slider + live preview badge.
      final slider = find.byKey(AppearanceSettingsSection.fontScaleSliderKey);
      await tester.ensureVisible(slider);
      final sliderWidget = tester.widget<Slider>(slider);
      sliderWidget.onChanged!(1.20);
      await tester.pumpAndSettle();
      expect(preferences.preferences.fontScale, 1.2);
      expect(
        find.descendant(
          of: find.byKey(AppearanceSettingsSection.fontScaleBadgeKey),
          matching: find.text('120%'),
        ),
        findsOneWidget,
      );

      // Composer send shortcut toggle.
      final ctrlEnter = find.byKey(
        const ValueKey<String>('shortcut-ctrl-enter'),
      );
      await tester.ensureVisible(ctrlEnter);
      await tester.tap(ctrlEnter);
      await tester.pumpAndSettle();
      expect(preferences.preferences.sendWithEnter, isFalse);

      // Companion tip + Reset to defaults.
      expect(
        find.textContaining('ask AGP in Chat to switch themes'),
        findsOneWidget,
      );
      final resetBtn = find.byKey(AppearanceSettingsSection.resetButtonKey);
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(preferences.preferences, UiPreferences.defaults);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Models & keys quick-switch, openConnections(), and back() drill-in pop work cleanly',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final settingsKey = GlobalKey<DesktopSettingsPageState>();
      var left = 0;

      await tester.pumpWidget(
        buildApp(
          child: DesktopSettingsPage(
            key: settingsKey,
            controller: controller,
            profiles: null,
            capture: null,
            leave: () => left++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Chat provider, then quick-switch to Connections.
      await tester.tap(find.text('Chat provider'));
      await tester.pumpAndSettle();
      expect(find.text('Active chat model'), findsOneWidget);

      await tester.tap(
        find.byKey(ChatProviderSettingsSection.openConnectionsButtonKey),
      );
      await tester.pumpAndSettle();
      expect(find.text('Keys & saved models'), findsOneWidget);
      expect(find.text('Add connection'), findsOneWidget);

      // Quick-switch back from Connections to Chat provider.
      await tester.tap(
        find.byKey(ConnectionsSettingsSection.openChatProviderButtonKey),
      );
      await tester.pumpAndSettle();
      expect(find.text('Active chat model'), findsOneWidget);

      // openConnections() method jumps directly to Connections.
      settingsKey.currentState!.openConnections();
      await tester.pumpAndSettle();
      expect(find.text('Keys & saved models'), findsOneWidget);

      // Push a detail route inside SettingsSurface -> back() pops it first without leaving!
      final connectionsContext = tester.element(
        find.text('Keys & saved models'),
      );
      openSettingsDetail<void>(
        context: connectionsContext,
        builder: (_) => const Text('Nested detail sheet'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Nested detail sheet'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-drill-back')),
        findsOneWidget,
      );

      await settingsKey.currentState!.back();
      await tester.pumpAndSettle();
      expect(find.text('Nested detail sheet'), findsNothing);
      expect(left, 0);

      // Calling back() at root invokes leave().
      await settingsKey.currentState!.back();
      await tester.pumpAndSettle();
      expect(left, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'viewport sweep 360px to 1280px renders all 7 sections with zero overflows and preserves Advanced contracts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      const viewports = <Size>[
        Size(360, 540),
        Size(390, 640),
        Size(650, 500),
        Size(899, 700),
        Size(900, 700),
        Size(1200, 800),
        Size(1280, 900),
      ];
      const sections = <String>[
        'Appearance',
        'Chat provider',
        'Connections',
        'Transcription',
        'Memory & notes',
        'Integrations',
        'Advanced',
      ];

      await tester.pumpWidget(
        buildApp(
          child: SettingsOverlayHost(
            onClose: () {},
            child: DesktopSettingsPage(
              controller: controller,
              profiles: null,
              capture: null,
              uiPreferences: preferences,
              leave: () {},
            ),
          ),
        ),
      );

      for (final size in viewports) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('Workspace settings'), findsOneWidget);
        for (final label in sections) {
          final target = find.text(label);
          expect(target, findsWidgets);
          await tester.ensureVisible(target.first);
          await tester.tap(target.first);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow or exception in $label at $size',
          );
        }

        // Verify Advanced section contracts.
        expect(find.text('Model overrides'), findsOneWidget);
        expect(find.text('Background synthesis'), findsOneWidget);
        expect(find.text('Retry local indexing'), findsNothing);
        for (final forbidden in const [
          'Local embeddings',
          'Enable local embeddings',
          'Test local model',
          'Advanced index controls',
          'Import offline cache',
        ]) {
          expect(find.text(forbidden), findsNothing);
        }
      }
    },
  );
}
