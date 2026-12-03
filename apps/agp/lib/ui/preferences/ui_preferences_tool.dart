import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';

import '../theme/agp_palettes.dart';
import 'ui_preferences.dart';
import 'ui_preferences_store.dart';

/// Chat-companion tool allowing the user to inspect, update, or reset AGP's
/// local UI preferences with immediate live updates.
class UiPreferencesTool {
  const UiPreferencesTool(this.store);

  static const String toolName = 'agp_ui_preferences';

  static const String toolDescription =
      'Inspect, update, or reset the user\'s local AGP desktop UI preferences '
      '(theme_mode, light/dark theme palette, density, font_scale, contrast, '
      'chat_width, sidebar_collapsed, send_with_enter, custom_accent_hex). '
      'Use only when the user asks to view or customize the app interface.';

  static const String promptGuidance =
      'UI customization: when the user asks to change or check the app appearance '
      'or interaction settings (theme mode, light/dark palette, accent color, '
      'contrast, chat width, density, font size, sidebar visibility, or '
      'Enter-to-send behavior), use agp_ui_preferences and briefly confirm what '
      'changed. Only modify UI preferences when the user explicitly asks you to.';

  static Map<String, Object?> get inputSchema => <String, Object?>{
    'type': 'object',
    'properties': <String, Object?>{
      'action': <String, Object?>{
        'type': 'string',
        'enum': <String>['get', 'update', 'reset'],
        'description': 'get to read current preferences and theme IDs, update to change fields, or reset to restore defaults.',
      },
      'theme_mode': <String, Object?>{
        'type': 'string',
        'enum': <String>['system', 'light', 'dark'],
      },
      'theme_id': <String, Object?>{
        'type': 'string',
        'enum': AgpPalettes.ids,
        'description':
            'Sets both light_theme_id and dark_theme_id to the same palette.',
      },
      'light_theme_id': <String, Object?>{
        'type': 'string',
        'enum': AgpPalettes.ids,
      },
      'dark_theme_id': <String, Object?>{
        'type': 'string',
        'enum': AgpPalettes.ids,
      },
      'density': <String, Object?>{
        'type': 'string',
        'enum': <String>['compact', 'comfortable', 'spacious'],
      },
      'font_scale': <String, Object?>{
        'type': 'number',
        'minimum': UiPreferences.minFontScale,
        'maximum': UiPreferences.maxFontScale,
      },
      'contrast': <String, Object?>{
        'type': 'number',
        'minimum': UiPreferences.minContrast,
        'maximum': UiPreferences.maxContrast,
      },
      'chat_width': <String, Object?>{
        'type': 'string',
        'enum': <String>['compact', 'comfortable', 'wide'],
      },
      'sidebar_collapsed': <String, Object?>{'type': 'boolean'},
      'send_with_enter': <String, Object?>{'type': 'boolean'},
      'custom_accent_hex': <String, Object?>{
        'type': 'string',
        'description':
            'Custom #RRGGBB accent color, or empty string "" to clear.',
      },
      'clear_custom_accent': <String, Object?>{'type': 'boolean'},
    },
    'required': <String>['action'],
  };

  final UiPreferencesStore store;

  /// Wraps this handler as a [HostTool] for [AssistantAgent].
  HostTool toHostTool() => HostTool(
    name: toolName,
    description: toolDescription,
    inputSchema: inputSchema,
    call: handle,
    mutatesHostState: true,
    promptGuidance: promptGuidance,
  );

  /// Executes a validated `get`, `update`, or `reset` tool request.
  Future<Map<String, Object?>> handle(Map<String, dynamic> input) async {
    final rawAction = input['action'];
    final action = rawAction is String ? rawAction.trim().toLowerCase() : '';
    return switch (action) {
      'get' => _get(),
      'update' => _update(input),
      'reset' => _reset(),
      _ => throw const FormatException(
        'action must be one of: get, update, reset.',
      ),
    };
  }

