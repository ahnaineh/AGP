import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

class ExportMenu extends StatelessWidget {
  const ExportMenu({
    super.key,
    required this.builder,
    required this.items,
    this.onOpen,
  });

  final MenuAnchorChildBuilder builder;
  final List<Widget> items;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final popup = Theme.of(context).popupMenuTheme;
    final shape = popup.shape;
    final tokens = AgpThemeTokens.of(context);
    return MenuAnchor(
      builder: builder,
      menuChildren: items,
      onOpen: onOpen,
      alignmentOffset: Offset(0, tokens.spaceXs),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        backgroundColor: WidgetStatePropertyAll(popup.color),
        surfaceTintColor: WidgetStatePropertyAll(popup.surfaceTintColor),
        shadowColor: WidgetStatePropertyAll(popup.shadowColor),
        elevation: WidgetStatePropertyAll(popup.elevation),
        shape: shape is OutlinedBorder ? WidgetStatePropertyAll(shape) : null,
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: tokens.spaceXs),
        ),
      ),
    );
  }
}

class ExportMenuItem extends StatelessWidget {
  const ExportMenuItem({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.disabledReason,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final reason = onPressed == null ? disabledReason : null;
    final item = MenuItemButton(
      onPressed: onPressed,
      leadingIcon: Icon(icon, size: 17),
      style: MenuItemButton.styleFrom(
        textStyle: theme.popupMenuTheme.textStyle,
        foregroundColor: tokens.textPrimary,
        disabledForegroundColor: tokens.textMuted,
        minimumSize: const Size(0, 36),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(
          horizontal: tokens.spaceMd,
          vertical: tokens.spaceXs,
        ),
      ),
      child: reason == null
          ? Text(label)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label),
                Text(
                  reason,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
    );
    return reason == null ? item : Tooltip(message: reason, child: item);
  }
}
