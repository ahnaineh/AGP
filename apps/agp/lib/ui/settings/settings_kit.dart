import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

/// Shared building blocks for the dense Settings pages. They follow the
/// Appearance section: a short page header, small group titles above bordered
/// groups, and 44–52 px rows with the control on the right.

/// Content width for every Settings page except Appearance.
const double settingsContentWidth = 720;

class SettingsPageHeader extends StatelessWidget {
  const SettingsPageHeader({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      // Leaves room for the sheet's close button in the top-right corner.
      padding: const EdgeInsets.only(right: 40, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 20,
              color: tokens.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle case final subtitle?) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A small title that sits above a [SettingsGroup].
class SettingsGroupTitle extends StatelessWidget {
  const SettingsGroupTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// One bordered group. Children are separated by hairline dividers.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final radius = BorderRadius.circular(tokens.radiusLg);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: radius,
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, child) in children.indexed) ...[
                if (index > 0)
                  Divider(height: 1, thickness: 1, color: tokens.borderSubtle),
                child,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Padding used for free-form content (forms, lists) inside a group.
const EdgeInsets settingsGroupPadding = EdgeInsets.symmetric(
  horizontal: 14,
  vertical: 12,
);

/// A label with an optional one-line helper on the left and a control on the
/// right. Long explanations go in [info], shown as an ⓘ tooltip.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.label,
    this.helper,
    this.helperColor,
    this.info,
    this.leading,
    this.control,
    this.onTap,
    this.stackBelow = 400,
  });

  final String label;
  final String? helper;
  final Color? helperColor;
  final String? info;
  final Widget? leading;
  final Widget? control;
  final VoidCallback? onTap;

  /// Below this width the control moves under the label.
  final double stackBelow;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = control != null && constraints.maxWidth < stackBelow;
        final labelBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (info case final info?) ...[
                  const SizedBox(width: 5),
                  SettingsInfo(info),
                ],
              ],
            ),
            if (helper case final helper?) ...[
              const SizedBox(height: 1),
              Text(
                helper,
                maxLines: stacked ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: helperColor ?? tokens.textSecondary,
                ),
              ),
            ],
          ],
        );
        final Widget body = stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  labelBlock,
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerLeft, child: control),
                ],
              )
            : Row(
                children: [
                  if (leading case final leading?) ...[
                    leading,
                    const SizedBox(width: 10),
                  ],
                  Expanded(child: labelBlock),
                  if (control case final control?) ...[
                    const SizedBox(width: 14),
                    control,
                  ],
                ],
              );
        final row = ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Align(alignment: Alignment.centerLeft, child: body),
          ),
        );
        if (onTap == null) return row;
        return InkWell(
          onTap: onTap,
          hoverColor: tokens.surfaceHover,
          child: row,
        );
      },
    );
  }
}

class SettingsInfo extends StatelessWidget {
  const SettingsInfo(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Tooltip(
      message: message,
      constraints: const BoxConstraints(maxWidth: 340),
      preferBelow: true,
      waitDuration: const Duration(milliseconds: 250),
      child: Semantics(
        label: message,
        child: Icon(Icons.info_outline, size: 15, color: tokens.textMuted),
      ),
    );
  }
}

/// A compact switch row.
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.label,
    this.helper,
    this.info,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? helper;
  final String? info;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: SettingsRow(
      label: label,
      helper: helper,
      info: info,
      stackBelow: 0,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      control: Switch(value: value, onChanged: onChanged),
    ),
  );
}

/// The compact dropdown used by Appearance, for use inside rows.
class SettingsSelect<T> extends StatelessWidget {
  const SettingsSelect({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.semanticLabel,
    this.width = 220,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final String? semanticLabel;
  final double width;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final select = Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 34),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          isExpanded: true,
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
    return semanticLabel == null
        ? select
        : Semantics(label: semanticLabel, child: select);
  }
}

/// A collapsed explanation for text that matters for privacy.
class SettingsLearnMore extends StatefulWidget {
  const SettingsLearnMore({
    super.key,
    this.title = 'Learn more',
    required this.paragraphs,
  });

  final String title;
  final List<String> paragraphs;

  @override
  State<SettingsLearnMore> createState() => _SettingsLearnMoreState();
}

class _SettingsLearnMoreState extends State<SettingsLearnMore> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          hoverColor: tokens.surfaceHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: tokens.textSecondary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    widget.title,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.fromLTRB(36, 0, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                for (final paragraph in widget.paragraphs)
                  Text(
                    paragraph,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A short inline message inside a group (errors, warnings).
class SettingsNotice extends StatelessWidget {
  const SettingsNotice(this.message, {super.key, this.color});

  final String message;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final tone = color ?? tokens.danger;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, size: 15, color: tone),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: tone),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small two-or-more option segmented control. The selected option uses a
/// fill and semibold text, so selection is not shown by colour alone.
class SettingsSegments<T> extends StatelessWidget {
  const SettingsSegments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options.entries)
            Semantics(
              selected: option.key == value,
              button: true,
              child: Material(
                color: option.key == value
                    ? tokens.surfaceElevated
                    : Colors.transparent,
                elevation: option.key == value ? 0.5 : 0,
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                child: InkWell(
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  onTap: () => onChanged(option.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    child: Text(
                      option.value,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: option.key == value
                            ? tokens.textPrimary
                            : tokens.textSecondary,
                        fontWeight: option.key == value
                            ? FontWeight.w600
                            : FontWeight.w500,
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
