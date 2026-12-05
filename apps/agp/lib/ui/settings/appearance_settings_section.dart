import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../preferences/ui_preferences.dart';
import '../preferences/ui_preferences_store.dart';
import '../theme/agp_palettes.dart';
import '../theme/agp_theme_tokens.dart';

/// Curated accent swatch presets offered in the Appearance section.
const List<({String hex, String name})> agpAccentPresets =
    <({String hex, String name})>[
      (hex: '#A94E30', name: 'Terracotta'),
      (hex: '#3B5BDB', name: 'Cobalt'),
      (hex: '#2D6A4F', name: 'Forest'),
      (hex: '#9B4163', name: 'Rosewood'),
      (hex: '#B06A1C', name: 'Ochre'),
      (hex: '#1D7874', name: 'Teal'),
      (hex: '#5B52C7', name: 'Indigo'),
      (hex: '#B43C38', name: 'Crimson'),
    ];

/// Settings section for AGP's color scheme, dual-orb palette gallery, and
/// unified interface controls (contrast, font scale, chat width, density,
/// send shortcut, and custom accent).
class AppearanceSettingsSection extends StatefulWidget {
  const AppearanceSettingsSection({super.key, required this.store});

  final UiPreferencesStore store;

  static ValueKey<String> themeModeCardKey(ThemeMode mode) =>
      ValueKey<String>('theme-mode-${mode.name}');
  static ValueKey<String> themeCardKey(String id) =>
      ValueKey<String>('palette-card-$id');
  static ValueKey<String> lightOrbKey(String id) =>
      ValueKey<String>('palette-orb-light-$id');
  static ValueKey<String> darkOrbKey(String id) =>
      ValueKey<String>('palette-orb-dark-$id');
  static ValueKey<String> copyPaletteKey(String id) =>
      ValueKey<String>('palette-copy-$id');

  static const ValueKey<String> contrastSliderKey = ValueKey<String>(
    'appearance-contrast-slider',
  );
  static const ValueKey<String> contrastBadgeKey = ValueKey<String>(
    'appearance-contrast-badge',
  );
  static const ValueKey<String> fontScaleSliderKey = ValueKey<String>(
    'appearance-font-scale-slider',
  );
  static const ValueKey<String> fontScaleBadgeKey = ValueKey<String>(
    'appearance-font-scale-badge',
  );
  static const ValueKey<String> chatWidthDropdownKey = ValueKey<String>(
    'appearance-chat-width-dropdown',
  );
  static const ValueKey<String> densityDropdownKey = ValueKey<String>(
    'appearance-density-dropdown',
  );
  static const ValueKey<String> sendShortcutDropdownKey = ValueKey<String>(
    'appearance-send-shortcut-dropdown',
  );
  static const ValueKey<String> clearAccentKey = ValueKey<String>(
    'appearance-accent-clear',
  );
  static const ValueKey<String> resetButtonKey = ValueKey<String>(
    'appearance-reset-defaults',
  );

  @override
  State<AppearanceSettingsSection> createState() =>
      _AppearanceSettingsSectionState();
}

