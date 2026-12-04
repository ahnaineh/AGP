import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// Complete semantic design tokens for AGP's desktop UI.
///
/// Attached to [ThemeData.extensions] by [buildAgpThemeData] and retrieved
/// anywhere in the widget tree via `AgpThemeTokens.of(context)`.
@immutable
class AgpThemeTokens extends ThemeExtension<AgpThemeTokens> {
  const AgpThemeTokens({
    required this.brightness,
    required this.canvas,
    required this.sidebarSurface,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSubtle,
    required this.surfaceHover,
    required this.surfaceSelected,
    required this.userBubble,
    required this.userBubbleText,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentHover,
    required this.accentSoft,
    required this.accentForeground,
    required this.companion,
    required this.info,
    required this.infoSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.recording,
    required this.recordingSoft,
    required this.citationBg,
    required this.citationBorder,
    required this.citationText,
    required this.historicalNoticeBg,
    required this.historicalNoticeText,
    required this.codeBg,
    required this.codeBorder,
    required this.codeText,
    this.radiusSm = 6.0,
    this.radiusMd = 10.0,
    this.radiusLg = 14.0,
    this.radiusXl = 20.0,
    this.densityScale = 1.0,
    this.fontScale = 1.0,
    this.contrast = 1.0,
  });

  /// Default Warm Editorial light tokens used as fallback when no extension is
  /// mounted on [ThemeData].
  const AgpThemeTokens.warmEditorialLight()
    : brightness = Brightness.light,
      canvas = const Color(0xFFFAF8F4),
      sidebarSurface = const Color(0xFFF3EFE7),
      surface = const Color(0xFFFFFFFF),
      surfaceElevated = const Color(0xFFFFFFFF),
      surfaceSubtle = const Color(0xFFF0EBE1),
      surfaceHover = const Color(0xFFEBE5DA),
      surfaceSelected = const Color(0xFFE9DFD1),
      userBubble = const Color(0xFFF2EAE0),
      userBubbleText = const Color(0xFF1E1A16),
      borderSubtle = const Color(0xFFE5DDD0),
      borderStrong = const Color(0xFFCFC4B4),
      textPrimary = const Color(0xFF1E1A16),
      textSecondary = const Color(0xFF574E44),
      textMuted = const Color(0xFF83786B),
      accent = const Color(0xFFA94E30),
      accentHover = const Color(0xFF8F3E23),
      accentSoft = const Color(0xFFF5E5DC),
      accentForeground = const Color(0xFFFFFFFF),
      companion = const Color(0xFF5E8A4A),
      info = const Color(0xFF2B5F8F),
      infoSoft = const Color(0xFFE6EFF7),
      success = const Color(0xFF2D6A4F),
      successSoft = const Color(0xFFE3F1EA),
      warning = const Color(0xFF9A5B13),
      warningSoft = const Color(0xFFFBF0DD),
      danger = const Color(0xFFB43C38),
      dangerSoft = const Color(0xFFFCE9E7),
      recording = const Color(0xFFC93B32),
      recordingSoft = const Color(0xFFFDEAE8),
      citationBg = const Color(0xFFF5E5DC),
      citationBorder = const Color(0xFFDFB8A4),
      citationText = const Color(0xFF883920),
      historicalNoticeBg = const Color(0xFFFBF0DD),
      historicalNoticeText = const Color(0xFF7C480D),
      codeBg = const Color(0xFFF3EEE5),
      codeBorder = const Color(0xFFE2D9CA),
      codeText = const Color(0xFF2A241E),
      radiusSm = 6.0,
      radiusMd = 10.0,
      radiusLg = 14.0,
      radiusXl = 20.0,
      densityScale = 1.0,
      fontScale = 1.0,
      contrast = 1.0;

