import 'package:flutter/material.dart';

import '../theme/agp_palettes.dart';
import '../theme/agp_theme_tokens.dart';

/// Layout spacing & control density presets for AGP's desktop UI.
enum UiDensity {
  compact('Compact', 0.85),
  comfortable('Comfortable', 1.0),
  spacious('Spacious', 1.15);

  const UiDensity(this.label, this.scale);

  final String label;
  final double scale;

  static UiDensity? tryParse(Object? raw) {
    if (raw is UiDensity) return raw;
    if (raw is! String) return null;
    return switch (raw.trim().toLowerCase()) {
      'compact' => UiDensity.compact,
      'comfortable' => UiDensity.comfortable,
      'spacious' => UiDensity.spacious,
      _ => null,
    };
  }
}

/// Immutable, validated snapshot of user UI preferences persisted locally.
@immutable
class UiPreferences {
  const UiPreferences({
    this.themeMode = ThemeMode.system,
    this.lightThemeId = AgpPalettes.defaultId,
    this.darkThemeId = AgpPalettes.defaultId,
    this.density = UiDensity.comfortable,
    this.fontScale = defaultFontScale,
    this.sidebarCollapsed = false,
    this.sendWithEnter = true,
    this.customAccentHex,
  });

  /// Creates a [UiPreferences] instance while validating and clamping every
  /// field so invalid palette IDs, font scales, or hex strings are never stored.
  factory UiPreferences.validated({
    ThemeMode themeMode = ThemeMode.system,
    String? lightThemeId,
    String? darkThemeId,
    UiDensity density = UiDensity.comfortable,
    double fontScale = defaultFontScale,
    bool sidebarCollapsed = false,
    bool sendWithEnter = true,
    String? customAccentHex,
  }) => UiPreferences(
    themeMode: themeMode,
    lightThemeId: normalizeThemeId(lightThemeId),
    darkThemeId: normalizeThemeId(darkThemeId),
    density: density,
    fontScale: clampFontScale(fontScale),
    sidebarCollapsed: sidebarCollapsed,
    sendWithEnter: sendWithEnter,
    customAccentHex: normalizeAccentHex(customAccentHex),
  );

