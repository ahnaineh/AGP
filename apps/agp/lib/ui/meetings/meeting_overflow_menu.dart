import 'dart:async';

import 'package:flutter/material.dart';

import '../export/export_menu.dart';
import '../theme/agp_theme_tokens.dart';

/// One entry in a [MeetingOverflowMenu].
@immutable
class MeetingMenuAction {
  const MeetingMenuAction({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final bool enabled;
  final FutureOr<void> Function() onSelected;
}

/// Compact "⋯" menu for less frequent meeting actions.
///
/// [actions] is read again each time the menu opens, so enabled states are
/// current. Styled like the Export menu.
class MeetingOverflowMenu extends StatefulWidget {
  const MeetingOverflowMenu({
    super.key,
    required this.actions,
    this.tooltip = 'More actions',
  });

  final List<MeetingMenuAction> Function() actions;
  final String tooltip;

  @override
  State<MeetingOverflowMenu> createState() => _MeetingOverflowMenuState();
}

class _MeetingOverflowMenuState extends State<MeetingOverflowMenu> {
  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return ExportMenu(
      onOpen: () => setState(() {}),
      items: [
        for (final action in widget.actions())
          ExportMenuItem(
            icon: action.icon,
            label: action.label,
            onPressed: action.enabled
                ? () => unawaited(Future.sync(action.onSelected))
                : null,
          ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: widget.tooltip,
        visualDensity: VisualDensity.compact,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: Icon(Icons.more_horiz, size: 20, color: tokens.textSecondary),
      ),
    );
  }
}