  /// Default Warm Editorial dark tokens used as fallback when no extension is
  /// mounted on [ThemeData].
  const AgpThemeTokens.warmEditorialDark()
    : brightness = Brightness.dark,
      canvas = const Color(0xFF161412),
      sidebarSurface = const Color(0xFF1C1916),
      surface = const Color(0xFF211D1A),
      surfaceElevated = const Color(0xFF292420),
      surfaceSubtle = const Color(0xFF2C2622),
      surfaceHover = const Color(0xFF332C27),
      surfaceSelected = const Color(0xFF3A3029),
      userBubble = const Color(0xFF2E2722),
      userBubbleText = const Color(0xFFF4EFE7),
      borderSubtle = const Color(0xFF332D27),
      borderStrong = const Color(0xFF4A4139),
      textPrimary = const Color(0xFFF4EFE7),
      textSecondary = const Color(0xFFB8ADA0),
      textMuted = const Color(0xFF8A7F72),
      accent = const Color(0xFFE08663),
      accentHover = const Color(0xFFEC9B7A),
      accentSoft = const Color(0xFF3A261E),
      accentForeground = const Color(0xFF1A120E),
      companion = const Color(0xFF9CC27E),
      info = const Color(0xFF7EB6E8),
      infoSoft = const Color(0xFF1B2D3F),
      success = const Color(0xFF74C69D),
      successSoft = const Color(0xFF1A3327),
      warning = const Color(0xFFE6B366),
      warningSoft = const Color(0xFF3A2B16),
      danger = const Color(0xFFF08A84),
      dangerSoft = const Color(0xFF3E201F),
      recording = const Color(0xFFF26B63),
      recordingSoft = const Color(0xFF411F1E),
      citationBg = const Color(0xFF3A261E),
      citationBorder = const Color(0xFF6B4435),
      citationText = const Color(0xFFF3B195),
      historicalNoticeBg = const Color(0xFF382A16),
      historicalNoticeText = const Color(0xFFF0C684),
      codeBg = const Color(0xFF1F1B18),
      codeBorder = const Color(0xFF352E28),
      codeText = const Color(0xFFEDE6DC),
      radiusSm = 6.0,
      radiusMd = 10.0,
      radiusLg = 14.0,
      radiusXl = 20.0,
      densityScale = 1.0,
      fontScale = 1.0,
      contrast = 1.0;

  final Brightness brightness;
  bool get isDark => brightness == Brightness.dark;

  // Surfaces
  final Color canvas;
  final Color sidebarSurface;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSubtle;
  final Color surfaceHover;
  final Color surfaceSelected;
  final Color userBubble;
  final Color userBubbleText;

  // Borders
  final Color borderSubtle;
  final Color borderStrong;

  // Typography / Ink
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  // Brand & Accent
  final Color accent;
  final Color accentHover;
  final Color accentSoft;
  final Color accentForeground;

  /// Duo's own colour: the companion quote mark beside the user's [accent].
  ///
  /// Kept at least 3:1 against [canvas] and visibly distinct from [accent].
  final Color companion;

  /// Ink for Duo's face (eyes, mouth, brows) drawn on top of [companion].
  ///
  /// Uses [textPrimary] or [canvas], whichever reads better against
  /// [companion].
  Color get companionInk {
    final fill = companion.computeLuminance();
    double ratio(Color ink) {
      final l = ink.computeLuminance();
      final hi = l > fill ? l : fill;
      final lo = l > fill ? fill : l;
      return (hi + 0.05) / (lo + 0.05);
    }

    return ratio(textPrimary) >= ratio(canvas) ? textPrimary : canvas;
  }

  // Semantic tones
  final Color info;
  final Color infoSoft;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color recording;
  final Color recordingSoft;

  // Citations, historical notices & code blocks
  final Color citationBg;
  final Color citationBorder;
  final Color citationText;
  final Color historicalNoticeBg;
  final Color historicalNoticeText;
  final Color codeBg;
  final Color codeBorder;
  final Color codeText;

  // Radii & density/type scale
  final double radiusSm;
  final double radiusMd;
  final double radiusLg;
  final double radiusXl;
  final double densityScale;
  final double fontScale;
  final double contrast;

  // Derived spacing tokens scaled by densityScale
  double get spaceXs => 4.0 * densityScale;
  double get spaceSm => 8.0 * densityScale;
  double get spaceMd => 12.0 * densityScale;
  double get spaceLg => 16.0 * densityScale;
  double get spaceXl => 24.0 * densityScale;

  EdgeInsets get cardPadding => EdgeInsets.all(16.0 * densityScale);
  EdgeInsets get pagePadding => EdgeInsets.symmetric(
    horizontal: 24.0 * densityScale,
    vertical: 20.0 * densityScale,
  );

