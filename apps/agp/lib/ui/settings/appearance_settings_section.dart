import 'package:flutter/material.dart';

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

/// Settings section for AGP's theme mode, independent light/dark palette
/// pickers, layout density, font scaling, custom accent, and composer shortcut.
class AppearanceSettingsSection extends StatefulWidget {
  const AppearanceSettingsSection({super.key, required this.store});

  final UiPreferencesStore store;

  static const ValueKey<String> lightPickerTabKey = ValueKey<String>(
    'appearance-palette-tab-light',
  );
  static const ValueKey<String> darkPickerTabKey = ValueKey<String>(
    'appearance-palette-tab-dark',
  );
  static const ValueKey<String> fontScaleSliderKey = ValueKey<String>(
    'appearance-font-scale-slider',
  );
  static const ValueKey<String> fontScaleBadgeKey = ValueKey<String>(
    'appearance-font-scale-badge',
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
  Brightness? _editingBrightness;

  Brightness _resolvedEditingBrightness(
    BuildContext context,
    UiPreferences prefs,
  ) {
    if (_editingBrightness case final selected?) return selected;
    final platform = Theme.of(context).brightness;
    return prefs.resolveBrightness(platform);
  }

  void _selectThemeMode(ThemeMode mode) {
    widget.store.setThemeMode(mode);
    if (mode == ThemeMode.light) {
      setState(() => _editingBrightness = Brightness.light);
    } else if (mode == ThemeMode.dark) {
      setState(() => _editingBrightness = Brightness.dark);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return ValueListenableBuilder<UiPreferences>(
      valueListenable: widget.store,
      builder: (context, prefs, _) {
        final editingBrightness = _resolvedEditingBrightness(context, prefs);
        final activePaletteId = editingBrightness == Brightness.dark
            ? prefs.darkThemeId
            : prefs.lightThemeId;
        final isDefaults = prefs == UiPreferences.defaults;
        final fontPercent = (prefs.fontScale * 100).round();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header (leaves right breathing room for SettingsOverlayHost close button)
            Padding(
              padding: const EdgeInsets.only(right: 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Theme & appearance',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: tokens.spaceXs),
                  Text(
                    'Choose palettes for light and dark mode, adjust spacing density, and personalize composer shortcuts.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: tokens.spaceLg),

            // 1. Theme Mode
            _SettingsSectionCard(
              title: 'Theme mode',
              subtitle:
                  'Follow your operating system or lock AGP to light or dark mode.',
              child: _ThemeModeSegmentedControl(
                selected: prefs.themeMode,
                onChanged: _selectThemeMode,
              ),
            ),
            SizedBox(height: tokens.spaceMd),

            // 2. Curated Palette Gallery + Independent Light & Dark Pickers
            _SettingsSectionCard(
              title: 'Curated palettes',
              subtitle:
                  'Pick independent palettes for light mode and dark mode with live preview.',
              trailing: _BrightnessTargetToggle(
                editingBrightness: editingBrightness,
                lightPaletteName: prefs.lightPalette.name,
                darkPaletteName: prefs.darkPalette.name,
                onChanged: (brightness) =>
                    setState(() => _editingBrightness = brightness),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ActiveThemePairSummary(
                    prefs: prefs,
                    editingBrightness: editingBrightness,
                    onSelectBrightness: (brightness) =>
                        setState(() => _editingBrightness = brightness),
                    onSyncBoth: prefs.lightThemeId == prefs.darkThemeId
                        ? null
                        : () => widget.store.update(
                            lightThemeId: activePaletteId,
                            darkThemeId: activePaletteId,
                          ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 10.0;
                      final twoColumns = constraints.maxWidth >= 460;
                      final cardWidth = twoColumns
                          ? (constraints.maxWidth - gap) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (final palette in AgpPalettes.all)
                            SizedBox(
                              width: cardWidth,
                              child: _PaletteCard(
                                key: ValueKey<String>(
                                  'palette-card-${palette.id}',
                                ),
                                palette: palette,
                                previewBrightness: editingBrightness,
                                isSelectedForTarget:
                                    palette.id == activePaletteId,
                                isLightSelected:
                                    palette.id == prefs.lightThemeId,
                                isDarkSelected: palette.id == prefs.darkThemeId,
                                onTap: () {
                                  if (editingBrightness == Brightness.dark) {
                                    widget.store.setDarkTheme(palette.id);
                                  } else {
                                    widget.store.setLightTheme(palette.id);
                                  }
                                },
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            SizedBox(height: tokens.spaceMd),

            // 3. Custom Accent
            _SettingsSectionCard(
              title: 'Custom accent',
              subtitle:
                  'Optionally override the active palette accent across buttons, highlights, and citations.',
              trailing: TextButton(
                key: AppearanceSettingsSection.clearAccentKey,
                onPressed: prefs.customAccentHex == null
                    ? null
                    : () => widget.store.setCustomAccentHex(null),
                child: const Text('Clear'),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final preset in agpAccentPresets)
                        _AccentSwatchButton(
                          key: ValueKey<String>('accent-swatch-${preset.hex}'),
                          hex: preset.hex,
                          label: preset.name,
                          selected: prefs.customAccentHex == preset.hex,
                          onTap: () =>
                              widget.store.setCustomAccentHex(preset.hex),
                        ),
                    ],
                  ),
                  SizedBox(height: tokens.spaceSm),
                  Text(
                    prefs.customAccentHex == null
                        ? 'Using ${prefs.paletteFor(editingBrightness).name} accent'
                        : 'Custom accent active: ${prefs.customAccentHex}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: tokens.spaceMd),

            // 4. Layout & Density
            _SettingsSectionCard(
              title: 'Layout & density',
              subtitle:
                  'Tune spacing and control padding to fit your workspace.',
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 8.0;
                  final horizontal = constraints.maxWidth >= 380;
                  final itemWidth = horizontal
                      ? (constraints.maxWidth - gap * 2) / 3
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final density in UiDensity.values)
                        SizedBox(
                          width: itemWidth,
                          child: _DensityOptionCard(
                            key: ValueKey<String>('density-${density.name}'),
                            density: density,
                            selected: prefs.density == density,
                            onTap: () => widget.store.setDensity(density),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            SizedBox(height: tokens.spaceMd),

            // 5. Font Scale
            _SettingsSectionCard(
              title: 'Font scale',
              subtitle:
                  'Scale text comfortably from 85% to 125% across chat, transcripts, and notes.',
              trailing: Container(
                key: AppearanceSettingsSection.fontScaleBadgeKey,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  '$fontPercent%',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '85%',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          key: AppearanceSettingsSection.fontScaleSliderKey,
                          value: prefs.fontScale,
                          min: UiPreferences.minFontScale,
                          max: UiPreferences.maxFontScale,
                          divisions: 8,
                          label: '$fontPercent%',
                          onChanged: (value) =>
                              widget.store.setFontScale(value),
                        ),
                      ),
                      Text(
                        '125%',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: tokens.spaceXs),
                  Container(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Text(
                      'Live preview: Action items and verified quotes scale smoothly at $fontPercent%.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5 * prefs.fontScale,
                        color: tokens.textPrimary,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: tokens.spaceMd),

            // 6. Composer Send Shortcut
            _SettingsSectionCard(
              title: 'Composer send shortcut',
              subtitle: 'Choose how the Enter key behaves in the chat input.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ShortcutOptionTile(
                    key: const ValueKey<String>('shortcut-enter'),
                    title: 'Enter sends / Shift+Enter newline',
                    subtitle: 'Best for fast conversational follow-ups.',
                    selected: prefs.sendWithEnter,
                    onTap: () => widget.store.setSendWithEnter(true),
                  ),
                  SizedBox(height: tokens.spaceSm),
                  _ShortcutOptionTile(
                    key: const ValueKey<String>('shortcut-ctrl-enter'),
                    title: 'Ctrl+Enter sends',
                    subtitle: 'Press Enter for a newline without sending.',
                    selected: !prefs.sendWithEnter,
                    onTap: () => widget.store.setSendWithEnter(false),
                  ),
                ],
              ),
            ),
            SizedBox(height: tokens.spaceLg),

            // Companion tip + Reset to defaults
            Container(
              padding: EdgeInsets.all(tokens.spaceMd),
              decoration: BoxDecoration(
                color: tokens.accentSoft.withValues(alpha: 0.48),
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.auto_awesome_outlined,
                      size: 16,
                      color: tokens.accent,
                    ),
                  ),
                  SizedBox(width: tokens.spaceSm),
                  Expanded(
                    child: Text(
                      'Tip: You can also ask AGP in Chat to switch themes, density, or shortcuts.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  isDefaults
                      ? 'All appearance preferences are using defaults.'
                      : 'Preferences save automatically to your local workspace.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
                OutlinedButton.icon(
                  key: AppearanceSettingsSection.resetButtonKey,
                  onPressed: isDefaults
                      ? null
                      : () => widget.store.resetToDefaults(),
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('Reset to defaults'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({
    required this.title,
    required this.subtitle,
    required this.child,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Material(
      color: tokens.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: tokens.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
            SizedBox(height: tokens.spaceMd),
            child,
          ],
        ),
      ),
    );
  }
}

class _ThemeModeSegmentedControl extends StatelessWidget {
  const _ThemeModeSegmentedControl({
    required this.selected,
    required this.onChanged,
  });

  final ThemeMode selected;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    const items = <(ThemeMode, String, IconData)>[
      (ThemeMode.system, 'System', Icons.brightness_auto_outlined),
      (ThemeMode.light, 'Light', Icons.light_mode_outlined),
      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        children: [
          for (final (mode, label, icon) in items)
            Expanded(
              child: Semantics(
                button: true,
                selected: selected == mode,
                child: Material(
                  color: selected == mode
                      ? tokens.surfaceElevated
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  child: InkWell(
                    key: ValueKey<String>('theme-mode-${mode.name}'),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    onTap: () => onChanged(mode),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: selected == mode
                            ? Border.all(color: tokens.borderStrong)
                            : Border.all(color: Colors.transparent),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            icon,
                            size: 15,
                            color: selected == mode
                                ? tokens.accent
                                : tokens.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: selected == mode
                                    ? tokens.textPrimary
                                    : tokens.textSecondary,
                                fontWeight: selected == mode
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BrightnessTargetToggle extends StatelessWidget {
  const _BrightnessTargetToggle({
    required this.editingBrightness,
    required this.lightPaletteName,
    required this.darkPaletteName,
    required this.onChanged,
  });

  final Brightness editingBrightness;
  final String lightPaletteName;
  final String darkPaletteName;
  final ValueChanged<Brightness> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    Widget tab({
      required Key key,
      required Brightness brightness,
      required String label,
      required IconData icon,
    }) {
      final active = editingBrightness == brightness;
      return Semantics(
        button: true,
        selected: active,
        child: Material(
          color: active ? tokens.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            onTap: () => onChanged(brightness),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 14,
                    color: active ? tokens.accent : tokens.textSecondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: active ? tokens.accent : tokens.textSecondary,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        children: [
          tab(
            key: AppearanceSettingsSection.lightPickerTabKey,
            brightness: Brightness.light,
            label: 'Light theme',
            icon: Icons.light_mode_outlined,
          ),
          tab(
            key: AppearanceSettingsSection.darkPickerTabKey,
            brightness: Brightness.dark,
            label: 'Dark theme',
            icon: Icons.dark_mode_outlined,
          ),
        ],
      ),
    );
  }
}

class _ActiveThemePairSummary extends StatelessWidget {
  const _ActiveThemePairSummary({
    required this.prefs,
    required this.editingBrightness,
    required this.onSelectBrightness,
    required this.onSyncBoth,
  });

  final UiPreferences prefs;
  final Brightness editingBrightness;
  final ValueChanged<Brightness> onSelectBrightness;
  final VoidCallback? onSyncBoth;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    Widget chip({
      required Brightness brightness,
      required String modeLabel,
      required AgpPalette palette,
    }) {
      final active = editingBrightness == brightness;
      final swatches = palette.swatchColorsFor(brightness);
      return InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => onSelectBrightness(brightness),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active ? tokens.surfaceSelected : tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? tokens.accent : tokens.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: swatches[0],
                  shape: BoxShape.circle,
                  border: Border.all(color: swatches[2], width: 2),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '$modeLabel: ${palette.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        chip(
          brightness: Brightness.light,
          modeLabel: 'Light',
          palette: prefs.lightPalette,
        ),
        chip(
          brightness: Brightness.dark,
          modeLabel: 'Dark',
          palette: prefs.darkPalette,
        ),
        if (onSyncBoth != null)
          TextButton(
            onPressed: onSyncBoth,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Use for both'),
          ),
      ],
    );
  }
}

class _PaletteCard extends StatelessWidget {
  const _PaletteCard({
    super.key,
    required this.palette,
    required this.previewBrightness,
    required this.isSelectedForTarget,
    required this.isLightSelected,
    required this.isDarkSelected,
    required this.onTap,
  });

  final AgpPalette palette;
  final Brightness previewBrightness;
  final bool isSelectedForTarget;
  final bool isLightSelected;
  final bool isDarkSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final previewTokens = palette.tokensFor(previewBrightness);
    final swatches = palette.swatchColorsFor(previewBrightness);

    return Semantics(
      button: true,
      selected: isSelectedForTarget,
      label: '${palette.name} palette',
      child: Material(
        color: isSelectedForTarget ? tokens.surfaceSelected : tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(
                color: isSelectedForTarget
                    ? tokens.accent
                    : tokens.borderSubtle,
                width: isSelectedForTarget ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Mini UI preview bar showing canvas, sidebar, accent, and ink
                Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: previewTokens.canvas,
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(color: previewTokens.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        color: previewTokens.sidebarSurface,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 8,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: previewTokens.accent,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: previewTokens.textMuted.withValues(
                                  alpha: 0.5,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: previewTokens.textMuted.withValues(
                                  alpha: 0.35,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ],
                        ),
                      ),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: previewTokens.borderSubtle,
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      height: 4,
                                      width: 46,
                                      decoration: BoxDecoration(
                                        color: previewTokens.textPrimary,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Container(
                                      height: 3,
                                      width: 68,
                                      decoration: BoxDecoration(
                                        color: previewTokens.textSecondary
                                            .withValues(alpha: 0.65),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final color in swatches.skip(2))
                                    Container(
                                      width: 12,
                                      height: 12,
                                      margin: const EdgeInsets.only(left: 4),
                                      decoration: BoxDecoration(
                                        color: color,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: previewTokens.borderSubtle,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        palette.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (isSelectedForTarget)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: tokens.accent,
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  palette.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.35,
                  ),
                ),
                if (isLightSelected || isDarkSelected) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (isLightSelected)
                        const _ModeMiniPill(label: 'Light mode'),
                      if (isDarkSelected)
                        const _ModeMiniPill(label: 'Dark mode'),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeMiniPill extends StatelessWidget {
  const _ModeMiniPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: tokens.accent,
          fontWeight: FontWeight.w700,
          fontSize: 10.5,
        ),
      ),
    );
  }
}

class _AccentSwatchButton extends StatelessWidget {
  const _AccentSwatchButton({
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
          radius: 20,
          child: Container(
            width: 30,
            height: 30,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? tokens.textPrimary : tokens.borderSubtle,
                width: selected ? 2 : 1,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: selected
                  ? Icon(Icons.check_rounded, size: 14, color: checkColor)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _DensityOptionCard extends StatelessWidget {
  const _DensityOptionCard({
    super.key,
    required this.density,
    required this.selected,
    required this.onTap,
  });

  final UiDensity density;
  final bool selected;
  final VoidCallback onTap;

  String get _hint => switch (density) {
    UiDensity.compact => 'Tighter spacing',
    UiDensity.comfortable => 'Balanced default',
    UiDensity.spacious => 'Airy reading room',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? tokens.surfaceSelected : tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(
                color: selected ? tokens.accent : tokens.borderSubtle,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        density.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 15,
                        color: tokens.accent,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShortcutOptionTile extends StatelessWidget {
  const _ShortcutOptionTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? tokens.surfaceSelected : tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(
                color: selected ? tokens.accent : tokens.borderSubtle,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: selected ? tokens.accent : tokens.textMuted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