  Map<String, Object?> _get() => <String, Object?>{
    'status': 'ok',
    'action': 'get',
    'preferences': _serializePreferences(store.preferences),
    'available_themes': _availableThemes(),
    'theme_modes': const <String>['system', 'light', 'dark'],
    'densities': const <String>['compact', 'comfortable', 'spacious'],
    'chat_widths': const <String>['compact', 'comfortable', 'wide'],
    'font_scale_range': const <String, double>{
      'min': UiPreferences.minFontScale,
      'max': UiPreferences.maxFontScale,
      'default': UiPreferences.defaultFontScale,
    },
    'contrast_range': const <String, double>{
      'min': UiPreferences.minContrast,
      'max': UiPreferences.maxContrast,
      'default': UiPreferences.defaultContrast,
    },
  };

  Future<Map<String, Object?>> _reset() async {
    final updated = await store.resetToDefaults();
    return <String, Object?>{
      'status': 'ok',
      'action': 'reset',
      'summary': 'Reset all UI preferences to Warm Editorial defaults.',
      'preferences': _serializePreferences(updated),
      'available_themes': _availableThemes(),
    };
  }

  Future<Map<String, Object?>> _update(Map<String, dynamic> input) async {
    final before = store.preferences;
    ThemeMode? themeMode;
    String? lightThemeId;
    String? darkThemeId;
    UiDensity? density;
    double? fontScale;
    double? contrast;
    AgpChatWidth? chatWidth;
    bool? sidebarCollapsed;
    bool? sendWithEnter;
    String? customAccentHex;
    var clearCustomAccent = false;

    final provided = <String>[];
    final notes = <String>[];

    Object? readArg(String snake, String camel) =>
        input.containsKey(snake) ? input[snake] : input[camel];

    bool hasArg(String snake, String camel) =>
        input.containsKey(snake) || input.containsKey(camel);

    if (hasArg('theme_mode', 'themeMode')) {
      final raw = readArg('theme_mode', 'themeMode');
      final parsed = UiPreferences.tryParseThemeMode(raw);
      if (parsed == null) {
        throw const FormatException(
          'theme_mode must be one of: system, light, dark.',
        );
      }
      themeMode = parsed;
      provided.add('theme_mode');
    }

    if (hasArg('theme_id', 'themeId')) {
      final resolved = _parseThemeId(
        readArg('theme_id', 'themeId'),
        'theme_id',
      );
      lightThemeId = resolved;
      darkThemeId = resolved;
      provided.add('theme_id');
    }

    if (hasArg('light_theme_id', 'lightThemeId')) {
      lightThemeId = _parseThemeId(
        readArg('light_theme_id', 'lightThemeId'),
        'light_theme_id',
      );
      provided.add('light_theme_id');
    }

    if (hasArg('dark_theme_id', 'darkThemeId')) {
      darkThemeId = _parseThemeId(
        readArg('dark_theme_id', 'darkThemeId'),
        'dark_theme_id',
      );
      provided.add('dark_theme_id');
    }

    if (input.containsKey('density')) {
      final parsed = UiDensity.tryParse(input['density']);
      if (parsed == null) {
        throw const FormatException(
          'density must be one of: compact, comfortable, spacious.',
        );
      }
      density = parsed;
      provided.add('density');
    }

    if (hasArg('font_scale', 'fontScale')) {
      final raw = readArg('font_scale', 'fontScale');
      if (raw is! num || raw.isNaN || raw.isInfinite) {
        throw const FormatException(
          'font_scale must be a number between 0.85 and 1.25.',
        );
      }
      final requested = raw.toDouble();
      final clamped = UiPreferences.clampFontScale(requested);
      if (requested < UiPreferences.minFontScale ||
          requested > UiPreferences.maxFontScale) {
        notes.add(
          'Clamped font_scale from $requested to $clamped '
          '(valid range ${UiPreferences.minFontScale}..${UiPreferences.maxFontScale}).',
        );
      }
      fontScale = clamped;
      provided.add('font_scale');
    }

    if (input.containsKey('contrast')) {
      final raw = input['contrast'];
      if (raw is! num || raw.isNaN || raw.isInfinite) {
        throw const FormatException(
          'contrast must be a number between 0.85 and 1.25.',
        );
      }
      final requested = raw.toDouble();
      final clamped = UiPreferences.clampContrast(requested);
      if (requested < UiPreferences.minContrast ||
          requested > UiPreferences.maxContrast) {
        notes.add(
          'Clamped contrast from $requested to $clamped '
          '(valid range ${UiPreferences.minContrast}..${UiPreferences.maxContrast}).',
        );
      }
      contrast = clamped;
      provided.add('contrast');
    }

    if (hasArg('chat_width', 'chatWidth')) {
      final parsed = AgpChatWidth.tryParse(readArg('chat_width', 'chatWidth'));
      if (parsed == null) {
        throw const FormatException(
          'chat_width must be one of: compact, comfortable, wide.',
        );
      }
      chatWidth = parsed;
      provided.add('chat_width');
    }

    if (hasArg('sidebar_collapsed', 'sidebarCollapsed')) {
      final raw = readArg('sidebar_collapsed', 'sidebarCollapsed');
      if (raw is! bool) {
        throw const FormatException('sidebar_collapsed must be a boolean.');
      }
      sidebarCollapsed = raw;
      provided.add('sidebar_collapsed');
    }

    if (hasArg('send_with_enter', 'sendWithEnter')) {
      final raw = readArg('send_with_enter', 'sendWithEnter');
      if (raw is! bool) {
        throw const FormatException('send_with_enter must be a boolean.');
      }
      sendWithEnter = raw;
      provided.add('send_with_enter');
    }

    if (hasArg('clear_custom_accent', 'clearCustomAccent')) {
      final raw = readArg('clear_custom_accent', 'clearCustomAccent');
      if (raw is! bool) {
        throw const FormatException('clear_custom_accent must be a boolean.');
      }
      if (raw) {
        clearCustomAccent = true;
        provided.add('custom_accent_hex');
      }
    }

    if (hasArg('custom_accent_hex', 'customAccentHex')) {
      final raw = readArg('custom_accent_hex', 'customAccentHex');
      if (raw == null || (raw is String && raw.trim().isEmpty)) {
        clearCustomAccent = true;
        customAccentHex = null;
      } else if (raw is String) {
        final normalized = UiPreferences.normalizeAccentHex(raw);
        if (normalized == null) {
          throw const FormatException(
            'custom_accent_hex must be a #RRGGBB hex color (for example #A94E30) or empty to clear.',
          );
        }
        clearCustomAccent = false;
        customAccentHex = normalized;
      } else {
        throw const FormatException(
          'custom_accent_hex must be a #RRGGBB string or empty to clear.',
        );
      }
      provided.add('custom_accent_hex');
    }

    if (provided.isEmpty) {
      throw const FormatException(
        'Provide at least one preference field to update: theme_mode, theme_id, '
        'light_theme_id, dark_theme_id, density, font_scale, contrast, '
        'chat_width, sidebar_collapsed, send_with_enter, custom_accent_hex, '
        'or clear_custom_accent.',
      );
    }

    final after = await store.update(
      themeMode: themeMode,
      lightThemeId: lightThemeId,
      darkThemeId: darkThemeId,
      density: density,
      fontScale: fontScale,
      contrast: contrast,
      chatWidth: chatWidth,
      sidebarCollapsed: sidebarCollapsed,
      sendWithEnter: sendWithEnter,
      customAccentHex: customAccentHex,
      clearCustomAccent: clearCustomAccent,
    );

    final changed = <String>[
      if (after.themeMode != before.themeMode) 'theme_mode',
      if (after.lightThemeId != before.lightThemeId) 'light_theme_id',
      if (after.darkThemeId != before.darkThemeId) 'dark_theme_id',
      if (after.density != before.density) 'density',
      if (after.fontScale != before.fontScale) 'font_scale',
      if (after.contrast != before.contrast) 'contrast',
      if (after.chatWidth != before.chatWidth) 'chat_width',
      if (after.sidebarCollapsed != before.sidebarCollapsed)
        'sidebar_collapsed',
      if (after.sendWithEnter != before.sendWithEnter) 'send_with_enter',
      if (after.customAccentHex != before.customAccentHex) 'custom_accent_hex',
    ];

    return <String, Object?>{
      'status': 'ok',
      'action': 'update',
      'changed': changed,
      'summary': _describeChanges(changed, after),
      'preferences': _serializePreferences(after),
      'available_themes': _availableThemes(),
      if (notes.isNotEmpty) 'notes': notes,
    };
  }

