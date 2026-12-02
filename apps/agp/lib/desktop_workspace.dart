import 'package:flutter/material.dart';

import 'ui/theme/agp_theme_tokens.dart';

ThemeData workspaceTheme(Brightness brightness) => buildAgpThemeData(
  tokens: brightness == Brightness.dark
      ? const AgpThemeTokens.warmEditorialDark()
      : const AgpThemeTokens.warmEditorialLight(),
);

class WorkspaceFrame extends StatelessWidget {
  const WorkspaceFrame({
    super.key,
    required this.library,
    required this.settingsSelected,
    required this.navigate,
    required this.settings,
    required this.importText,
    this.record,
    required this.child,
  });

  final bool library, settingsSelected;
  final ValueChanged<bool> navigate;
  final VoidCallback settings;
  final VoidCallback? importText;
  final Widget? record;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      // Keep capture controls on their own row until the complete toolbar fits.
      final compact = size.maxWidth < (record == null ? 720 : 960);
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final brand = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.graphic_eq_rounded,
                color: tokens.accent,
                size: 18,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'AGP',
            style: theme.textTheme.titleLarge?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
        ],
      );

      Widget destination(
        String label,
        IconData icon,
        VoidCallback? onPressed, {
        bool selected = false,
        String? shortcut,
      }) {
        final button = Semantics(
          selected: selected,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: selected
                  ? tokens.textPrimary
                  : tokens.textSecondary,
              backgroundColor: selected ? tokens.surfaceSelected : null,
              disabledForegroundColor: tokens.textMuted,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.radiusMd),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 9 : 13,
                vertical: 6,
              ),
            ),
            onPressed: onPressed,
            icon: size.maxWidth < 480
                ? null
                : Icon(
                    icon,
                    size: 17,
                    color: selected ? tokens.accent : tokens.textSecondary,
                  ),
            label: Text(label),
          ),
        );
        return shortcut == null
            ? button
            : Tooltip(message: '$label ($shortcut)', child: button);
      }

      final destinations = [
        destination(
          'Chat',
          Icons.chat_bubble_outline,
          () => navigate(false),
          selected: !settingsSelected && !library,
          shortcut: 'Ctrl+1',
        ),
        destination(
          'Meetings',
          Icons.calendar_today_outlined,
          () => navigate(true),
          selected: !settingsSelected && library,
          shortcut: 'Ctrl+2',
        ),
        destination(
          'Settings',
          Icons.tune,
          settings,
          selected: settingsSelected,
          shortcut: 'Ctrl+,',
        ),
      ];
      final import = destination(
        'Import text',
        Icons.note_add_outlined,
        importText,
      );

      return Column(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.sidebarSurface,
              border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 7, 12, 7),
              child: compact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            brand,
                            const Spacer(),
                            if (record != null)
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 182,
                                ),
                                child: record!,
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [...destinations, import]),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        brand,
                        const SizedBox(width: 24),
                        ...destinations,
                        const Spacer(),
                        import,
                        if (record != null) ...[
                          const SizedBox(width: 10),
                          SizedBox(width: 166, child: record),
                        ],
                      ],
                    ),
            ),
          ),
          Expanded(child: child),
        ],
      );
    },
  );
}

/// Keeps the transcript or answer aligned with its time marker as each row grows.
class TimelineLane extends StatelessWidget {
  const TimelineLane({
    super.key,
    required this.label,
    required this.child,
    this.active = false,
    this.first = false,
    this.last = false,
  });

  final String label;
  final Widget child;
  final bool active, first, last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final time = Text(
      label,
      style: theme.textTheme.labelMedium?.copyWith(
        color: active ? tokens.accent : tokens.textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return LayoutBuilder(
      builder: (context, size) {
        final sideBySide = size.maxWidth >= 488;
        return Stack(
          children: [
            if (!first || !last)
              Positioned(
                left: 4,
                top: first ? 17 : 0,
                bottom: last ? null : 0,
                height: last ? 17 : null,
                width: 1,
                child: ColoredBox(color: tokens.borderSubtle),
              ),
            Positioned(
              left: 0,
              top: 13,
              child: Container(
                height: 9,
                width: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? tokens.accent : tokens.surface,
                  border: Border.all(
                    color: active ? tokens.accent : tokens.borderStrong,
                    width: 1.5,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 7, 0, 9),
              child: sideBySide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 112,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 3, right: 8),
                            child: time,
                          ),
                        ),
                        Expanded(child: child),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [time, const SizedBox(height: 3), child],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class MeetingShortcut extends StatelessWidget {
  const MeetingShortcut({
    super.key,
    required this.title,
    this.subtitle = 'Open in meeting library',
    required this.open,
  });
  final String title;
  final String subtitle;
  final VoidCallback? open;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: EdgeInsets.symmetric(
          horizontal: tokens.spaceMd,
          vertical: tokens.spaceXs,
        ),
        hoverColor: tokens.surfaceHover,
        leading: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
          ),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(
              Icons.calendar_today_outlined,
              color: tokens.accent,
              size: 18,
            ),
          ),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: tokens.textPrimary,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.textSecondary,
          ),
        ),
        trailing: Icon(Icons.chevron_right, size: 19, color: tokens.textMuted),
        onTap: open,
      ),
    );
  }
}
