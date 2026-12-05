import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_agent_actions.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_settings_form.dart';
import 'package:agp/desktop_settings_page.dart';
import 'package:agp/ui/chat/chat_view.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/settings/agent_tools_settings.dart';
import 'package:agp/ui/settings/appearance_settings_section.dart';
import 'package:agp/ui/settings/models_and_keys_section.dart';
import 'package:agp/ui/settings/settings_overlay.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  Widget buildApp({required Widget child, UiPreferencesStore? store}) {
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

      await tester.tap(find.text('AI models').first);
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
      await tester.tap(find.text('AI models').first);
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
    'Appearance section supports color scheme previews, 3-column dual-orb theme cards, copy JSON, interface controls, and reset',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      String? copiedClipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedClipboard = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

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
      // Settings opens on AI models; Appearance is fifth.
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();

      // Breadcrumb header shows Settings / Appearance.
      expect(find.byKey(DesktopSettingsPage.breadcrumbKey), findsOneWidget);
      expect(find.text('Color scheme'), findsOneWidget);
      expect(find.text('Themes'), findsOneWidget);
      expect(find.text('Interface'), findsOneWidget);

      // Duo palettes show first; the rest sit under More themes.
      for (final palette in AgpPalettes.classic) {
        expect(
          find.byKey(AppearanceSettingsSection.themeCardKey(palette.id)),
          findsNothing,
        );
      }
      await tester.tap(find.text('More themes (7)'));
      await tester.pumpAndSettle();

      // All 11 curated palettes are shown in a 3-column desktop grid.
      for (final palette in AgpPalettes.all) {
        expect(
          find.byKey(AppearanceSettingsSection.themeCardKey(palette.id)),
          findsOneWidget,
        );
        expect(
          find.byKey(AppearanceSettingsSection.lightOrbKey(palette.id)),
          findsOneWidget,
        );
        expect(
          find.byKey(AppearanceSettingsSection.darkOrbKey(palette.id)),
          findsOneWidget,
        );
        expect(find.text(palette.name), findsOneWidget);
      }
      final warmPos = tester.getTopLeft(
        find.byKey(AppearanceSettingsSection.themeCardKey('warm_editorial')),
      );
      final studioPos = tester.getTopLeft(
        find.byKey(AppearanceSettingsSection.themeCardKey('studio_neutral')),
      );
      final paperPos = tester.getTopLeft(
        find.byKey(AppearanceSettingsSection.themeCardKey('paper_ink')),
      );
      final nordicPos = tester.getTopLeft(
        find.byKey(AppearanceSettingsSection.themeCardKey('nordic_sand')),
      );
      // 3-column layout: first 3 cards share row 1; 4th card starts row 2.
      expect(warmPos.dy, closeTo(studioPos.dy, 0.5));
      expect(studioPos.dy, closeTo(paperPos.dy, 0.5));
      expect(paperPos.dy, lessThan(nordicPos.dy));

      // Color scheme visual cards: System -> Dark -> Light.
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(preferences.preferences.themeMode, ThemeMode.dark);

      // Click Dark orb independently (Midnight Slate) without changing Light theme.
      final midnightDarkOrb = find.byKey(
        AppearanceSettingsSection.darkOrbKey('midnight_slate'),
      );
      await tester.ensureVisible(midnightDarkOrb);
      await tester.tap(midnightDarkOrb);
      await tester.pumpAndSettle();
      expect(preferences.preferences.darkThemeId, 'midnight_slate');
      expect(preferences.preferences.lightThemeId, 'avocado');

      // Click Light orb independently (Studio Neutral) without changing Dark theme.
      final studioLightOrb = find.byKey(
        AppearanceSettingsSection.lightOrbKey('studio_neutral'),
      );
      await tester.ensureVisible(studioLightOrb);
      await tester.tap(studioLightOrb);
      await tester.pumpAndSettle();
      expect(preferences.preferences.lightThemeId, 'studio_neutral');
      expect(preferences.preferences.darkThemeId, 'midnight_slate');

      // Switch to Light mode and confirm live ThemeData updated to Studio Neutral light.
      final lightModeCard = find.text('Light');
      await tester.ensureVisible(lightModeCard);
      await tester.tap(lightModeCard);
      await tester.pumpAndSettle();
      expect(preferences.preferences.themeMode, ThemeMode.light);
      final liveTokens = AgpThemeTokens.of(
        tester.element(find.text('Color scheme')),
      );
      expect(liveTokens.canvas, AgpPalettes.studioNeutral.lightTokens.canvas);

      // Clicking a theme card body sets BOTH light and dark themes.
      final forestCard = find.byKey(
        AppearanceSettingsSection.themeCardKey('forest_sage'),
      );
      await tester.ensureVisible(forestCard);
      await tester.tap(forestCard);
      await tester.pumpAndSettle();
      expect(preferences.preferences.lightThemeId, 'forest_sage');
      expect(preferences.preferences.darkThemeId, 'forest_sage');

      // Copy theme palette button copies structured JSON to clipboard.
      final copyForest = find.byKey(
        AppearanceSettingsSection.copyPaletteKey('forest_sage'),
      );
      await tester.ensureVisible(copyForest);
      await tester.tap(copyForest);
      await tester.pump();
      expect(copiedClipboard, isNotNull);
      final decodedCopy = jsonDecode(copiedClipboard!) as Map<String, dynamic>;
      expect(decodedCopy['id'], 'forest_sage');
      expect(decodedCopy['name'], 'Forest Sage');
      expect((decodedCopy['light'] as Map)['accent'], '#2F6B48');

      // Contrast slider + live badge.
      final contrastSlider = find.byKey(
        AppearanceSettingsSection.contrastSliderKey,
      );
      await tester.ensureVisible(contrastSlider);
      tester.widget<Slider>(contrastSlider).onChanged!(1.20);
      await tester.pumpAndSettle();
      expect(preferences.preferences.contrast, 1.2);
      expect(
        find.descendant(
          of: find.byKey(AppearanceSettingsSection.contrastBadgeKey),
          matching: find.text('120%'),
        ),
        findsOneWidget,
      );

      // Font scale slider + live badge.
      final slider = find.byKey(AppearanceSettingsSection.fontScaleSliderKey);
      await tester.ensureVisible(slider);
      tester.widget<Slider>(slider).onChanged!(1.15);
      await tester.pumpAndSettle();
      expect(preferences.preferences.fontScale, 1.15);
      expect(
        find.descendant(
          of: find.byKey(AppearanceSettingsSection.fontScaleBadgeKey),
          matching: find.text('115%'),
        ),
        findsOneWidget,
      );

      // Chat width dropdown.
      final chatWidthDropdown = find.byKey(
        AppearanceSettingsSection.chatWidthDropdownKey,
      );
      await tester.ensureVisible(chatWidthDropdown);
      await tester.tap(chatWidthDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wide (960px)').last);
      await tester.pumpAndSettle();
      expect(preferences.preferences.chatWidth, AgpChatWidth.wide);

      // Density dropdown.
      final densityDropdown = find.byKey(
        AppearanceSettingsSection.densityDropdownKey,
      );
      await tester.ensureVisible(densityDropdown);
      await tester.tap(densityDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compact').last);
      await tester.pumpAndSettle();
      expect(preferences.preferences.density, UiDensity.compact);

      await tester.tap(densityDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Spacious').last);
      await tester.pumpAndSettle();
      expect(preferences.preferences.density, UiDensity.spacious);

      // Send shortcut dropdown.
      final shortcutDropdown = find.byKey(
        AppearanceSettingsSection.sendShortcutDropdownKey,
      );
      await tester.ensureVisible(shortcutDropdown);
      await tester.tap(shortcutDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ctrl+Enter to send').last);
      await tester.pumpAndSettle();
      expect(preferences.preferences.sendWithEnter, isFalse);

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

      // Companion tip + Reset defaults.
      expect(find.textContaining('ask Duo to switch themes'), findsOneWidget);
      final resetBtn = find.byKey(AppearanceSettingsSection.resetButtonKey);
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(preferences.preferences, UiPreferences.defaults);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ChatView honors prefs.chatWidth.maxWidth live', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final questionController = TextEditingController();
    final questionFocus = FocusNode();
    addTearDown(questionController.dispose);
    addTearDown(questionFocus.dispose);

    await tester.pumpWidget(
      buildApp(
        child: ChatView(
          controller: controller,
          questionController: questionController,
          questionFocus: questionFocus,
          onAct: (action) => action(),
          onOpenConnections: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    double currentMaxWidth() => tester
        .widget<ConstrainedBox>(find.byKey(ChatView.streamColumnKey))
        .constraints
        .maxWidth;

    expect(currentMaxWidth(), AgpChatWidth.comfortable.maxWidth);

    await preferences.setChatWidth(AgpChatWidth.compact);
    await tester.pumpAndSettle();
    expect(currentMaxWidth(), 680.0);

    await preferences.setChatWidth(AgpChatWidth.wide);
    await tester.pumpAndSettle();
    expect(currentMaxWidth(), 960.0);
  });

  testWidgets(
    'AI models, openConnections(), and back() drill-in pop work cleanly',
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

      // Connections and role assignments share one page.
      await tester.tap(find.text('AI models').first);
      await tester.pumpAndSettle();
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Add connection'), findsOneWidget);
      expect(
        find.byKey(AiModelsSettingsSection.useForGroupKey),
        findsOneWidget,
      );
      for (final role in const [
        'Chat',
        'Memory synthesis',
        'Note suggestions',
        'Chat compaction',
        'Heads-up',
      ]) {
        expect(find.text(role), findsOneWidget, reason: role);
      }

      // openConnections() jumps to AI models from another section.
      await tester.tap(find.text('Appearance').first);
      await tester.pumpAndSettle();
      settingsKey.currentState!.openConnections();
      await tester.pumpAndSettle();
      expect(find.text('Use for'), findsOneWidget);

      // Push a detail route inside SettingsSurface -> back() pops it first without leaving!
      final connectionsContext = tester.element(find.text('Use for'));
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

  testWidgets('every moved setting is still reachable in its new section', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1360, 860);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var openedReview = 0;

    await tester.pumpWidget(
      buildApp(
        child: DesktopSettingsPage(
          controller: controller,
          profiles: null,
          capture: null,
          uiPreferences: preferences,
          headsUpSetting: const SwitchListTile(
            value: false,
            onChanged: null,
            title: Text('Live Heads Up'),
          ),
          headsUpReminders: const Text('Reminder switches'),
          onOpenHeadsUpReview: () => openedReview++,
          leave: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> open(String section) async {
      await tester.tap(find.text(section).first);
      await tester.pumpAndSettle();
    }

    // Settings opens on AI models, and the sections follow what a new user
    // needs first.
    expect(find.text('Use for'), findsOneWidget);
    final tops = [
      for (final label in const [
        'AI models',
        'Recording',
        'Heads Up',
        'Memory',
        'Appearance',
        'Privacy & data',
        'Integrations',
        'Advanced',
      ])
        tester.getTopLeft(find.text(label).first).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));

    // Old Chat provider, Memory & notes models and Advanced overrides.
    await open('AI models');
    for (final label in const [
      'Chat',
      'Memory synthesis',
      'Note suggestions',
      'Chat compaction',
      'Heads-up',
      'Add connection',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    // The Ask me / Auto-accept approval setting from Chat lives here too.
    expect(
      find.byKey(AiModelsSettingsSection.agentActionsGroupKey),
      findsOneWidget,
    );
    expect(find.text('Agent actions'), findsOneWidget);
    expect(controller.agentActions.mode, AgentActionMode.ask);
    await tester.ensureVisible(find.byKey(AgentActionsSetting.selectorKey));
    await tester.tap(
      find.descendant(
        of: find.byKey(AgentActionsSetting.selectorKey),
        matching: find.text('Auto-accept'),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.agentActions.mode, AgentActionMode.auto);
    expect(
      find.text('Duo acts without asking and shows a receipt.'),
      findsOneWidget,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );

    // Old Transcription section. Live Heads Up moved to its own page.
    await open('Recording');
    expect(find.text('Live Heads Up'), findsNothing);
    expect(
      find.text('Transcription requires a recording workspace.'),
      findsOneWidget,
    );

    // Heads Up: the switch, its model, reminders and the review, together.
    await open('Heads Up');
    expect(find.text('Live Heads Up'), findsOneWidget);
    expect(find.text('Heads Up model'), findsOneWidget);
    expect(find.text('Reminder switches'), findsOneWidget);
    await tester.tap(find.byKey(DesktopSettingsPage.headsUpReviewKey));
    await tester.pumpAndSettle();
    expect(openedReview, 1);

    // Memory moved out of the sidebar into Settings.
    await open('Memory');
    expect(find.text('Add memory'), findsOneWidget);
    expect(find.text('Share personal memory with chat'), findsOneWidget);

    // Note wording, background synthesis consent and personal memory moved
    // to Privacy & data; Usage is its second tab.
    await open('Privacy & data');
    expect(find.text('Suggest note wording on save'), findsOneWidget);
    expect(find.text('Background synthesis'), findsOneWidget);
    expect(find.text('Remember what I tell you'), findsNothing);
    await tester.tap(find.byKey(DesktopSettingsPage.personalMemoryLinkKey));
    await tester.pumpAndSettle();
    expect(find.text('Add memory'), findsOneWidget);
    await open('Privacy & data');
    await tester.tap(find.text('Usage'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    expect(find.text('All providers'), findsOneWidget);

    await open('Integrations');
    expect(find.text('Connected apps'), findsOneWidget);
    expect(find.text('MCP servers'), findsOneWidget);

    await open('Advanced');
    expect(find.text('Workspace details'), findsOneWidget);
    expect(find.text('Model overrides'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'viewport sweep 360px to 1280px renders all 8 sections with zero overflows and preserves Advanced contracts',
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
        'AI models',
        'Recording',
        'Heads Up',
        'Memory',
        'Appearance',
        'Privacy & data',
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
        expect(find.text('Workspace details'), findsOneWidget);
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