class _AppearanceSettingsSectionState extends State<AppearanceSettingsSection> {
  String? _copiedPaletteId;
  Timer? _copiedResetTimer;
  bool? _showMoreThemes;

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyPaletteJson(AgpPalette palette) async {
    final summary = const JsonEncoder.withIndent('  ')
        .convert(<String, Object?>{
          'id': palette.id,
          'name': palette.name,
          'light': <String, String>{
            'canvas': AgpThemeTokens.colorToHex(palette.lightTokens.canvas),
            'sidebar': AgpThemeTokens.colorToHex(
              palette.lightTokens.sidebarSurface,
            ),
            'surface': AgpThemeTokens.colorToHex(palette.lightTokens.surface),
            'accent': AgpThemeTokens.colorToHex(palette.lightTokens.accent),
            'textPrimary': AgpThemeTokens.colorToHex(
              palette.lightTokens.textPrimary,
            ),
          },
          'dark': <String, String>{
            'canvas': AgpThemeTokens.colorToHex(palette.darkTokens.canvas),
            'sidebar': AgpThemeTokens.colorToHex(
              palette.darkTokens.sidebarSurface,
            ),
            'surface': AgpThemeTokens.colorToHex(palette.darkTokens.surface),
            'accent': AgpThemeTokens.colorToHex(palette.darkTokens.accent),
            'textPrimary': AgpThemeTokens.colorToHex(
              palette.darkTokens.textPrimary,
            ),
          },
        });
    await Clipboard.setData(ClipboardData(text: summary));
    if (!mounted) return;
    _copiedResetTimer?.cancel();
    setState(() => _copiedPaletteId = palette.id);
    _copiedResetTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted && _copiedPaletteId == palette.id) {
        setState(() => _copiedPaletteId = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return ValueListenableBuilder<UiPreferences>(
      valueListenable: widget.store,
      builder: (context, prefs, _) {
        // Reset leaves the screen sharing choice alone, so it is ignored here.
        final isDefaults =
            prefs ==
            UiPreferences.defaults.copyWith(
              hideFromScreenShare: prefs.hideFromScreenShare,
            );
        final lightPreviewTokens = prefs.tokensFor(Brightness.light);
        final darkPreviewTokens = prefs.tokensFor(Brightness.dark);
        final contrastPercent = (prefs.contrast * 100).round();
        final fontPercent = (prefs.fontScale * 100).round();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Color scheme (3 visual mini-window preview cards in a row)
            Text(
              'Color scheme',
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            LayoutBuilder(
              builder: (context, constraints) {
                final gap = constraints.maxWidth < 440 ? 8.0 : 14.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _ColorSchemePreviewCard(
                        key: AppearanceSettingsSection.themeModeCardKey(
                          ThemeMode.system,
                        ),
                        mode: ThemeMode.system,
                        label: 'System',
                        selected: prefs.themeMode == ThemeMode.system,
                        lightTokens: lightPreviewTokens,
                        darkTokens: darkPreviewTokens,
                        onTap: () =>
                            widget.store.setThemeMode(ThemeMode.system),
                      ),
                    ),
                    SizedBox(width: gap),
                    Expanded(
                      child: _ColorSchemePreviewCard(
                        key: AppearanceSettingsSection.themeModeCardKey(
                          ThemeMode.light,
                        ),
                        mode: ThemeMode.light,
                        label: 'Light',
                        selected: prefs.themeMode == ThemeMode.light,
                        lightTokens: lightPreviewTokens,
                        darkTokens: darkPreviewTokens,
                        onTap: () => widget.store.setThemeMode(ThemeMode.light),
                      ),
                    ),
                    SizedBox(width: gap),
                    Expanded(
                      child: _ColorSchemePreviewCard(
                        key: AppearanceSettingsSection.themeModeCardKey(
                          ThemeMode.dark,
                        ),
                        mode: ThemeMode.dark,
                        label: 'Dark',
                        selected: prefs.themeMode == ThemeMode.dark,
                        lightTokens: lightPreviewTokens,
                        darkTokens: darkPreviewTokens,
                        onTap: () => widget.store.setThemeMode(ThemeMode.dark),
                      ),
                    ),
                  ],
                );
              },
            ),
            SizedBox(height: tokens.spaceXl + 4),

            // 2. Themes (3-column dual-orb theme card grid)
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Themes',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _CompactHeaderPillButton(
                  key: AppearanceSettingsSection.resetButtonKey,
                  icon: Icons.restart_alt_rounded,
                  label: 'Reset defaults',
                  onPressed: isDefaults
                      ? null
                      : () => widget.store.resetToDefaults(),
                ),
              ],
            ),
            SizedBox(height: tokens.spaceMd),
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 12.0;
                final columns = constraints.maxWidth >= 720
                    ? 3
                    : constraints.maxWidth >= 460
                    ? 2
                    : 1;
                final cardWidth =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                Widget card(AgpPalette palette) => SizedBox(
                  width: cardWidth,
                  child: _DualOrbThemeCard(
                    key: AppearanceSettingsSection.themeCardKey(palette.id),
                    palette: palette,
                    isLightSelected: prefs.lightThemeId == palette.id,
                    isDarkSelected: prefs.darkThemeId == palette.id,
                    isCopied: _copiedPaletteId == palette.id,
                    onSelectLight: () => widget.store.setLightTheme(palette.id),
                    onSelectDark: () => widget.store.setDarkTheme(palette.id),
                    onSelectBoth: () => widget.store.update(
                      lightThemeId: palette.id,
                      darkThemeId: palette.id,
                    ),
                    onCopy: () => unawaited(_copyPaletteJson(palette)),
                  ),
                );
                Widget grid(List<AgpPalette> palettes) => Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [for (final palette in palettes) card(palette)],
                );
                final classicSelected = AgpPalettes.classic.any(
                  (p) =>
                      p.id == prefs.lightThemeId || p.id == prefs.darkThemeId,
                );
                final showMore = _showMoreThemes ?? classicSelected;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    grid(AgpPalettes.duo),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _showMoreThemes = !showMore),
                      icon: Icon(
                        showMore
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                      ),
                      label: Text(
                        showMore
                            ? 'Fewer themes'
                            : 'More themes (${AgpPalettes.classic.length})',
                      ),
                    ),
                    if (showMore) ...[
                      const SizedBox(height: 6),
                      grid(AgpPalettes.classic),
                    ],
                  ],
                );
              },
            ),
            SizedBox(height: tokens.spaceXl + 4),

            // 3. Interface (Single unified grouped card with hairline dividers)
            Text(
              'Interface',
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Contrast
                    _InterfaceSettingRow(
                      title: 'Contrast',
                      subtitle: 'Adjust border definition and secondary text contrast.',
                      control: _CompactSliderControl(
                        badgeKey: AppearanceSettingsSection.contrastBadgeKey,
                        sliderKey: AppearanceSettingsSection.contrastSliderKey,
                        badgeLabel: '$contrastPercent%',
                        value: prefs.contrast,
                        min: UiPreferences.minContrast,
                        max: UiPreferences.maxContrast,
                        divisions: 8,
                        onChanged: (value) => widget.store.setContrast(value),
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: tokens.borderSubtle,
                    ),

                    // Font scale
                    _InterfaceSettingRow(
                      title: 'Font scale',
                      subtitle: 'Scale typography across chat, transcripts, and notes.',
                      control: _CompactSliderControl(
                        badgeKey: AppearanceSettingsSection.fontScaleBadgeKey,
                        sliderKey: AppearanceSettingsSection.fontScaleSliderKey,
                        badgeLabel: '$fontPercent%',
                        value: prefs.fontScale,
                        min: UiPreferences.minFontScale,
                        max: UiPreferences.maxFontScale,
                        divisions: 8,
                        onChanged: (value) => widget.store.setFontScale(value),
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: tokens.borderSubtle,
                    ),

                    // Chat width
                    _InterfaceSettingRow(
                      title: 'Chat width',
                      subtitle:
                          'Maximum reading column width for conversations.',
                      control: _CompactSelectDropdown<AgpChatWidth>(
                        dropdownKey:
                            AppearanceSettingsSection.chatWidthDropdownKey,
                        value: prefs.chatWidth,
                        items: [
                          for (final width in AgpChatWidth.values)
                            DropdownMenuItem<AgpChatWidth>(
                              key: ValueKey<String>('chat-width-${width.name}'),
                              value: width,
                              child: Text(
                                '${width.label} (${width.maxWidth.round()}px)',
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            widget.store.setChatWidth(value);
                          }
                        },
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: tokens.borderSubtle,
                    ),

                    // Density
                    _InterfaceSettingRow(
                      title: 'Density',
                      subtitle: 'Tune spacing and control padding across workspace panels.',
                      control: _CompactSelectDropdown<UiDensity>(
                        dropdownKey:
                            AppearanceSettingsSection.densityDropdownKey,
                        value: prefs.density,
                        items: [
                          for (final density in UiDensity.values)
                            DropdownMenuItem<UiDensity>(
                              key: ValueKey<String>('density-${density.name}'),
                              value: density,
                              child: Text(density.label),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            widget.store.setDensity(value);
                          }
                        },
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: tokens.borderSubtle,
                    ),

                    // Send shortcut
                    _InterfaceSettingRow(
                      title: 'Send shortcut',
                      subtitle:
                          'Choose how the Enter key submits messages in chat.',
                      control: _CompactSelectDropdown<bool>(
                        dropdownKey:
                            AppearanceSettingsSection.sendShortcutDropdownKey,
                        value: prefs.sendWithEnter,
                        items: const [
                          DropdownMenuItem<bool>(
                            key: ValueKey<String>('shortcut-enter'),
                            value: true,
                            child: Text('Enter to send'),
                          ),
                          DropdownMenuItem<bool>(
                            key: ValueKey<String>('shortcut-ctrl-enter'),
                            value: false,
                            child: Text('Ctrl+Enter to send'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            widget.store.setSendWithEnter(value);
                          }
                        },
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: tokens.borderSubtle,
                    ),

                    // Custom accent
                    _InterfaceSettingRow(
                      title: 'Custom accent',
                      subtitle: 'Override the active palette accent across controls and citations.',
                      stackBreakpoint: 540,
                      control: _InlineAccentSwatchStrip(
                        selectedHex: prefs.customAccentHex,
                        onSelect: (hex) => widget.store.setCustomAccentHex(hex),
                        onClear: prefs.customAccentHex == null
                            ? null
                            : () => widget.store.setCustomAccentHex(null),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: tokens.spaceMd),

            // Subtle muted footer tip
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                'Tip: You can also ask Duo to switch themes, contrast, chat width or shortcuts.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ColorSchemePreviewCard extends StatefulWidget {
  const _ColorSchemePreviewCard({
    super.key,
    required this.mode,
    required this.label,
    required this.selected,
    required this.lightTokens,
    required this.darkTokens,
    required this.onTap,
  });

  final ThemeMode mode;
  final String label;
  final bool selected;
  final AgpThemeTokens lightTokens;
  final AgpThemeTokens darkTokens;
  final VoidCallback onTap;

  @override
  State<_ColorSchemePreviewCard> createState() =>
      _ColorSchemePreviewCardState();
}

class _ColorSchemePreviewCardState extends State<_ColorSchemePreviewCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final outerRadius = BorderRadius.circular(tokens.radiusLg);
    final innerRadius = BorderRadius.circular(tokens.radiusMd);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: '${widget.label} color scheme',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  borderRadius: outerRadius,
                  border: Border.all(
                    color: widget.selected
                        ? tokens.accent
                        : _hovered
                        ? tokens.borderStrong
                        : tokens.borderSubtle,
                    width: widget.selected ? 2.0 : 1.0,
                  ),
                  boxShadow: widget.selected
                      ? <BoxShadow>[
                          BoxShadow(
                            color: tokens.accent.withValues(alpha: 0.16),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : const <BoxShadow>[],
                ),
                child: ClipRRect(
                  borderRadius: innerRadius,
                  child: AspectRatio(
                    aspectRatio: 16 / 10.5,
                    child: CustomPaint(
                      painter: _MiniAgpShellPainter(
                        mode: widget.mode,
                        lightTokens: widget.lightTokens,
                        darkTokens: widget.darkTokens,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: widget.selected
                      ? tokens.textPrimary
                      : tokens.textSecondary,
                  fontWeight: widget.selected
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniAgpShellPainter extends CustomPainter {
  const _MiniAgpShellPainter({
    required this.mode,
    required this.lightTokens,
    required this.darkTokens,
  });

  final ThemeMode mode;
  final AgpThemeTokens lightTokens;
  final AgpThemeTokens darkTokens;

  @override
  void paint(Canvas canvas, Size size) {
    switch (mode) {
      case ThemeMode.light:
        _paintShell(canvas, size, lightTokens, showInspector: false);
      case ThemeMode.dark:
        _paintShell(canvas, size, darkTokens, showInspector: true);
      case ThemeMode.system:
        final midX = size.width * 0.5;
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(0, 0, midX, size.height));
        _paintShell(canvas, size, lightTokens, showInspector: false);
        canvas.restore();

        canvas.save();
        canvas.clipRect(Rect.fromLTWH(midX, 0, size.width - midX, size.height));
        _paintShell(canvas, size, darkTokens, showInspector: true);
        canvas.restore();

        // Crisp center hairline separating Light and Dark halves.
        final dividerPaint = Paint()
          ..color = darkTokens.borderStrong.withValues(alpha: 0.75)
          ..strokeWidth = 1.0;
        canvas.drawLine(
          Offset(midX, 0),
          Offset(midX, size.height),
          dividerPaint,
        );
    }
  }

  void _paintShell(
    Canvas canvas,
    Size size,
    AgpThemeTokens t, {
    required bool showInspector,
  }) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    // Main canvas background
    paint.color = t.canvas;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);

    // Left sidebar rail
    final sidebarW = w * 0.25;
    paint.color = t.sidebarSurface;
    canvas.drawRect(Rect.fromLTWH(0, 0, sidebarW, h), paint);

    // Sidebar hairline border
    stroke.color = t.borderSubtle;
    canvas.drawLine(Offset(sidebarW, 0), Offset(sidebarW, h), stroke);

    // Sidebar brand dot + title skeleton
    final dotR = (h * 0.032).clamp(2.0, 3.5);
    paint.color = t.accent;
    canvas.drawCircle(Offset(sidebarW * 0.24, h * 0.14), dotR, paint);
    _drawPill(
      canvas,
      Rect.fromLTWH(sidebarW * 0.40, h * 0.125, sidebarW * 0.44, h * 0.032),
      t.textPrimary.withValues(alpha: 0.55),
    );

    // Active sidebar nav pill
    _drawRRect(
      canvas,
      Rect.fromLTWH(sidebarW * 0.12, h * 0.25, sidebarW * 0.76, h * 0.11),
      Radius.circular(h * 0.03),
      t.surfaceSelected,
    );
    _drawPill(
      canvas,
      Rect.fromLTWH(sidebarW * 0.22, h * 0.292, sidebarW * 0.48, h * 0.028),
      t.accent,
    );

    // Inactive sidebar nav lines
    for (var i = 0; i < 3; i++) {
      final y = h * (0.43 + i * 0.11);
      final lineW = sidebarW * (i == 1 ? 0.46 : 0.60);
      _drawPill(
        canvas,
        Rect.fromLTWH(sidebarW * 0.18, y, lineW, h * 0.028),
        t.textMuted.withValues(alpha: 0.45),
      );
    }

    // Content region (between sidebar and optional right inspector)
    final inspectorW = showInspector ? w * 0.27 : 0.0;
    final contentLeft = sidebarW;
    final contentRight = w - inspectorW;
    final contentW = contentRight - contentLeft;

    // Top studio bar line
    final headerH = h * 0.16;
    stroke.color = t.borderSubtle;
    canvas.drawLine(Offset(contentLeft, headerH), Offset(w, headerH), stroke);
    _drawPill(
      canvas,
      Rect.fromLTWH(
        contentLeft + contentW * 0.09,
        h * 0.068,
        contentW * 0.34,
        h * 0.032,
      ),
      t.textPrimary.withValues(alpha: 0.65),
    );

    // User message bubble (top-right inside chat stream)
    final padX = contentW * 0.09;
    final bubbleW = contentW * 0.48;
    final bubbleRect = Rect.fromLTWH(
      contentRight - padX - bubbleW,
      h * 0.24,
      bubbleW,
      h * 0.14,
    );
    _drawRRect(
      canvas,
      bubbleRect,
      Radius.circular(h * 0.05),
      t.userBubble,
      borderColor: t.borderSubtle,
    );
    _drawPill(
      canvas,
      Rect.fromLTWH(
        bubbleRect.left + bubbleW * 0.14,
        bubbleRect.top + bubbleRect.height * 0.40,
        bubbleW * 0.68,
        h * 0.026,
      ),
      t.userBubbleText.withValues(alpha: 0.60),
    );

    // Assistant response skeletons (left-aligned editorial text + citation chip)
    final replyLeft = contentLeft + padX;
    final replyMaxW = contentW - padX * 2;
    _drawPill(
      canvas,
      Rect.fromLTWH(replyLeft, h * 0.45, replyMaxW * 0.86, h * 0.028),
      t.textPrimary.withValues(alpha: 0.58),
    );
    _drawPill(
      canvas,
      Rect.fromLTWH(replyLeft, h * 0.52, replyMaxW * 0.72, h * 0.026),
      t.textSecondary.withValues(alpha: 0.50),
    );
    _drawPill(
      canvas,
      Rect.fromLTWH(replyLeft, h * 0.59, replyMaxW * 0.42, h * 0.026),
      t.textSecondary.withValues(alpha: 0.42),
    );
    // Tiny citation pill next to last line
    _drawRRect(
      canvas,
      Rect.fromLTWH(
        replyLeft + replyMaxW * 0.47,
        h * 0.578,
        replyMaxW * 0.20,
        h * 0.052,
      ),
      Radius.circular(h * 0.026),
      t.citationBg,
      borderColor: t.citationBorder,
    );

    // Floating right evidence / inspector card (visible in Dark & right half of System)
    if (showInspector) {
      final cardMargin = w * 0.028;
      final cardRect = Rect.fromLTWH(
        contentRight + cardMargin * 0.4,
        headerH + h * 0.07,
        inspectorW - cardMargin * 1.3,
        h - headerH - h * 0.14,
      );
      _drawRRect(
        canvas,
        cardRect,
        Radius.circular(h * 0.045),
        t.surfaceElevated,
        borderColor: t.borderSubtle,
      );

      // Tiny semantic dots row inside floating inspector card
      final dotY = cardRect.top + cardRect.height * 0.14;
      final smallR = (h * 0.024).clamp(1.6, 2.8);
      final dotColors = <Color>[t.success, t.info, t.warning];
      for (var i = 0; i < dotColors.length; i++) {
        paint.color = dotColors[i];
        canvas.drawCircle(
          Offset(cardRect.left + cardRect.width * (0.20 + i * 0.22), dotY),
          smallR,
          paint,
        );
      }

      // Mini evidence lines
      final lineLeft = cardRect.left + cardRect.width * 0.14;
      final lineMaxW = cardRect.width * 0.72;
      _drawPill(
        canvas,
        Rect.fromLTWH(
          lineLeft,
          cardRect.top + cardRect.height * 0.32,
          lineMaxW,
          h * 0.025,
        ),
        t.textPrimary.withValues(alpha: 0.52),
      );
      _drawPill(
        canvas,
        Rect.fromLTWH(
          lineLeft,
          cardRect.top + cardRect.height * 0.45,
          lineMaxW * 0.80,
          h * 0.024,
        ),
        t.textSecondary.withValues(alpha: 0.44),
      );
      _drawPill(
        canvas,
        Rect.fromLTWH(
          lineLeft,
          cardRect.top + cardRect.height * 0.58,
          lineMaxW * 0.62,
          h * 0.024,
        ),
        t.textMuted.withValues(alpha: 0.44),
      );
      // Accent highlight bar at bottom of inspector card
      _drawRRect(
        canvas,
        Rect.fromLTWH(
          lineLeft,
          cardRect.bottom - cardRect.height * 0.22,
          lineMaxW * 0.54,
          h * 0.06,
        ),
        Radius.circular(h * 0.025),
        t.accentSoft,
        borderColor: t.accent.withValues(alpha: 0.45),
      );
    }

    // Bottom elevated composer bar + accent send dot
    final composerRect = Rect.fromLTWH(
      contentLeft + padX * 0.85,
      h * 0.75,
      contentW - padX * 1.7,
      h * 0.16,
    );
    _drawRRect(
      canvas,
      composerRect,
      Radius.circular(h * 0.055),
      t.surfaceElevated,
      borderColor: t.borderSubtle,
    );
    _drawPill(
      canvas,
      Rect.fromLTWH(
        composerRect.left + composerRect.width * 0.09,
        composerRect.center.dy - h * 0.013,
        composerRect.width * 0.52,
        h * 0.026,
      ),
      t.textMuted.withValues(alpha: 0.42),
    );
    final sendR = (composerRect.height * 0.30).clamp(2.5, 5.0);
    paint.color = t.accent;
    canvas.drawCircle(
      Offset(
        composerRect.right - sendR - composerRect.height * 0.24,
        composerRect.center.dy,
      ),
      sendR,
      paint,
    );
  }

  void _drawPill(Canvas canvas, Rect rect, Color color) {
    final radius = Radius.circular(rect.height / 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
  }

  void _drawRRect(
    Canvas canvas,
    Rect rect,
    Radius radius,
    Color fill, {
    Color? borderColor,
  }) {
    final rrect = RRect.fromRectAndRadius(rect, radius);
    final fillPaint = Paint()
      ..color = fill
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, fillPaint);
    if (borderColor != null) {
      final strokePaint = Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8;
      canvas.drawRRect(rrect, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniAgpShellPainter oldDelegate) =>
      mode != oldDelegate.mode ||
      lightTokens != oldDelegate.lightTokens ||
      darkTokens != oldDelegate.darkTokens;
}

class _CompactHeaderPillButton extends StatelessWidget {
  const _CompactHeaderPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final enabled = onPressed != null;

    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 14,
        color: enabled ? tokens.textSecondary : tokens.textMuted,
      ),
      label: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: enabled ? tokens.textPrimary : tokens.textMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: tokens.surface,
        side: BorderSide(color: tokens.borderSubtle),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _DualOrbThemeCard extends StatefulWidget {
  const _DualOrbThemeCard({
    super.key,
    required this.palette,
    required this.isLightSelected,
    required this.isDarkSelected,
    required this.isCopied,
    required this.onSelectLight,
    required this.onSelectDark,
    required this.onSelectBoth,
    required this.onCopy,
  });

  final AgpPalette palette;
  final bool isLightSelected;
  final bool isDarkSelected;
  final bool isCopied;
  final VoidCallback onSelectLight;
  final VoidCallback onSelectDark;
  final VoidCallback onSelectBoth;
  final VoidCallback onCopy;

  @override
  State<_DualOrbThemeCard> createState() => _DualOrbThemeCardState();
}

class _DualOrbThemeCardState extends State<_DualOrbThemeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final anySelected = widget.isLightSelected || widget.isDarkSelected;
    final radius = BorderRadius.circular(tokens.radiusLg);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: 'Use for both light and dark',
        waitDuration: const Duration(milliseconds: 550),
        child: Semantics(
          button: true,
          selected: anySelected,
          label: '${widget.palette.name} theme',
          child: Material(
            color: tokens.surface,
            borderRadius: radius,
            child: InkWell(
              borderRadius: radius,
              hoverColor: tokens.surfaceHover.withValues(alpha: 0.45),
              onTap: widget.onSelectBoth,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.fromLTRB(14, 18, 12, 12),
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: _hovered || anySelected
                        ? tokens.borderStrong
                        : tokens.borderSubtle,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Dual tactile gradient orbs centered with a generous center gap
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _PaletteGradientOrb(
                          key: AppearanceSettingsSection.lightOrbKey(
                            widget.palette.id,
                          ),
                          colors: <Color>[
                            widget.palette.lightTokens.canvas,
                            widget.palette.lightTokens.surface,
                            widget.palette.lightTokens.accent,
                          ],
                          rimColor: widget.palette.lightTokens.borderStrong
                              .withValues(alpha: 0.65),
                          isDarkOrb: false,
                          selected: widget.isLightSelected,
                          badgeIcon: Icons.light_mode_rounded,
                          tooltip: 'Use ${widget.palette.name} for light mode',
                          semanticLabel:
                              '${widget.palette.name} light theme orb',
                          onTap: widget.onSelectLight,
                        ),
                        const SizedBox(width: 18),
                        _PaletteGradientOrb(
                          key: AppearanceSettingsSection.darkOrbKey(
                            widget.palette.id,
                          ),
                          colors: <Color>[
                            widget.palette.darkTokens.canvas,
                            widget.palette.darkTokens.surfaceElevated,
                            widget.palette.darkTokens.accent,
                          ],
                          rimColor: Colors.white.withValues(alpha: 0.16),
                          isDarkOrb: true,
                          selected: widget.isDarkSelected,
                          badgeIcon: Icons.dark_mode_rounded,
                          tooltip: 'Use ${widget.palette.name} for dark mode',
                          semanticLabel:
                              '${widget.palette.name} dark theme orb',
                          onTap: widget.onSelectDark,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Bottom row: palette name + copy JSON button
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.palette.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: anySelected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: widget.isCopied
                              ? 'Copied palette JSON'
                              : 'Copy theme palette',
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              key: AppearanceSettingsSection.copyPaletteKey(
                                widget.palette.id,
                              ),
                              borderRadius: BorderRadius.circular(
                                tokens.radiusSm,
                              ),
                              hoverColor: tokens.surfaceHover,
                              onTap: widget.onCopy,
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Icon(
                                  widget.isCopied
                                      ? Icons.check_rounded
                                      : Icons.copy_rounded,
                                  size: 14,
                                  color: widget.isCopied
                                      ? tokens.success
                                      : tokens.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteGradientOrb extends StatefulWidget {
  const _PaletteGradientOrb({
    super.key,
    required this.colors,
    required this.rimColor,
    required this.isDarkOrb,
    required this.selected,
    required this.badgeIcon,
    required this.tooltip,
    required this.semanticLabel,
    required this.onTap,
  });

  final List<Color> colors;
  final Color rimColor;
  final bool isDarkOrb;
  final bool selected;
  final IconData badgeIcon;
  final String tooltip;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  State<_PaletteGradientOrb> createState() => _PaletteGradientOrbState();
}

class _PaletteGradientOrbState extends State<_PaletteGradientOrb> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: widget.tooltip,
        waitDuration: const Duration(milliseconds: 350),
        child: Semantics(
          button: true,
          selected: widget.selected,
          label: widget.semanticLabel,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 54,
                    height: 54,
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: widget.selected
                            ? tokens.accent
                            : _hovered
                            ? tokens.borderStrong
                            : Colors.transparent,
                        width: widget.selected ? 2.0 : 1.5,
                      ),
                    ),
                    child: AnimatedScale(
                      duration: const Duration(milliseconds: 140),
                      scale: _hovered ? 1.04 : 1.0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: widget.colors,
                            stops: const <double>[0.0, 0.48, 1.0],
                          ),
                          border: Border.all(
                            color: widget.rimColor,
                            width: 1.0,
                          ),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: tokens.isDark ? 0.36 : 0.11,
                              ),
                              blurRadius: 7,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              center: const Alignment(-0.35, -0.35),
                              radius: 0.72,
                              colors: <Color>[
                                Colors.white.withValues(
                                  alpha: widget.isDarkOrb ? 0.16 : 0.42,
                                ),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.selected)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 19,
                        height: 19,
                        decoration: BoxDecoration(
                          color: tokens.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: tokens.surface, width: 1.8),
                        ),
                        child: Icon(
                          widget.badgeIcon,
                          size: 11,
                          color: tokens.accentForeground,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InterfaceSettingRow extends StatelessWidget {
  const _InterfaceSettingRow({
    required this.title,
    required this.subtitle,
    required this.control,
    this.stackBreakpoint = 460,
  });

  final String title;
  final String subtitle;
  final Widget control;
  final double stackBreakpoint;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final vPad = (13.0 * tokens.densityScale).clamp(10.0, 16.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < stackBreakpoint;
        final labelBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: stacked ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        );

        if (stacked) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: vPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                labelBlock,
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerLeft, child: control),
              ],
            ),
          );
        }

        return Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: vPad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: labelBlock),
              const SizedBox(width: 16),
              control,
            ],
          ),
        );
      },
    );
  }
}

class _CompactSliderControl extends StatelessWidget {
  const _CompactSliderControl({
    required this.badgeKey,
    required this.sliderKey,
    required this.badgeLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final Key badgeKey;
  final Key sliderKey;
  final String badgeLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: badgeKey,
          constraints: const BoxConstraints(minWidth: 46),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Text(
            badgeLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 152,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: tokens.accent,
              inactiveTrackColor: tokens.surfaceSubtle,
              thumbColor: tokens.accent,
              overlayColor: tokens.accent.withValues(alpha: 0.14),
              trackHeight: 3.0,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 13.0),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            ),
            child: Slider(
              key: sliderKey,
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              label: badgeLabel,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactSelectDropdown<T> extends StatelessWidget {
  const _CompactSelectDropdown({
    required this.dropdownKey,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final Key dropdownKey;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return Container(
      constraints: const BoxConstraints(minHeight: 34),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: dropdownKey,
          value: value,
          isDense: true,
          dropdownColor: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          icon: Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Icon(
              Icons.unfold_more_rounded,
              size: 15,
              color: tokens.textSecondary,
            ),
          ),
          style: theme.textTheme.labelMedium?.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _InlineAccentSwatchStrip extends StatelessWidget {
  const _InlineAccentSwatchStrip({
    required this.selectedHex,
    required this.onSelect,
    required this.onClear,
  });

  final String? selectedHex;
  final ValueChanged<String> onSelect;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return Wrap(
      spacing: 7,
      runSpacing: 7,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final preset in agpAccentPresets)
          _AccentDotButton(
            key: ValueKey<String>('accent-swatch-${preset.hex}'),
            hex: preset.hex,
            label: preset.name,
            selected: selectedHex == preset.hex,
            onTap: () => onSelect(preset.hex),
          ),
        TextButton(
          key: AppearanceSettingsSection.clearAccentKey,
          onPressed: onClear,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            minimumSize: const Size(0, 26),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: onClear != null
                ? tokens.textSecondary
                : tokens.textMuted,
          ),
          child: Text(
            'Clear',
            style: theme.textTheme.labelSmall?.copyWith(
              color: onClear != null ? tokens.textSecondary : tokens.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _AccentDotButton extends StatelessWidget {
  const _AccentDotButton({
    super.key,
    required this.hex,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String hex;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final color = AgpThemeTokens.parseHexColor(hex) ?? tokens.accent;
    final checkColor = AgpThemeTokens.contrastingForeground(color);

    return Tooltip(
      message: '$label ($hex)',
      child: Semantics(
        button: true,
        selected: selected,
        label: '$label accent color',
        child: InkResponse(
          onTap: onTap,
          radius: 15,
          child: Container(
            width: 24,
            height: 24,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? tokens.textPrimary : tokens.borderSubtle,
                width: selected ? 1.8 : 1.0,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: selected
                  ? Icon(Icons.check_rounded, size: 12, color: checkColor)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
