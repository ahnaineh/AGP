import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_find.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/settings/appearance_settings_section.dart';
import 'package:agp/ui/shell/agp_sidebar.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/preferences/ui_preferences_tool.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final light = l1 >= l2 ? l1 : l2;
  final dark = l1 >= l2 ? l2 : l1;
  return (light + 0.05) / (dark + 0.05);
}

http.Response _openAiToolCall(
  String name,
  Map<String, Object?> args,
  String callId,
) => http.Response(
  jsonEncode({
    'model': 'explicit-model-id',
    'status': 'completed',
    'usage': {'input_tokens': 500, 'output_tokens': 40},
    'output': [
      {
        'type': 'function_call',
        'status': 'completed',
        'name': name,
        'call_id': callId,
        'arguments': jsonEncode(args),
      },
    ],
  }),
  200,
);

http.Response _openAiMessage(String text) => http.Response(
  jsonEncode({
    'model': 'explicit-model-id',
    'status': 'completed',
    'usage': {'input_tokens': 600, 'output_tokens': 60},
    'output': [
      {
        'type': 'message',
        'role': 'assistant',
        'status': 'completed',
        'content': [
          {'type': 'output_text', 'text': text},
        ],
      },
    ],
  }),
  200,
);

void main() {
  group('AgpPalettes & AgpThemeTokens', () {
    test('provides 11 curated palettes with the Duo palettes first', () {
      expect(AgpPalettes.all, hasLength(11));
      expect(AgpPalettes.ids, <String>[
        'avocado',
        'figs',
        'sea',
        'sunflower',
        'warm_editorial',
        'studio_neutral',
        'paper_ink',
        'nordic_sand',
        'forest_sage',
        'midnight_slate',
        'obsidian_rose',
      ]);
      expect(AgpPalettes.defaultPalette, same(AgpPalettes.avocado));
      expect(AgpPalettes.all[0].name, AgpPalettes.avocado.name);
      expect(AgpPalettes.duo, hasLength(4));
      expect(AgpPalettes.classic, hasLength(7));

      final seenIds = <String>{};
      for (final palette in AgpPalettes.all) {
        expect(
          seenIds.add(palette.id),
          isTrue,
          reason: 'duplicate ${palette.id}',
        );
        expect(palette.name.trim(), isNotEmpty);
        expect(palette.description.trim(), isNotEmpty);
        expect(palette.swatchColors, hasLength(4));
        expect(palette.swatchColorsFor(Brightness.light), hasLength(4));
        expect(palette.swatchColorsFor(Brightness.dark), hasLength(4));
        expect(palette.lightTokens.brightness, Brightness.light);
        expect(palette.darkTokens.brightness, Brightness.dark);
        expect(palette.lightTokens.isDark, isFalse);
        expect(palette.darkTokens.isDark, isTrue);
      }
    });

    test('all 11 palettes meet readable contrast targets in both light and dark modes', () {
      for (final palette in AgpPalettes.all) {
        for (final brightness in Brightness.values) {
          final t = palette.tokensFor(brightness);
          final label = '${palette.id}/${brightness.name}';

          expect(
            _contrastRatio(t.textPrimary, t.canvas),
            greaterThanOrEqualTo(7.0),
            reason: '$label textPrimary on canvas',
          );
          expect(
            _contrastRatio(t.textPrimary, t.surface),
            greaterThanOrEqualTo(7.0),
            reason: '$label textPrimary on surface',
          );
          expect(
            _contrastRatio(t.textSecondary, t.canvas),
            greaterThanOrEqualTo(4.5),
            reason: '$label textSecondary on canvas',
          );
          expect(
            _contrastRatio(t.textSecondary, t.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$label textSecondary on surface',
          );
          expect(
            _contrastRatio(t.accentForeground, t.accent),
            greaterThanOrEqualTo(4.5),
            reason: '$label accentForeground on accent',
          );
          expect(
            _contrastRatio(t.citationText, t.citationBg),
            greaterThanOrEqualTo(4.5),
            reason: '$label citationText on citationBg',
          );
          expect(
            _contrastRatio(t.codeText, t.codeBg),
            greaterThanOrEqualTo(7.0),
            reason: '$label codeText on codeBg',
          );
          expect(
            _contrastRatio(t.historicalNoticeText, t.historicalNoticeBg),
            greaterThanOrEqualTo(4.5),
            reason: '$label historicalNotice',
          );
          expect(
            _contrastRatio(t.companion, t.canvas),
            greaterThanOrEqualTo(3.0),
            reason: '$label companion (Duo) on canvas',
          );
          expect(
            AgpThemeTokens.perceptualDistance(t.companion, t.accent),
            greaterThanOrEqualTo(AgpThemeTokens.minCompanionDistance),
            reason: '$label companion is visibly distinct from accent',
          );
          expect(
            _contrastRatio(t.companionInk, t.companion),
            greaterThanOrEqualTo(3.0),
            reason: '$label Duo face ink on companion',
          );
        }
      }
    });

    test(
      'Duo companion stays distinct when a custom accent collides with it',
      () {
        for (final palette in AgpPalettes.all) {
          for (final brightness in Brightness.values) {
            final base = palette.tokensFor(brightness);
            final custom = palette.tokensFor(
              brightness,
              customAccent: base.companion,
            );
            expect(custom.accent, base.companion.withValues(alpha: 1.0));
            expect(
              AgpThemeTokens.perceptualDistance(
                custom.companion,
                custom.accent,
              ),
              greaterThanOrEqualTo(AgpThemeTokens.minCompanionDistance),
              reason: '${palette.id}/${brightness.name}',
            );
          }
        }
        // A distant custom accent leaves the palette's companion untouched.
        final warm = AgpPalettes.warmEditorial.tokensFor(
          Brightness.light,
          customAccent: const Color(0xFF1D4ED8),
        );
        expect(warm.companion, AgpPalettes.warmEditorial.lightTokens.companion);
      },
    );

    test(
      'Duo palettes keep their documented companion colours where they pass',
      () {
        // docs/visual/duo/README.md `accent`; light Avocado, Sea and Sunflower
        // and dark Figs, Sea and Sunflower are tuned to meet the rules above.
        expect(
          AgpPalettes.avocado.darkTokens.companion,
          const Color(0xFFA9C45A),
        );
        expect(AgpPalettes.figs.lightTokens.companion, const Color(0xFFD9668C));
      },
    );

    test('contrast adjustment shifts borders and secondary ink while preserving WCAG readability across all 11 palettes', () {
      for (final palette in AgpPalettes.all) {
        for (final brightness in Brightness.values) {
          final base = palette.tokensFor(brightness);
          final soft = palette.tokensFor(brightness, contrast: 0.85);
          final high = palette.tokensFor(brightness, contrast: 1.25);
          final label = '${palette.id}/${brightness.name}';

          expect(soft.contrast, 0.85);
          expect(high.contrast, 1.25);
          expect(high.borderSubtle, isNot(equals(base.borderSubtle)));
          expect(soft.borderSubtle, isNot(equals(base.borderSubtle)));
          expect(
            _contrastRatio(high.textSecondary, high.canvas),
            greaterThan(_contrastRatio(base.textSecondary, base.canvas)),
            reason: '$label high contrast boosts textSecondary',
          );
          expect(
            _contrastRatio(soft.textSecondary, soft.canvas),
            greaterThanOrEqualTo(4.5),
            reason:
                '$label soft contrast preserves WCAG AA textSecondary on canvas',
          );
          expect(
            _contrastRatio(soft.textSecondary, soft.surface),
            greaterThanOrEqualTo(4.5),
            reason:
                '$label soft contrast preserves WCAG AA textSecondary on surface',
          );

          // buildAgpThemeData must not double-apply contrast on already-adjusted tokens.
          final theme = buildAgpThemeData(tokens: high, contrast: 1.25);
          expect(theme.extension<AgpThemeTokens>(), equals(high));
        }
      }
    });

    test(
      'palette lookup handles case-insensitivity and falls back to Avocado',
      () {
        expect(AgpPalettes.isValidId('studio_neutral'), isTrue);
        expect(AgpPalettes.isValidId('  STUDIO_NEUTRAL '), isTrue);
        expect(AgpPalettes.isValidId('nonexistent'), isFalse);
        expect(AgpPalettes.isValidId(null), isFalse);

        expect(
          AgpPalettes.tryById('forest_sage'),
          same(AgpPalettes.forestSage),
        );
        expect(AgpPalettes.tryById('unknown'), isNull);
        expect(AgpPalettes.byId('unknown'), same(AgpPalettes.avocado));
        expect(AgpPalettes.byId(null), same(AgpPalettes.avocado));
      },
    );

    test(
      'toTrayPaletteMap exports complete validated hex map and isDark flag',
      () {
        final hexPattern = RegExp(r'^#[0-9A-F]{6}$');
        const colorKeys = <String>[
          'background',
          'surface',
          'border',
          'textPrimary',
          'textSecondary',
          'accent',
          'accentForeground',
          'danger',
          'companion',
          'companionInk',
          'recording',
        ];

        for (final palette in AgpPalettes.all) {
          for (final brightness in Brightness.values) {
            final map = palette.toTrayPaletteMap(brightness);
            expect(map.keys.toSet(), <String>{...colorKeys, 'isDark'});
            expect(map['isDark'], brightness == Brightness.dark);
            for (final key in colorKeys) {
              expect(
                map[key],
                isA<String>().having(
                  (v) => hexPattern.hasMatch(v),
                  'matches #RRGGBB',
                  isTrue,
                ),
                reason: '${palette.id}/${brightness.name}.$key = ${map[key]}',
              );
            }
          }
        }

        // Custom accent override propagates directly into tray map.
        final customMap = AgpPalettes.warmEditorial.toTrayPaletteMap(
          Brightness.dark,
          customAccent: const Color(0xFF1D4ED8),
        );
        expect(customMap['accent'], '#1D4ED8');
        expect(customMap['accentForeground'], '#FFFFFF');
        expect(customMap['isDark'], isTrue);
      },
    );

    test(
      'hex utilities, withCustomAccent, copyWith, and lerp work accurately',
      () {
        expect(AgpThemeTokens.normalizeHexColor('#a1b2c3'), '#A1B2C3');
        expect(AgpThemeTokens.normalizeHexColor('00ff88'), '#00FF88');
        expect(AgpThemeTokens.normalizeHexColor('#123'), isNull);
        expect(AgpThemeTokens.normalizeHexColor('not-a-hex'), isNull);
        expect(AgpThemeTokens.normalizeHexColor(''), isNull);
        expect(
          AgpThemeTokens.parseHexColor('#A94E30'),
          const Color(0xFFA94E30),
        );
        expect(AgpThemeTokens.colorToHex(const Color(0xFFA94E30)), '#A94E30');

        final lightBase = AgpPalettes.warmEditorial.lightTokens;
        final darkAccent = lightBase.withCustomAccent(const Color(0xFF1E3A8A));
        expect(darkAccent.accent, const Color(0xFF1E3A8A));
        expect(darkAccent.accentForeground, const Color(0xFFFFFFFF));

        final brightAccent = lightBase.withCustomAccent(
          const Color(0xFFFDE047),
        );
        expect(brightAccent.accent, const Color(0xFFFDE047));
        expect(brightAccent.accentForeground, const Color(0xFF141311));

        final studioDark = AgpPalettes.studioNeutral.darkTokens;
        final mid = lightBase.lerp(studioDark, 0.5);
        expect(mid.brightness, Brightness.dark);
        expect(lightBase.lerp(studioDark, 0.0), equals(lightBase));
        expect(lightBase.lerp(studioDark, 1.0), equals(studioDark));
        expect(lightBase.copyWith(fontScale: 1.1).fontScale, 1.1);
      },
    );

    testWidgets(
      'buildAgpThemeData mounts Lato font and AgpThemeTokens.of(context)',
      (tester) async {
        final prefs = UiPreferences.validated(
          lightThemeId: 'studio_neutral',
          density: UiDensity.spacious,
          fontScale: 1.15,
          customAccentHex: '#0F766E',
        );
        final theme = prefs.themeDataFor(Brightness.light);
        expect(theme.textTheme.bodyMedium?.fontFamily, 'Lato');
        expect(theme.colorScheme.primary, const Color(0xFF0F766E));

        late AgpThemeTokens readTokens;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) {
                readTokens = AgpThemeTokens.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(readTokens.accent, const Color(0xFF0F766E));
        expect(readTokens.densityScale, UiDensity.spacious.scale);
        expect(readTokens.fontScale, 1.15);
        expect(readTokens.canvas, AgpPalettes.studioNeutral.lightTokens.canvas);
      },
    );

    testWidgets(
      'AgpThemeTokens.of(context) falls back cleanly when extension absent',
      (tester) async {
        late AgpThemeTokens fallbackTokens;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) {
                expect(AgpThemeTokens.maybeOf(context), isNull);
                fallbackTokens = AgpThemeTokens.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(fallbackTokens, equals(AgpPalettes.warmEditorial.darkTokens));
      },
    );
  });

  group('UiPreferences', () {
    test('has expected defaults', () {
      const p = UiPreferences.defaults;
      expect(p.themeMode, ThemeMode.system);
      expect(p.lightThemeId, 'avocado');
      expect(p.darkThemeId, 'avocado');
      expect(p.density, UiDensity.comfortable);
      expect(p.fontScale, 1.0);
      expect(p.contrast, 1.0);
      expect(p.chatWidth, AgpChatWidth.comfortable);
      expect(p.sidebarCollapsed, isFalse);
      expect(p.sendWithEnter, isTrue);
      expect(p.customAccentHex, isNull);
    });

    test(
      'validates palette IDs, clamps fontScale, and normalizes customAccentHex',
      () {
        final p = UiPreferences.validated(
          themeMode: ThemeMode.dark,
          lightThemeId: 'invalid_palette',
          darkThemeId: 'STUDIO_NEUTRAL',
          density: UiDensity.compact,
          fontScale: 2.5,
          contrast: 1.9,
          chatWidth: AgpChatWidth.wide,
          sidebarCollapsed: true,
          sendWithEnter: false,
          customAccentHex: '3b82f6',
        );
        expect(p.lightThemeId, 'avocado');
        expect(p.darkThemeId, 'studio_neutral');
        expect(p.fontScale, UiPreferences.maxFontScale);
        expect(p.contrast, UiPreferences.maxContrast);
        expect(p.chatWidth, AgpChatWidth.wide);
        expect(p.customAccentHex, '#3B82F6');
        expect(p.customAccentColor, const Color(0xFF3B82F6));

        final low = UiPreferences.validated(
          fontScale: 0.2,
          contrast: 0.1,
          customAccentHex: '#ZZZ',
        );
        expect(low.fontScale, UiPreferences.minFontScale);
        expect(low.contrast, UiPreferences.minContrast);
        expect(low.customAccentHex, isNull);

        final nan = UiPreferences.validated(
          fontScale: double.nan,
          contrast: double.nan,
        );
        expect(nan.fontScale, UiPreferences.defaultFontScale);
        expect(nan.contrast, UiPreferences.defaultContrast);
      },
    );

    test(
      'supports independent light and dark themes and resolves brightness',
      () {
        final prefs = UiPreferences.validated(
          themeMode: ThemeMode.system,
          lightThemeId: 'nordic_sand',
          darkThemeId: 'obsidian_rose',
        );
        expect(prefs.resolveBrightness(Brightness.light), Brightness.light);
        expect(prefs.resolveBrightness(Brightness.dark), Brightness.dark);
        expect(
          prefs.paletteFor(Brightness.light),
          same(AgpPalettes.nordicSand),
        );
        expect(
          prefs.paletteFor(Brightness.dark),
          same(AgpPalettes.obsidianRose),
        );

        expect(
          prefs
              .copyWith(themeMode: ThemeMode.dark)
              .resolveBrightness(Brightness.light),
          Brightness.dark,
        );
        expect(
          prefs
              .copyWith(themeMode: ThemeMode.light)
              .resolveBrightness(Brightness.dark),
          Brightness.light,
        );
      },
    );

    test('round-trips JSON and handles malformed input safely', () {
      final original = UiPreferences.validated(
        themeMode: ThemeMode.dark,
        lightThemeId: 'paper_ink',
        darkThemeId: 'midnight_slate',
        density: UiDensity.spacious,
        fontScale: 1.15,
        contrast: 1.15,
        chatWidth: AgpChatWidth.compact,
        sidebarCollapsed: true,
        sendWithEnter: false,
        meetingPanelOpen: false,
        meetingPanelWidth: 400,
        customAccentHex: '#C2410C',
      );
      final encoded = jsonEncode(original.toJson());
      final restored = UiPreferences.fromJson(jsonDecode(encoded));
      expect(restored, equals(original));

      // Legacy JSON without contrast/chatWidth falls back cleanly to defaults.
      final legacy = UiPreferences.fromJson(<String, Object?>{
        'themeMode': 'light',
        'lightThemeId': 'studio_neutral',
      });
      expect(legacy.contrast, UiPreferences.defaultContrast);
      expect(legacy.chatWidth, AgpChatWidth.comfortable);

      final cleared = original.copyWith(clearCustomAccent: true);
      expect(cleared.customAccentHex, isNull);

      expect(
        UiPreferences.fromJson('not a map'),
        equals(UiPreferences.defaults),
      );
      expect(
        UiPreferences.fromJson(<String, Object?>{
          'themeMode': 'invalid',
          'lightThemeId': 123,
          'darkThemeId': 'nope',
          'density': 'tiny',
          'fontScale': 99,
          'contrast': -4,
          'chatWidth': 'gigantic',
          'sidebarCollapsed': 'yes',
          'sendWithEnter': 0,
          'meetingPanelOpen': 'no',
          'meetingPanelWidth': 9000,
          'customAccentHex': 'bad',
        }),
        equals(
          UiPreferences.validated(
            fontScale: UiPreferences.maxFontScale,
            contrast: UiPreferences.minContrast,
            meetingPanelWidth: UiPreferences.maxMeetingPanelWidth,
          ),
        ),
      );
      // The meeting panel starts open at its default width.
      expect(UiPreferences.defaults.meetingPanelOpen, isTrue);
      expect(
        UiPreferences.defaults.meetingPanelWidth,
        UiPreferences.defaultMeetingPanelWidth,
      );
      expect(
        UiPreferences.validated(meetingPanelWidth: 10).meetingPanelWidth,
        UiPreferences.minMeetingPanelWidth,
      );
    });
  });

  group('Theme mode entry points', () {
    test('Ctrl+K Switch theme cycles System, Light, Dark', () {
      ThemeMode next(ThemeMode current) {
        ThemeMode? chosen;
        findActionItems(
          platform: TargetPlatform.linux,
          themeMode: current,
          setThemeMode: (mode) => chosen = mode,
        ).singleWhere((item) => item.title == 'Switch theme').onSelected();
        return chosen!;
      }

      expect(next(ThemeMode.system), ThemeMode.light);
      expect(next(ThemeMode.light), ThemeMode.dark);
      expect(next(ThemeMode.dark), ThemeMode.system);
      final item = findActionItems(
        platform: TargetPlatform.linux,
        themeMode: ThemeMode.light,
        setThemeMode: (_) {},
      ).singleWhere((item) => item.title == 'Switch theme');
      expect(item.subtitle, 'Now Light. Switches to Dark.');
      expect(item.matches('dark mode'), isTrue);
    });

    testWidgets(
      'theme mode moved out of the sidebar into Ctrl+K and Settings › Appearance',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('agp_theme_entry_'),
        ))!;
        final c = (await tester.runAsync(() => DesktopController.open(dir)))!;
        final prefs = UiPreferencesStore.inMemory();
        addTearDown(() async {
          prefs.dispose();
          // Settings can leave a pending provider check; do not let it
          // hold teardown open.
          await tester.runAsync(
            () =>
                c.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
          );
          await tester.runAsync(() => dir.delete(recursive: true));
        });
        expect(prefs.preferences.themeMode, ThemeMode.system);

        await tester.pumpWidget(AgpApp(controller: c, uiPreferences: prefs));
        await tester.pumpAndSettle();

        // No theme toggle in the sidebar any more.
        for (final icon in const [
          Icons.brightness_auto_outlined,
          Icons.light_mode_outlined,
          Icons.dark_mode_outlined,
        ]) {
          expect(
            find.descendant(
              of: find.byType(AgpSidebar),
              matching: find.byIcon(icon),
            ),
            findsNothing,
          );
        }

        // Ctrl+K › Switch theme moves System → Light.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'theme');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Switch theme'));
        await tester.pumpAndSettle();
        expect(prefs.preferences.themeMode, ThemeMode.light);

        // Settings opens on AI models; Appearance's first row picks the mode.
        await tester.tap(
          find.descendant(
            of: find.byType(AgpSidebar),
            matching: find.text('Settings'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Appearance').first);
        await tester.pumpAndSettle();
        final dark = find.byKey(
          AppearanceSettingsSection.themeModeCardKey(ThemeMode.dark),
        );
        await tester.ensureVisible(dark);
        await tester.tap(dark);
        await tester.pumpAndSettle();
        expect(prefs.preferences.themeMode, ThemeMode.dark);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('UiPreferencesStore', () {
    test(
      'inMemory notifies ChangeNotifier and ValueListenable listeners',
      () async {
        final store = UiPreferencesStore.inMemory();
        addTearDown(store.dispose);

        var notifications = 0;
        store.addListener(() => notifications++);

        expect(store.isPersistent, isFalse);
        expect(store.value, equals(UiPreferences.defaults));

        await store.setThemeMode(ThemeMode.dark);
        await store.setLightTheme('paper_ink');
        await store.setDarkTheme('studio_neutral');
        await store.setDensity(UiDensity.compact);
        await store.setFontScale(1.1);
        await store.setContrast(1.15);
        await store.setChatWidth(AgpChatWidth.wide);
        await store.toggleSidebar();
        await store.setSendWithEnter(false);
        await store.setCustomAccentHex('#2563EB');

        expect(notifications, 10);
        expect(store.preferences.themeMode, ThemeMode.dark);
        expect(store.preferences.lightThemeId, 'paper_ink');
        expect(store.preferences.darkThemeId, 'studio_neutral');
        expect(store.preferences.density, UiDensity.compact);
        expect(store.preferences.fontScale, 1.1);
        expect(store.preferences.contrast, 1.15);
        expect(store.preferences.chatWidth, AgpChatWidth.wide);
        expect(store.preferences.sidebarCollapsed, isTrue);
        expect(store.preferences.sendWithEnter, isFalse);
        expect(store.preferences.customAccentHex, '#2563EB');

        await store.setCustomAccentHex('');
        expect(store.preferences.customAccentHex, isNull);

        await store.resetToDefaults();
        expect(store.preferences, equals(UiPreferences.defaults));
        expect(notifications, 12);
      },
    );

    test(
      'persists atomically to ui-preferences.json and restores on reopen',
      () async {
        final dir = await Directory.systemTemp.createTemp('agp-ui-prefs-');
        addTearDown(() => dir.delete(recursive: true));

        final store = await UiPreferencesStore.open(dir);
        expect(store.isPersistent, isTrue);
        expect(store.preferences, equals(UiPreferences.defaults));

        await store.update(
          themeMode: ThemeMode.dark,
          lightThemeId: 'forest_sage',
          darkThemeId: 'midnight_slate',
          density: UiDensity.compact,
          fontScale: 0.9,
          contrast: 1.2,
          chatWidth: AgpChatWidth.compact,
          sidebarCollapsed: true,
          sendWithEnter: false,
          meetingPanelOpen: false,
          meetingPanelWidth: 360,
          customAccentHex: '#B85A3A',
        );
        store.dispose();

        final file = File('${dir.path}/${UiPreferencesStore.fileName}');
        expect(await file.exists(), isTrue);

        final reopened = await UiPreferencesStore.open(dir);
        addTearDown(reopened.dispose);
        expect(reopened.loadError, isNull);
        expect(reopened.preferences.themeMode, ThemeMode.dark);
        expect(reopened.preferences.lightThemeId, 'forest_sage');
        expect(reopened.preferences.darkThemeId, 'midnight_slate');
        expect(reopened.preferences.density, UiDensity.compact);
        expect(reopened.preferences.fontScale, 0.9);
        expect(reopened.preferences.contrast, 1.2);
        expect(reopened.preferences.chatWidth, AgpChatWidth.compact);
        expect(reopened.preferences.sidebarCollapsed, isTrue);
        expect(reopened.preferences.sendWithEnter, isFalse);
        expect(reopened.preferences.customAccentHex, '#B85A3A');
        expect(reopened.preferences.meetingPanelOpen, isFalse);
        expect(reopened.preferences.meetingPanelWidth, 360);

        await reopened.reset();
        final afterReset = await UiPreferencesStore.open(dir);
        addTearDown(afterReset.dispose);
        expect(afterReset.preferences, equals(UiPreferences.defaults));
      },
    );

    test(
      'recovers cleanly from corrupt or oversized preferences files',
      () async {
        final dir = await Directory.systemTemp.createTemp('agp-ui-prefs-bad-');
        addTearDown(() => dir.delete(recursive: true));

        final file = File('${dir.path}/${UiPreferencesStore.fileName}');
        await file.writeAsString('{broken json');

        final store = await UiPreferencesStore.open(dir);
        addTearDown(store.dispose);
        expect(store.preferences, equals(UiPreferences.defaults));
        expect(store.loadError, isNotNull);

        // Oversized file also fails safely back to defaults.
        await file.writeAsString('a' * (70 * 1024));
        await store.load();
        expect(store.preferences, equals(UiPreferences.defaults));
        expect(store.loadError, isNotNull);
      },
    );
  });

  group('UiPreferencesTool', () {
    test(
      'supports get, update, clamping, display-name matching, and reset',
      () async {
        final store = UiPreferencesStore.inMemory();
        addTearDown(store.dispose);
        final tool = UiPreferencesTool(store);

        final initial = await tool.handle(<String, dynamic>{'action': 'get'});
        expect(initial['status'], 'ok');
        expect(initial['action'], 'get');
        expect(initial['available_themes'], hasLength(11));

        // Switch using display name & clamp font_scale + contrast.
        final updated = await tool.handle(<String, dynamic>{
          'action': 'update',
          'theme_mode': 'dark',
          'dark_theme_id': 'Studio Neutral',
          'density': 'compact',
          'font_scale': 1.5,
          'contrast': 1.6,
          'chat_width': 'wide',
          'send_with_enter': false,
          'custom_accent_hex': '#7c3aed',
        });
        expect(updated['status'], 'ok');
        expect(
          updated['changed'],
          containsAll(<String>[
            'theme_mode',
            'dark_theme_id',
            'density',
            'font_scale',
            'contrast',
            'chat_width',
            'send_with_enter',
            'custom_accent_hex',
          ]),
        );
        expect(updated['notes'], isNotEmpty);
        expect(store.preferences.themeMode, ThemeMode.dark);
        expect(store.preferences.darkThemeId, 'studio_neutral');
        expect(store.preferences.lightThemeId, 'avocado');
        expect(store.preferences.density, UiDensity.compact);
        expect(store.preferences.fontScale, UiPreferences.maxFontScale);
        expect(store.preferences.contrast, UiPreferences.maxContrast);
        expect(store.preferences.chatWidth, AgpChatWidth.wide);
        expect(store.preferences.sendWithEnter, isFalse);
        expect(store.preferences.customAccentHex, '#7C3AED');

        // theme_id updates both light and dark themes, and empty hex clears accent.
        await tool.handle(<String, dynamic>{
          'action': 'update',
          'theme_id': 'nordic_sand',
          'custom_accent_hex': '',
        });
        expect(store.preferences.lightThemeId, 'nordic_sand');
        expect(store.preferences.darkThemeId, 'nordic_sand');
        expect(store.preferences.customAccentHex, isNull);

        final reset = await tool.handle(<String, dynamic>{'action': 'reset'});
        expect(reset['action'], 'reset');
        expect(store.preferences, equals(UiPreferences.defaults));
      },
    );

    test(
      'rejects invalid arguments with descriptive FormatException',
      () async {
        final store = UiPreferencesStore.inMemory();
        addTearDown(store.dispose);
        final tool = UiPreferencesTool(store);

        await expectLater(
          tool.handle(<String, dynamic>{'action': 'explode'}),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          tool.handle(<String, dynamic>{'action': 'update'}),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          tool.handle(<String, dynamic>{
            'action': 'update',
            'dark_theme_id': 'neon_vaporwave',
          }),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('studio_neutral'),
            ),
          ),
        );
        await expectLater(
          tool.handle(<String, dynamic>{
            'action': 'update',
            'custom_accent_hex': 'not-a-color',
          }),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          tool.handle(<String, dynamic>{
            'action': 'update',
            'theme_mode': 'sepia',
          }),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          tool.handle(<String, dynamic>{
            'action': 'update',
            'contrast': 'high',
          }),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          tool.handle(<String, dynamic>{
            'action': 'update',
            'chat_width': 'ultra',
          }),
          throwsA(isA<FormatException>()),
        );
      },
    );
  });

  group('DesktopController chat tool integration', () {
    test('registers agp_ui_preferences when UiPreferencesStore is attached and updates live', () async {
      final dir = await Directory.systemTemp.createTemp('agp-ui-chat-');
      final store = await UiPreferencesStore.open(dir);
      final controller = await DesktopController.open(
        dir,
        uiPreferences: store,
      );
      addTearDown(() async {
        await controller.close();
        store.dispose();
        await dir.delete(recursive: true);
      });

      controller.configure(
        SessionProvider(
          LiveProvider.openai,
          'explicit-model-id',
          'OFFLINE-ONLY-SECRET',
        ),
      );

      var liveNotifications = 0;
      store.addListener(() => liveNotifications++);

      var requestCount = 0;
      List<String> advertisedTools = const [];
      Map<String, Object?>? toolErrorResult;
      Map<String, Object?>? toolSuccessResult;

      final client = MockClient((request) async {
        requestCount++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final tools = (body['tools'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map((t) => t['name'] as String)
            .toList();
        advertisedTools = tools;

        if (requestCount == 1) {
          // First test error recovery with an unknown theme name.
          return _openAiToolCall(UiPreferencesTool.toolName, <String, Object?>{
            'action': 'update',
            'dark_theme_id': 'unknown_theme',
          }, 'call-1');
        }
        if (requestCount == 2) {
          final inputs = body['input'] as List<dynamic>;
          final outputItem = inputs.lastWhere(
            (e) => e is Map && e['type'] == 'function_call_output',
          ) as Map<String, dynamic>;
          toolErrorResult = jsonDecode(
            outputItem['output'] as String,
          ) as Map<String, Object?>;
          return _openAiToolCall(UiPreferencesTool.toolName, <String, Object?>{
            'action': 'update',
            'theme_mode': 'dark',
            'dark_theme_id': 'studio_neutral',
            'density': 'compact',
            'send_with_enter': false,
          }, 'call-2');
        }
        final inputs = body['input'] as List<dynamic>;
        final outputItem = inputs.lastWhere(
          (e) => e is Map && e['type'] == 'function_call_output',
        ) as Map<String, dynamic>;
        toolSuccessResult =
            jsonDecode(outputItem['output'] as String) as Map<String, Object?>;
        return _openAiMessage(
          jsonEncode({
            'answer': 'Switched to Studio Neutral dark mode, compact density, and Ctrl+Enter to send.',
            'status': 'answered',
            'citations': <String>[],
          }),
        );
      });

      await controller.ask(
        'Switch to Studio Neutral dark mode, make it compact, and use Ctrl+Enter to send.',
        client: client,
      );

      expect(advertisedTools, contains(UiPreferencesTool.toolName));
      expect(toolErrorResult?['error'], 'invalid_arguments');
      expect(toolSuccessResult?['status'], 'ok');
      expect(liveNotifications, 1);
      expect(store.preferences.themeMode, ThemeMode.dark);
      expect(store.preferences.darkThemeId, 'studio_neutral');
      expect(store.preferences.density, UiDensity.compact);
      expect(store.preferences.sendWithEnter, isFalse);
      expect(controller.turns, hasLength(1));
      expect(
        controller.turns.single.answer?['text'],
        contains('Studio Neutral'),
      );

      // Verify persisted on disk alongside AGP workspace files.
      final reopened = await UiPreferencesStore.open(dir);
      addTearDown(reopened.dispose);
      expect(reopened.preferences, equals(store.preferences));
    });

    test(
      'omits agp_ui_preferences when no UiPreferencesStore is provided',
      () async {
        final dir = await Directory.systemTemp.createTemp('agp-ui-no-prefs-');
        final controller = await DesktopController.open(dir);
        addTearDown(() async {
          await controller.close();
          await dir.delete(recursive: true);
        });

        controller.configure(
          SessionProvider(
            LiveProvider.openai,
            'explicit-model-id',
            'OFFLINE-ONLY-SECRET',
          ),
        );

        List<String> advertisedTools = const [];
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          advertisedTools = (body['tools'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map((t) => t['name'] as String)
              .toList();
          return _openAiMessage(
            jsonEncode({
              'answer': 'Hello!',
              'status': 'answered',
              'citations': <String>[],
            }),
          );
        });

        await controller.ask('Hello', client: client);
        expect(advertisedTools, isNot(contains(UiPreferencesTool.toolName)));
        expect(controller.turns, hasLength(1));
      },
    );

    test('attachUiPreferences enables tool dynamically and serializes concurrent writes', () async {
      final dir = await Directory.systemTemp.createTemp('agp-ui-attach-');
      final controller = await DesktopController.open(dir);
      final store = await UiPreferencesStore.open(dir);
      addTearDown(() async {
        await controller.close();
        store.dispose();
        await dir.delete(recursive: true);
      });

      expect(controller.uiPreferences, isNull);
      controller.attachUiPreferences(store);
      expect(controller.uiPreferences, same(store));

      // Fire concurrent updates to verify atomic write serialization.
      await Future.wait(<Future<Object?>>[
        store.setThemeMode(ThemeMode.light),
        store.setLightTheme('paper_ink'),
        store.setDarkTheme('obsidian_rose'),
        store.setFontScale(1.2),
        store.setSidebarCollapsed(true),
      ]);

      final reopened = await UiPreferencesStore.open(dir);
      addTearDown(reopened.dispose);
      expect(reopened.preferences.themeMode, ThemeMode.light);
      expect(reopened.preferences.lightThemeId, 'paper_ink');
      expect(reopened.preferences.darkThemeId, 'obsidian_rose');
      expect(reopened.preferences.fontScale, 1.2);
      expect(reopened.preferences.sidebarCollapsed, isTrue);
    });
  });
}