  /// Retrieves [AgpThemeTokens] from the nearest [Theme], falling back cleanly
  /// to Warm Editorial tokens matching the theme's brightness.
  static AgpThemeTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AgpThemeTokens>() ??
        (theme.brightness == Brightness.dark
            ? const AgpThemeTokens.warmEditorialDark()
            : const AgpThemeTokens.warmEditorialLight());
  }

  /// Returns [AgpThemeTokens] if attached to the nearest [Theme], else `null`.
  static AgpThemeTokens? maybeOf(BuildContext context) =>
      Theme.of(context).extension<AgpThemeTokens>();

  /// Formats a [Color] as an uppercase `#RRGGBB` hex string.
  static String colorToHex(Color color) {
    final r = (color.r * 255.0).round().clamp(0, 255);
    final g = (color.g * 255.0).round().clamp(0, 255);
    final b = (color.b * 255.0).round().clamp(0, 255);
    String hex(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#${hex(r)}${hex(g)}${hex(b)}';
  }

  static final RegExp _hexPattern = RegExp(r'^#?([0-9a-fA-F]{6})$');

  /// Validates and normalizes a `#RRGGBB` string (accepting an optional leading
  /// `#`). Returns `null` if invalid or empty.
  static String? normalizeHexColor(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    final match = _hexPattern.firstMatch(trimmed);
    if (match == null) return null;
    return '#${match.group(1)!.toUpperCase()}';
  }

  /// Parses a validated `#RRGGBB` string into a [Color], or returns `null`.
  static Color? parseHexColor(String? raw) {
    final normalized = normalizeHexColor(raw);
    if (normalized == null) return null;
    final value = int.parse(normalized.substring(1), radix: 16);
    return Color(0xFF000000 | value);
  }

  /// Chooses high-contrast foreground text ([Colors.white] or warm near-black)
  /// for a given [background] color using WCAG relative luminance contrast.
  static Color contrastingForeground(Color background) {
    const lightInk = Color(0xFFFFFFFF);
    const darkInk = Color(0xFF141311);
    final bgLum = background.computeLuminance();
    final contrastLight = (1.0 + 0.05) / (bgLum + 0.05);
    final contrastDark = (bgLum + 0.05) / (darkInk.computeLuminance() + 0.05);
    return contrastLight >= contrastDark ? lightInk : darkInk;
  }

  /// Perceptual distance between two colours (Euclidean distance in OKLab).
  ///
  /// About 0.02 is barely noticeable; Duo's [companion] keeps at least
  /// [minCompanionDistance] from [accent] so the two marks never blend.
  static double perceptualDistance(Color a, Color b) {
    final la = _toOklab(a);
    final lb = _toOklab(b);
    final dl = la[0] - lb[0];
    final da = la[1] - lb[1];
    final db = la[2] - lb[2];
    return math.sqrt(dl * dl + da * da + db * db);
  }

  /// Smallest [perceptualDistance] allowed between [companion] and [accent].
  static const double minCompanionDistance = 0.08;

  static List<double> _toOklab(Color color) {
    double linear(double c) => c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    final r = linear(color.r);
    final g = linear(color.g);
    final b = linear(color.b);
    final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    return <double>[
      0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    ];
  }

  static double _cbrt(double v) => math.pow(v, 1 / 3).toDouble();

  /// Derives a harmonious variant of these tokens with a custom [accentColor].
  ///
  /// When the custom accent lands too close to Duo's [companion], Duo takes
  /// the palette's own accent instead so "you" and Duo stay distinguishable.
  AgpThemeTokens withCustomAccent(Color accentColor) {
    final opaque = accentColor.withValues(alpha: 1.0);
    final foreground = contrastingForeground(opaque);
    final hover = isDark
        ? Color.lerp(opaque, Colors.white, 0.14)!
        : Color.lerp(opaque, Colors.black, 0.14)!;
    final soft = Color.lerp(surface, opaque, isDark ? 0.24 : 0.13)!;
    final selected = Color.lerp(sidebarSurface, opaque, isDark ? 0.24 : 0.14)!;
    final citeBorder = Color.lerp(borderSubtle, opaque, isDark ? 0.45 : 0.35)!;
    final citeText = isDark
        ? Color.lerp(opaque, Colors.white, 0.25)!
        : Color.lerp(opaque, Colors.black, 0.20)!;
    var nextCompanion = companion;
    if (perceptualDistance(opaque, companion) < minCompanionDistance &&
        perceptualDistance(opaque, accent) >= minCompanionDistance) {
      nextCompanion = accent;
    }
    return copyWith(
      accent: opaque,
      companion: nextCompanion,
      accentHover: hover,
      accentSoft: soft,
      accentForeground: foreground,
      surfaceSelected: selected,
      citationBg: soft,
      citationBorder: citeBorder,
      citationText: citeText,
    );
  }

  /// Returns a copy with updated layout scaling and contrast factors.
  ///
  /// When [contrast] differs from [this.contrast], subtly boosts (`> 1.0`) or
  /// softens (`< 1.0`) border and secondary/muted text contrast while keeping
  /// WCAG readability intact.
  AgpThemeTokens withLayout({
    double? densityScale,
    double? fontScale,
    double? contrast,
  }) {
    final nextDensity = densityScale ?? this.densityScale;
    final nextFontScale = fontScale ?? this.fontScale;
    final nextContrast = (contrast ?? this.contrast)
        .clamp(0.85, 1.25)
        .toDouble();

    if ((nextContrast - this.contrast).abs() <= 0.0001) {
      return copyWith(
        densityScale: nextDensity,
        fontScale: nextFontScale,
        contrast: nextContrast,
      );
    }

    // Apply contrast relative to neutral (1.0) so tokens adjusted from a base
    // palette cleanly boost or soften borders and secondary/muted ink.
    final delta = ((nextContrast - 1.0) / 0.25).clamp(-1.0, 1.0);
    final Color adjustedBorderSubtle;
    final Color adjustedBorderStrong;
    final Color adjustedTextSecondary;
    final Color adjustedTextMuted;
    final Color adjustedCodeBorder;

    if (delta >= 0) {
      adjustedBorderSubtle = Color.lerp(
        borderSubtle,
        textPrimary,
        delta * 0.22,
      )!;
      adjustedBorderStrong = Color.lerp(
        borderStrong,
        textPrimary,
        delta * 0.28,
      )!;
      adjustedTextSecondary = Color.lerp(
        textSecondary,
        textPrimary,
        delta * 0.38,
      )!;
      adjustedTextMuted = Color.lerp(textMuted, textPrimary, delta * 0.34)!;
      adjustedCodeBorder = Color.lerp(codeBorder, textPrimary, delta * 0.22)!;
    } else {
      final soft = -delta;
      adjustedBorderSubtle = Color.lerp(borderSubtle, surface, soft * 0.32)!;
      adjustedBorderStrong = Color.lerp(borderStrong, surface, soft * 0.25)!;
      // Keep softening gentle on text so WCAG AA (>= 4.5:1) holds across all palettes.
      adjustedTextSecondary = Color.lerp(textSecondary, canvas, soft * 0.10)!;
      adjustedTextMuted = Color.lerp(textMuted, canvas, soft * 0.14)!;
      adjustedCodeBorder = Color.lerp(codeBorder, codeBg, soft * 0.28)!;
    }

    return copyWith(
      borderSubtle: adjustedBorderSubtle,
      borderStrong: adjustedBorderStrong,
      textSecondary: adjustedTextSecondary,
      textMuted: adjustedTextMuted,
      codeBorder: adjustedCodeBorder,
      densityScale: nextDensity,
      fontScale: nextFontScale,
      contrast: nextContrast,
    );
  }

  /// Exports a flat palette map for native companion windows (e.g., the Linux
  /// GTK recording companion window) over a platform method channel.
  Map<String, Object> toTrayPaletteMap() => <String, Object>{
    'background': colorToHex(canvas),
    'surface': colorToHex(surfaceElevated),
    'border': colorToHex(borderSubtle),
    'textPrimary': colorToHex(textPrimary),
    'textSecondary': colorToHex(textSecondary),
    'accent': colorToHex(accent),
    'accentForeground': colorToHex(accentForeground),
    'danger': colorToHex(danger),
    'companion': colorToHex(companion),
    'companionInk': colorToHex(companionInk),
    'recording': colorToHex(recording),
    'isDark': isDark,
  };

  @override
  AgpThemeTokens copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? sidebarSurface,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceSubtle,
    Color? surfaceHover,
    Color? surfaceSelected,
    Color? userBubble,
    Color? userBubbleText,
    Color? borderSubtle,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentHover,
    Color? accentSoft,
    Color? accentForeground,
    Color? companion,
    Color? info,
    Color? infoSoft,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
    Color? recording,
    Color? recordingSoft,
    Color? citationBg,
    Color? citationBorder,
    Color? citationText,
    Color? historicalNoticeBg,
    Color? historicalNoticeText,
    Color? codeBg,
    Color? codeBorder,
    Color? codeText,
    double? radiusSm,
    double? radiusMd,
    double? radiusLg,
    double? radiusXl,
    double? densityScale,
    double? fontScale,
    double? contrast,
  }) => AgpThemeTokens(
    brightness: brightness ?? this.brightness,
    canvas: canvas ?? this.canvas,
    sidebarSurface: sidebarSurface ?? this.sidebarSurface,
    surface: surface ?? this.surface,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
    surfaceHover: surfaceHover ?? this.surfaceHover,
    surfaceSelected: surfaceSelected ?? this.surfaceSelected,
    userBubble: userBubble ?? this.userBubble,
    userBubbleText: userBubbleText ?? this.userBubbleText,
    borderSubtle: borderSubtle ?? this.borderSubtle,
    borderStrong: borderStrong ?? this.borderStrong,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    accent: accent ?? this.accent,
    accentHover: accentHover ?? this.accentHover,
    accentSoft: accentSoft ?? this.accentSoft,
    accentForeground: accentForeground ?? this.accentForeground,
    companion: companion ?? this.companion,
    info: info ?? this.info,
    infoSoft: infoSoft ?? this.infoSoft,
    success: success ?? this.success,
    successSoft: successSoft ?? this.successSoft,
    warning: warning ?? this.warning,
    warningSoft: warningSoft ?? this.warningSoft,
    danger: danger ?? this.danger,
    dangerSoft: dangerSoft ?? this.dangerSoft,
    recording: recording ?? this.recording,
    recordingSoft: recordingSoft ?? this.recordingSoft,
    citationBg: citationBg ?? this.citationBg,
    citationBorder: citationBorder ?? this.citationBorder,
    citationText: citationText ?? this.citationText,
    historicalNoticeBg: historicalNoticeBg ?? this.historicalNoticeBg,
    historicalNoticeText: historicalNoticeText ?? this.historicalNoticeText,
    codeBg: codeBg ?? this.codeBg,
    codeBorder: codeBorder ?? this.codeBorder,
    codeText: codeText ?? this.codeText,
    radiusSm: radiusSm ?? this.radiusSm,
    radiusMd: radiusMd ?? this.radiusMd,
    radiusLg: radiusLg ?? this.radiusLg,
    radiusXl: radiusXl ?? this.radiusXl,
    densityScale: densityScale ?? this.densityScale,
    fontScale: fontScale ?? this.fontScale,
    contrast: contrast ?? this.contrast,
  );

  @override
  AgpThemeTokens lerp(ThemeExtension<AgpThemeTokens>? other, double t) {
    if (other is! AgpThemeTokens) return this;
    return AgpThemeTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      sidebarSurface: Color.lerp(sidebarSurface, other.sidebarSurface, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      surfaceSelected: Color.lerp(surfaceSelected, other.surfaceSelected, t)!,
      userBubble: Color.lerp(userBubble, other.userBubble, t)!,
      userBubbleText: Color.lerp(userBubbleText, other.userBubbleText, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentHover: Color.lerp(accentHover, other.accentHover, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentForeground: Color.lerp(
        accentForeground,
        other.accentForeground,
        t,
      )!,
      companion: Color.lerp(companion, other.companion, t)!,
      info: Color.lerp(info, other.info, t)!,
      infoSoft: Color.lerp(infoSoft, other.infoSoft, t)!,
      success: Color.lerp(success, other.success, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      recording: Color.lerp(recording, other.recording, t)!,
      recordingSoft: Color.lerp(recordingSoft, other.recordingSoft, t)!,
      citationBg: Color.lerp(citationBg, other.citationBg, t)!,
      citationBorder: Color.lerp(citationBorder, other.citationBorder, t)!,
      citationText: Color.lerp(citationText, other.citationText, t)!,
      historicalNoticeBg: Color.lerp(
        historicalNoticeBg,
        other.historicalNoticeBg,
        t,
      )!,
      historicalNoticeText: Color.lerp(
        historicalNoticeText,
        other.historicalNoticeText,
        t,
      )!,
      codeBg: Color.lerp(codeBg, other.codeBg, t)!,
      codeBorder: Color.lerp(codeBorder, other.codeBorder, t)!,
      codeText: Color.lerp(codeText, other.codeText, t)!,
      radiusSm: lerpDouble(radiusSm, other.radiusSm, t)!,
      radiusMd: lerpDouble(radiusMd, other.radiusMd, t)!,
      radiusLg: lerpDouble(radiusLg, other.radiusLg, t)!,
      radiusXl: lerpDouble(radiusXl, other.radiusXl, t)!,
      densityScale: lerpDouble(densityScale, other.densityScale, t)!,
      fontScale: lerpDouble(fontScale, other.fontScale, t)!,
      contrast: lerpDouble(contrast, other.contrast, t)!,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AgpThemeTokens &&
          brightness == other.brightness &&
          canvas == other.canvas &&
          sidebarSurface == other.sidebarSurface &&
          surface == other.surface &&
          surfaceElevated == other.surfaceElevated &&
          surfaceSubtle == other.surfaceSubtle &&
          surfaceHover == other.surfaceHover &&
          surfaceSelected == other.surfaceSelected &&
          userBubble == other.userBubble &&
          userBubbleText == other.userBubbleText &&
          borderSubtle == other.borderSubtle &&
          borderStrong == other.borderStrong &&
          textPrimary == other.textPrimary &&
          textSecondary == other.textSecondary &&
          textMuted == other.textMuted &&
          accent == other.accent &&
          accentHover == other.accentHover &&
          accentSoft == other.accentSoft &&
          accentForeground == other.accentForeground &&
          companion == other.companion &&
          info == other.info &&
          infoSoft == other.infoSoft &&
          success == other.success &&
          successSoft == other.successSoft &&
          warning == other.warning &&
          warningSoft == other.warningSoft &&
          danger == other.danger &&
          dangerSoft == other.dangerSoft &&
          recording == other.recording &&
          recordingSoft == other.recordingSoft &&
          citationBg == other.citationBg &&
          citationBorder == other.citationBorder &&
          citationText == other.citationText &&
          historicalNoticeBg == other.historicalNoticeBg &&
          historicalNoticeText == other.historicalNoticeText &&
          codeBg == other.codeBg &&
          codeBorder == other.codeBorder &&
          codeText == other.codeText &&
          radiusSm == other.radiusSm &&
          radiusMd == other.radiusMd &&
          radiusLg == other.radiusLg &&
          radiusXl == other.radiusXl &&
          densityScale == other.densityScale &&
          fontScale == other.fontScale &&
          contrast == other.contrast;

  @override
  int get hashCode => Object.hashAll([
    brightness,
    canvas,
    sidebarSurface,
    surface,
    surfaceElevated,
    surfaceSubtle,
    surfaceHover,
    surfaceSelected,
    userBubble,
    userBubbleText,
    borderSubtle,
    borderStrong,
    textPrimary,
    textSecondary,
    textMuted,
    accent,
    accentHover,
    accentSoft,
    accentForeground,
    companion,
    info,
    infoSoft,
    success,
    successSoft,
    warning,
    warningSoft,
    danger,
    dangerSoft,
    recording,
    recordingSoft,
    citationBg,
    citationBorder,
    citationText,
    historicalNoticeBg,
    historicalNoticeText,
    codeBg,
    codeBorder,
    codeText,
    radiusSm,
    radiusMd,
    radiusLg,
    radiusXl,
    densityScale,
    fontScale,
    contrast,
  ]);
}

/// Builds a complete Material 3 [ThemeData] configured with AGP's bundled
/// `Lato` typography, surface hierarchy, component styles, and [AgpThemeTokens].
ThemeData buildAgpThemeData({
  required AgpThemeTokens tokens,
  double? densityScale,
  double? fontScale,
  double? contrast,
  VisualDensity? visualDensity,
}) {
  final effectiveDensity = (densityScale ?? tokens.densityScale).clamp(
    0.75,
    1.3,
  );
  final effectiveFontScale = (fontScale ?? tokens.fontScale).clamp(0.85, 1.25);
  final effectiveContrast = (contrast ?? tokens.contrast).clamp(0.85, 1.25);
  final resolvedTokens = tokens.withLayout(
    densityScale: effectiveDensity,
    fontScale: effectiveFontScale,
    contrast: effectiveContrast,
  );

  final effectiveVisualDensity =
      visualDensity ??
      (effectiveDensity < 0.92
          ? const VisualDensity(horizontal: -1.5, vertical: -1.5)
          : effectiveDensity > 1.08
          ? const VisualDensity(horizontal: 1.0, vertical: 1.0)
          : VisualDensity.standard);

  final onError = AgpThemeTokens.contrastingForeground(resolvedTokens.danger);
  final colorScheme = ColorScheme(
    brightness: resolvedTokens.brightness,
    primary: resolvedTokens.accent,
    onPrimary: resolvedTokens.accentForeground,
    primaryContainer: resolvedTokens.accentSoft,
    onPrimaryContainer: resolvedTokens.textPrimary,
    secondary: resolvedTokens.accent,
    onSecondary: resolvedTokens.accentForeground,
    secondaryContainer: resolvedTokens.accentSoft,
    onSecondaryContainer: resolvedTokens.textPrimary,
    tertiary: resolvedTokens.info,
    onTertiary: AgpThemeTokens.contrastingForeground(resolvedTokens.info),
    tertiaryContainer: resolvedTokens.infoSoft,
    onTertiaryContainer: resolvedTokens.info,
    error: resolvedTokens.danger,
    onError: onError,
    errorContainer: resolvedTokens.dangerSoft,
    onErrorContainer: resolvedTokens.danger,
    surface: resolvedTokens.canvas,
    onSurface: resolvedTokens.textPrimary,
    onSurfaceVariant: resolvedTokens.textSecondary,
    surfaceContainerLowest: resolvedTokens.surfaceElevated,
    surfaceContainerLow: resolvedTokens.sidebarSurface,
    surfaceContainer: resolvedTokens.surface,
    surfaceContainerHigh: resolvedTokens.surfaceSubtle,
    surfaceContainerHighest: resolvedTokens.surfaceSelected,
    outline: resolvedTokens.borderStrong,
    outlineVariant: resolvedTokens.borderSubtle,
    shadow: Colors.black.withValues(alpha: resolvedTokens.isDark ? 0.45 : 0.12),
    scrim: Colors.black.withValues(alpha: 0.45),
    inverseSurface: resolvedTokens.textPrimary,
    onInverseSurface: resolvedTokens.canvas,
    inversePrimary: resolvedTokens.accentHover,
  );

  double s(double base) =>
      double.parse((base * effectiveFontScale).toStringAsFixed(2));

  final textTheme = TextTheme(
    displaySmall: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(32),
      fontWeight: FontWeight.w700,
      letterSpacing: -0.7,
      height: 1.18,
      color: resolvedTokens.textPrimary,
    ),
    headlineMedium: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(28),
      fontWeight: FontWeight.w700,
      letterSpacing: -0.6,
      height: 1.22,
      color: resolvedTokens.textPrimary,
    ),
    headlineSmall: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(22),
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
      height: 1.26,
      color: resolvedTokens.textPrimary,
    ),
    titleLarge: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(18),
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      height: 1.3,
      color: resolvedTokens.textPrimary,
    ),
    titleMedium: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(15),
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
      height: 1.35,
      color: resolvedTokens.textPrimary,
    ),
    titleSmall: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(13.5),
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      height: 1.35,
      color: resolvedTokens.textPrimary,
    ),
    bodyLarge: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(15.5),
      fontWeight: FontWeight.w400,
      height: 1.55,
      letterSpacing: 0,
      color: resolvedTokens.textPrimary,
    ),
    bodyMedium: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(14),
      fontWeight: FontWeight.w400,
      height: 1.48,
      letterSpacing: 0,
      color: resolvedTokens.textPrimary,
    ),
    bodySmall: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(12.5),
      fontWeight: FontWeight.w400,
      height: 1.42,
      letterSpacing: 0.05,
      color: resolvedTokens.textSecondary,
    ),
    labelLarge: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(13.5),
      fontWeight: FontWeight.w600,
      letterSpacing: 0.05,
      height: 1.3,
      color: resolvedTokens.textPrimary,
    ),
    labelMedium: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(12),
      fontWeight: FontWeight.w600,
      letterSpacing: 0.12,
      height: 1.3,
      color: resolvedTokens.textSecondary,
    ),
    labelSmall: TextStyle(
      fontFamily: 'Lato',
      fontSize: s(11),
      fontWeight: FontWeight.w600,
      letterSpacing: 0.15,
      height: 1.25,
      color: resolvedTokens.textMuted,
    ),
  );

  final mdRadius = BorderRadius.circular(resolvedTokens.radiusMd);
  final lgRadius = BorderRadius.circular(resolvedTokens.radiusLg);
  final buttonShape = RoundedRectangleBorder(borderRadius: mdRadius);

  final interactiveOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.focused)) {
      return resolvedTokens.accent.withValues(alpha: 0.18);
    }
    if (states.contains(WidgetState.hovered)) {
      return resolvedTokens.surfaceHover.withValues(alpha: 0.85);
    }
    if (states.contains(WidgetState.pressed)) {
      return resolvedTokens.accent.withValues(alpha: 0.14);
    }
    return null;
  });

  OutlineInputBorder inputBorder(Color color, [double width = 1.0]) =>
      OutlineInputBorder(
        borderRadius: mdRadius,
        borderSide: BorderSide(color: color, width: width),
      );

  final buttonMinHeight = (36.0 * effectiveDensity).clamp(30.0, 44.0);
  final inputPadV = (11.0 * effectiveDensity).clamp(8.0, 15.0);
  final inputPadH = (13.0 * effectiveDensity).clamp(10.0, 16.0);

  return ThemeData(
    useMaterial3: true,
    brightness: resolvedTokens.brightness,
    colorScheme: colorScheme,
    fontFamily: 'Lato',
    visualDensity: effectiveVisualDensity,
    scaffoldBackgroundColor: resolvedTokens.canvas,
    canvasColor: resolvedTokens.canvas,
    cardColor: resolvedTokens.surface,
    dividerColor: resolvedTokens.borderSubtle,
    hoverColor: resolvedTokens.surfaceHover,
    focusColor: resolvedTokens.accent.withValues(alpha: 0.22),
    highlightColor: resolvedTokens.surfaceHover.withValues(alpha: 0.6),
    splashFactory: NoSplash.splashFactory,
    textTheme: textTheme.apply(fontFamilyFallback: const ['Noto Sans Arabic']),
    iconTheme: IconThemeData(color: resolvedTokens.textSecondary, size: 19),
    appBarTheme: AppBarThemeData(
      backgroundColor: resolvedTokens.canvas,
      foregroundColor: resolvedTokens.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: resolvedTokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: lgRadius,
        side: BorderSide(color: resolvedTokens.borderSubtle),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: resolvedTokens.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(resolvedTokens.radiusXl),
        side: BorderSide(color: resolvedTokens.borderSubtle),
      ),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: resolvedTokens.surfaceSubtle,
      hintStyle: textTheme.bodyMedium?.copyWith(
        color: resolvedTokens.textMuted,
      ),
      labelStyle: textTheme.bodySmall?.copyWith(
        color: resolvedTokens.textSecondary,
      ),
      contentPadding: EdgeInsets.symmetric(
        horizontal: inputPadH,
        vertical: inputPadV,
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 36),
      enabledBorder: inputBorder(resolvedTokens.borderSubtle),
      border: inputBorder(resolvedTokens.borderSubtle),
      focusedBorder: inputBorder(resolvedTokens.accent, 1.5),
      errorBorder: inputBorder(resolvedTokens.danger),
      focusedErrorBorder: inputBorder(resolvedTokens.danger, 1.5),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return resolvedTokens.surfaceSubtle;
          }
          if (states.contains(WidgetState.hovered)) {
            return resolvedTokens.accentHover;
          }
          return resolvedTokens.accent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return resolvedTokens.textMuted;
          }
          return resolvedTokens.accentForeground;
        }),
        shape: WidgetStatePropertyAll(buttonShape),
        elevation: const WidgetStatePropertyAll(0),
        minimumSize: WidgetStatePropertyAll(Size(0, buttonMinHeight)),
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(
            horizontal: 14 * effectiveDensity,
            vertical: 8 * effectiveDensity,
          ),
        ),
        textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: resolvedTokens.textPrimary,
        shape: buttonShape,
        side: BorderSide(color: resolvedTokens.borderSubtle),
        minimumSize: Size(0, buttonMinHeight),
        padding: EdgeInsets.symmetric(
          horizontal: 12 * effectiveDensity,
          vertical: 8 * effectiveDensity,
        ),
        textStyle: textTheme.labelLarge,
      ).copyWith(overlayColor: interactiveOverlay),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: resolvedTokens.textPrimary,
        shape: buttonShape,
        minimumSize: Size(0, buttonMinHeight),
        padding: EdgeInsets.symmetric(
          horizontal: 10 * effectiveDensity,
          vertical: 6 * effectiveDensity,
        ),
        textStyle: textTheme.labelLarge,
      ).copyWith(overlayColor: interactiveOverlay),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: resolvedTokens.textSecondary,
        shape: buttonShape,
      ).copyWith(overlayColor: interactiveOverlay),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: resolvedTokens.surfaceSubtle,
      selectedColor: resolvedTokens.accentSoft,
      side: BorderSide(color: resolvedTokens.borderSubtle),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(resolvedTokens.radiusSm),
      ),
      labelStyle: textTheme.labelMedium,
      padding: EdgeInsets.symmetric(
        horizontal: 8 * effectiveDensity,
        vertical: 4 * effectiveDensity,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: resolvedTokens.borderSubtle,
      thickness: 1,
      space: 1,
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: Border(bottom: BorderSide(color: resolvedTokens.borderSubtle)),
      collapsedShape: Border(
        bottom: BorderSide(color: resolvedTokens.borderSubtle),
      ),
      iconColor: resolvedTokens.textSecondary,
      collapsedIconColor: resolvedTokens.textMuted,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: resolvedTokens.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: lgRadius,
        side: BorderSide(color: resolvedTokens.borderSubtle),
      ),
      textStyle: textTheme.bodyMedium,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: resolvedTokens.textPrimary,
        borderRadius: BorderRadius.circular(resolvedTokens.radiusSm),
      ),
      textStyle: textTheme.labelSmall?.copyWith(color: resolvedTokens.canvas),
      waitDuration: const Duration(milliseconds: 450),
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: const Radius.circular(6),
      thickness: const WidgetStatePropertyAll(6),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.dragged)) {
          return resolvedTokens.textMuted.withValues(alpha: 0.65);
        }
        return resolvedTokens.borderStrong.withValues(alpha: 0.55);
      }),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return resolvedTokens.accentForeground;
        }
        return resolvedTokens.textMuted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return resolvedTokens.accent;
        }
        return resolvedTokens.surfaceSubtle;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return Colors.transparent;
        }
        return resolvedTokens.borderStrong;
      }),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return resolvedTokens.surfaceSelected;
          }
          return resolvedTokens.surface;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return resolvedTokens.textPrimary;
          }
          return resolvedTokens.textSecondary;
        }),
        side: WidgetStatePropertyAll(
          BorderSide(color: resolvedTokens.borderSubtle),
        ),
        shape: WidgetStatePropertyAll(buttonShape),
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[resolvedTokens],
  );
}