  static String _parseThemeId(Object? raw, String field) {
    if (raw is! String || raw.trim().isEmpty) {
      throw FormatException(
        '$field must be one of: ${AgpPalettes.ids.join(', ')}.',
      );
    }
    final normalized = raw.trim().toLowerCase().replaceAll(
      RegExp(r'[\s\-]+'),
      '_',
    );
    final palette = AgpPalettes.tryById(normalized);
    if (palette == null) {
      throw FormatException(
        'Unknown theme "$raw" for $field. Available themes: ${AgpPalettes.ids.join(', ')}.',
      );
    }
    return palette.id;
  }

  static String _describeChanges(List<String> changed, UiPreferences prefs) {
    if (changed.isEmpty) {
      return 'UI preferences already matched the requested settings.';
    }
    final parts = <String>[
      for (final key in changed)
        switch (key) {
          'theme_mode' =>
            'theme mode to ${UiPreferences.themeModeName(prefs.themeMode)}',
          'light_theme_id' => 'light theme to ${prefs.lightPalette.name}',
          'dark_theme_id' => 'dark theme to ${prefs.darkPalette.name}',
          'density' => 'density to ${prefs.density.label.toLowerCase()}',
          'font_scale' => 'font scale to ${prefs.fontScale}',
          'contrast' => 'contrast to ${(prefs.contrast * 100).round()}%',
          'chat_width' =>
            'chat width to ${prefs.chatWidth.label.toLowerCase()}',
          'sidebar_collapsed' =>
            prefs.sidebarCollapsed
                ? 'sidebar to collapsed'
                : 'sidebar to expanded',
          'send_with_enter' =>
            prefs.sendWithEnter
                ? 'chat send shortcut to Enter'
                : 'chat send shortcut to Ctrl/Cmd+Enter',
          'custom_accent_hex' =>
            prefs.customAccentHex == null
                ? 'accent color back to palette default'
                : 'custom accent color to ${prefs.customAccentHex}',
          _ => key,
        },
    ];
    return 'Updated ${parts.join(', ')}.';
  }

  static Map<String, Object?> _serializePreferences(UiPreferences prefs) =>
      <String, Object?>{
        'theme_mode': UiPreferences.themeModeName(prefs.themeMode),
        'light_theme_id': prefs.lightThemeId,
        'light_theme_name': prefs.lightPalette.name,
        'dark_theme_id': prefs.darkThemeId,
        'dark_theme_name': prefs.darkPalette.name,
        'density': prefs.density.name,
        'font_scale': prefs.fontScale,
        'contrast': prefs.contrast,
        'chat_width': prefs.chatWidth.name,
        'sidebar_collapsed': prefs.sidebarCollapsed,
        'send_with_enter': prefs.sendWithEnter,
        'custom_accent_hex': prefs.customAccentHex,
      };

  static List<Map<String, String>> _availableThemes() => <Map<String, String>>[
    for (final palette in AgpPalettes.all)
      <String, String>{
        'id': palette.id,
        'name': palette.name,
        'description': palette.description,
      },
  ];
}