  /// Safely deserializes a persisted JSON object, falling back to defaults for
  /// any missing, malformed, or out-of-range fields.
  factory UiPreferences.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final map = Map<Object?, Object?>.from(raw);
    final rawScale = map['fontScale'];
    final parsedScale = rawScale is num ? rawScale.toDouble() : defaultFontScale;
    return UiPreferences.validated(
      themeMode: tryParseThemeMode(map['themeMode']) ?? defaults.themeMode,
      lightThemeId: map['lightThemeId'] is String
          ? map['lightThemeId'] as String
          : defaults.lightThemeId,
      darkThemeId: map['darkThemeId'] is String
          ? map['darkThemeId'] as String
          : defaults.darkThemeId,
      density: UiDensity.tryParse(map['density']) ?? defaults.density,
      fontScale: parsedScale,
      sidebarCollapsed: map['sidebarCollapsed'] is bool
          ? map['sidebarCollapsed'] as bool
          : defaults.sidebarCollapsed,
      sendWithEnter: map['sendWithEnter'] is bool
          ? map['sendWithEnter'] as bool
          : defaults.sendWithEnter,
      customAccentHex: map['customAccentHex'] is String
          ? map['customAccentHex'] as String
          : null,
    );
  }

  static const int schemaVersion = 1;
  static const double minFontScale = 0.85;
  static const double maxFontScale = 1.25;
  static const double defaultFontScale = 1.0;

  static const UiPreferences defaults = UiPreferences();

  final ThemeMode themeMode;
  final String lightThemeId;
  final String darkThemeId;
  final UiDensity density;
  final double fontScale;
  final bool sidebarCollapsed;

  /// When `true`, Enter submits chat input and Shift+Enter inserts a newline.
  /// When `false`, Ctrl/Cmd+Enter submits and Enter inserts a newline.
  final bool sendWithEnter;

  /// Optional validated `#RRGGBB` accent override; `null` uses palette accent.
  final String? customAccentHex;

  static ThemeMode? tryParseThemeMode(Object? raw) {
    if (raw is ThemeMode) return raw;
    if (raw is! String) return null;
    return switch (raw.trim().toLowerCase()) {
      'system' => ThemeMode.system,
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => null,
    };
  }

  static String themeModeName(ThemeMode mode) => switch (mode) {
    ThemeMode.system => 'system',
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
  };

  static String normalizeThemeId(String? id) => AgpPalettes.byId(id).id;

  static double clampFontScale(double value) {
    if (value.isNaN || value.isInfinite) return defaultFontScale;
    final clamped = value.clamp(minFontScale, maxFontScale).toDouble();
    return double.parse(clamped.toStringAsFixed(2));
  }

  static bool isValidAccentHex(String? raw) =>
      AgpThemeTokens.normalizeHexColor(raw) != null;

  static String? normalizeAccentHex(String? raw) =>
      AgpThemeTokens.normalizeHexColor(raw);

  AgpPalette get lightPalette => AgpPalettes.byId(lightThemeId);
  AgpPalette get darkPalette => AgpPalettes.byId(darkThemeId);
  Color? get customAccentColor => AgpThemeTokens.parseHexColor(customAccentHex);

  /// Resolves the effective [Brightness] given the host platform brightness.
  Brightness resolveBrightness(Brightness platformBrightness) =>
      switch (themeMode) {
        ThemeMode.light => Brightness.light,
        ThemeMode.dark => Brightness.dark,
        ThemeMode.system => platformBrightness,
      };

  /// Returns the active [AgpPalette] for a concrete [brightness].
  AgpPalette paletteFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkPalette : lightPalette;

  /// Resolves the complete [AgpThemeTokens] for [brightness], including density,
  /// font scale, and any validated [customAccentHex].
  AgpThemeTokens tokensFor(Brightness brightness) => paletteFor(brightness)
      .tokensFor(
        brightness,
        customAccent: customAccentColor,
        densityScale: density.scale,
        fontScale: fontScale,
      );

  /// Builds a complete Material 3 [ThemeData] for [brightness].
  ThemeData themeDataFor(Brightness brightness) => buildAgpThemeData(
    tokens: tokensFor(brightness),
    densityScale: density.scale,
    fontScale: fontScale,
  );

  /// Builds the tray / GTK companion window palette payload for [brightness].
  Map<String, Object> toTrayPaletteMap(Brightness brightness) =>
      tokensFor(brightness).toTrayPaletteMap();

  UiPreferences copyWith({
    ThemeMode? themeMode,
    String? lightThemeId,
    String? darkThemeId,
    UiDensity? density,
    double? fontScale,
    bool? sidebarCollapsed,
    bool? sendWithEnter,
    String? customAccentHex,
    bool clearCustomAccent = false,
  }) => UiPreferences.validated(
    themeMode: themeMode ?? this.themeMode,
    lightThemeId: lightThemeId ?? this.lightThemeId,
    darkThemeId: darkThemeId ?? this.darkThemeId,
    density: density ?? this.density,
    fontScale: fontScale ?? this.fontScale,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
    sendWithEnter: sendWithEnter ?? this.sendWithEnter,
    customAccentHex: clearCustomAccent
        ? null
        : (customAccentHex ?? this.customAccentHex),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'version': schemaVersion,
    'themeMode': themeModeName(themeMode),
    'lightThemeId': lightThemeId,
    'darkThemeId': darkThemeId,
    'density': density.name,
    'fontScale': fontScale,
    'sidebarCollapsed': sidebarCollapsed,
    'sendWithEnter': sendWithEnter,
    'customAccentHex': customAccentHex,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UiPreferences &&
          themeMode == other.themeMode &&
          lightThemeId == other.lightThemeId &&
          darkThemeId == other.darkThemeId &&
          density == other.density &&
          fontScale == other.fontScale &&
          sidebarCollapsed == other.sidebarCollapsed &&
          sendWithEnter == other.sendWithEnter &&
          customAccentHex == other.customAccentHex;

  @override
  int get hashCode => Object.hash(
    themeMode,
    lightThemeId,
    darkThemeId,
    density,
    fontScale,
    sidebarCollapsed,
    sendWithEnter,
    customAccentHex,
  );

  @override
  String toString() =>
      'UiPreferences(themeMode: ${themeModeName(themeMode)}, '
      'lightThemeId: $lightThemeId, darkThemeId: $darkThemeId, '
      'density: ${density.name}, fontScale: $fontScale, '
      'sidebarCollapsed: $sidebarCollapsed, sendWithEnter: $sendWithEnter, '
      'customAccentHex: $customAccentHex)';
}
