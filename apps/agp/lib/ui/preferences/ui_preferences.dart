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

/// Preferred maximum message column width for AGP's conversation stream.
enum AgpChatWidth {
  compact('Compact', 680.0),
  comfortable('Comfortable', 780.0),
  wide('Wide', 960.0);

  const AgpChatWidth(this.label, this.maxWidth);

  final String label;
  final double maxWidth;

  static AgpChatWidth? tryParse(Object? raw) {
    if (raw is AgpChatWidth) return raw;
    if (raw is! String) return null;
    return switch (raw.trim().toLowerCase()) {
      'compact' => AgpChatWidth.compact,
      'comfortable' => AgpChatWidth.comfortable,
      'wide' => AgpChatWidth.wide,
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
    this.contrast = defaultContrast,
    this.chatWidth = AgpChatWidth.comfortable,
    this.sidebarCollapsed = false,
    this.sendWithEnter = true,
    this.companionPinned = true,
    this.meetingPanelOpen = true,
    this.meetingPanelWidth = defaultMeetingPanelWidth,
    this.customAccentHex,
    this.hideFromScreenShare = true,
  });

  /// Creates a [UiPreferences] instance while validating and clamping every
  /// field so invalid palette IDs, font scales, contrast, or hex strings are never stored.
  factory UiPreferences.validated({
    ThemeMode themeMode = ThemeMode.system,
    String? lightThemeId,
    String? darkThemeId,
    UiDensity density = UiDensity.comfortable,
    double fontScale = defaultFontScale,
    double contrast = defaultContrast,
    AgpChatWidth chatWidth = AgpChatWidth.comfortable,
    bool sidebarCollapsed = false,
    bool sendWithEnter = true,
    bool companionPinned = true,
    bool meetingPanelOpen = true,
    double meetingPanelWidth = defaultMeetingPanelWidth,
    String? customAccentHex,
    bool hideFromScreenShare = true,
  }) => UiPreferences(
    themeMode: themeMode,
    lightThemeId: normalizeThemeId(lightThemeId),
    darkThemeId: normalizeThemeId(darkThemeId),
    density: density,
    fontScale: clampFontScale(fontScale),
    contrast: clampContrast(contrast),
    chatWidth: chatWidth,
    sidebarCollapsed: sidebarCollapsed,
    sendWithEnter: sendWithEnter,
    companionPinned: companionPinned,
    meetingPanelOpen: meetingPanelOpen,
    meetingPanelWidth: clampMeetingPanelWidth(meetingPanelWidth),
    customAccentHex: normalizeAccentHex(customAccentHex),
    hideFromScreenShare: hideFromScreenShare,
  );

  /// Safely deserializes a persisted JSON object, falling back to defaults for
  /// any missing, malformed, or out-of-range fields.
  factory UiPreferences.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final map = Map<Object?, Object?>.from(raw);
    final rawScale = map['fontScale'];
    final parsedScale = rawScale is num
        ? rawScale.toDouble()
        : defaultFontScale;
    final rawContrast = map['contrast'];
    final parsedContrast = rawContrast is num
        ? rawContrast.toDouble()
        : defaultContrast;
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
      contrast: parsedContrast,
      chatWidth: AgpChatWidth.tryParse(map['chatWidth']) ?? defaults.chatWidth,
      sidebarCollapsed: map['sidebarCollapsed'] is bool
          ? map['sidebarCollapsed'] as bool
          : defaults.sidebarCollapsed,
      sendWithEnter: map['sendWithEnter'] is bool
          ? map['sendWithEnter'] as bool
          : defaults.sendWithEnter,
      companionPinned: map['companionPinned'] is bool
          ? map['companionPinned'] as bool
          : defaults.companionPinned,
      meetingPanelOpen: map['meetingPanelOpen'] is bool
          ? map['meetingPanelOpen'] as bool
          : defaults.meetingPanelOpen,
      meetingPanelWidth: map['meetingPanelWidth'] is num
          ? (map['meetingPanelWidth'] as num).toDouble()
          : defaults.meetingPanelWidth,
      customAccentHex: map['customAccentHex'] is String
          ? map['customAccentHex'] as String
          : null,
      hideFromScreenShare: map['hideFromScreenShare'] is bool
          ? map['hideFromScreenShare'] as bool
          : defaults.hideFromScreenShare,
    );
  }

  static const int schemaVersion = 1;
  static const double minFontScale = 0.85;
  static const double maxFontScale = 1.25;
  static const double defaultFontScale = 1.0;
  static const double minContrast = 0.85;
  static const double maxContrast = 1.25;
  static const double defaultContrast = 1.0;
  static const double minMeetingPanelWidth = 260;
  static const double maxMeetingPanelWidth = 480;
  static const double defaultMeetingPanelWidth = 312;

  static const UiPreferences defaults = UiPreferences();

  final ThemeMode themeMode;
  final String lightThemeId;
  final String darkThemeId;
  final UiDensity density;
  final double fontScale;
  final double contrast;
  final AgpChatWidth chatWidth;
  final bool sidebarCollapsed;

  /// When `true`, Enter submits chat input and Shift+Enter inserts a newline.
  /// When `false`, Ctrl/Cmd+Enter submits and Enter inserts a newline.
  final bool sendWithEnter;

  /// Whether the native recording companion stays above other windows.
  final bool companionPinned;

  /// Whether the Notes and Heads Up panel sits open beside a meeting.
  final bool meetingPanelOpen;

  /// Width of the Notes and Heads Up panel, in logical pixels.
  final double meetingPanelWidth;

  /// Optional validated `#RRGGBB` accent override; `null` uses palette accent.
  final String? customAccentHex;

  /// Whether Duo's windows are left out of screen sharing and recording, so
  /// notes, Heads Up and answers stay private while presenting. On by default.
  final bool hideFromScreenShare;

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

  static double clampContrast(double value) {
    if (value.isNaN || value.isInfinite) return defaultContrast;
    final clamped = value.clamp(minContrast, maxContrast).toDouble();
    return double.parse(clamped.toStringAsFixed(2));
  }

  static double clampMeetingPanelWidth(double value) {
    if (value.isNaN || value.isInfinite) return defaultMeetingPanelWidth;
    return value
        .clamp(minMeetingPanelWidth, maxMeetingPanelWidth)
        .roundToDouble();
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
  /// font scale, contrast, and any validated [customAccentHex].
  AgpThemeTokens tokensFor(Brightness brightness) =>
      paletteFor(brightness).tokensFor(
        brightness,
        customAccent: customAccentColor,
        densityScale: density.scale,
        fontScale: fontScale,
        contrast: contrast,
      );

  /// Builds a complete Material 3 [ThemeData] for [brightness].
  ThemeData themeDataFor(Brightness brightness) => buildAgpThemeData(
    tokens: tokensFor(brightness),
    densityScale: density.scale,
    fontScale: fontScale,
    contrast: contrast,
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
    double? contrast,
    AgpChatWidth? chatWidth,
    bool? sidebarCollapsed,
    bool? sendWithEnter,
    bool? companionPinned,
    bool? meetingPanelOpen,
    double? meetingPanelWidth,
    String? customAccentHex,
    bool clearCustomAccent = false,
    bool? hideFromScreenShare,
  }) => UiPreferences.validated(
    themeMode: themeMode ?? this.themeMode,
    lightThemeId: lightThemeId ?? this.lightThemeId,
    darkThemeId: darkThemeId ?? this.darkThemeId,
    density: density ?? this.density,
    fontScale: fontScale ?? this.fontScale,
    contrast: contrast ?? this.contrast,
    chatWidth: chatWidth ?? this.chatWidth,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
    sendWithEnter: sendWithEnter ?? this.sendWithEnter,
    companionPinned: companionPinned ?? this.companionPinned,
    meetingPanelOpen: meetingPanelOpen ?? this.meetingPanelOpen,
    meetingPanelWidth: meetingPanelWidth ?? this.meetingPanelWidth,
    customAccentHex: clearCustomAccent
        ? null
        : (customAccentHex ?? this.customAccentHex),
    hideFromScreenShare: hideFromScreenShare ?? this.hideFromScreenShare,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'version': schemaVersion,
    'themeMode': themeModeName(themeMode),
    'lightThemeId': lightThemeId,
    'darkThemeId': darkThemeId,
    'density': density.name,
    'fontScale': fontScale,
    'contrast': contrast,
    'chatWidth': chatWidth.name,
    'sidebarCollapsed': sidebarCollapsed,
    'sendWithEnter': sendWithEnter,
    'companionPinned': companionPinned,
    'meetingPanelOpen': meetingPanelOpen,
    'meetingPanelWidth': meetingPanelWidth,
    'customAccentHex': customAccentHex,
    'hideFromScreenShare': hideFromScreenShare,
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
          contrast == other.contrast &&
          chatWidth == other.chatWidth &&
          sidebarCollapsed == other.sidebarCollapsed &&
          sendWithEnter == other.sendWithEnter &&
          companionPinned == other.companionPinned &&
          meetingPanelOpen == other.meetingPanelOpen &&
          meetingPanelWidth == other.meetingPanelWidth &&
          customAccentHex == other.customAccentHex &&
          hideFromScreenShare == other.hideFromScreenShare;

  @override
  int get hashCode => Object.hash(
    themeMode,
    lightThemeId,
    darkThemeId,
    density,
    fontScale,
    contrast,
    chatWidth,
    sidebarCollapsed,
    sendWithEnter,
    companionPinned,
    meetingPanelOpen,
    meetingPanelWidth,
    customAccentHex,
    hideFromScreenShare,
  );

  @override
  String toString() =>
      'UiPreferences(themeMode: ${themeModeName(themeMode)}, '
      'lightThemeId: $lightThemeId, darkThemeId: $darkThemeId, '
      'density: ${density.name}, fontScale: $fontScale, '
      'contrast: $contrast, chatWidth: ${chatWidth.name}, '
      'sidebarCollapsed: $sidebarCollapsed, sendWithEnter: $sendWithEnter, '
      'companionPinned: $companionPinned, meetingPanelOpen: $meetingPanelOpen, '
      'meetingPanelWidth: $meetingPanelWidth, '
      'customAccentHex: $customAccentHex, '
      'hideFromScreenShare: $hideFromScreenShare)';
}
