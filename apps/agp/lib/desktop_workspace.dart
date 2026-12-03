import 'package:flutter/material.dart';

import 'ui/theme/agp_theme_tokens.dart';

ThemeData workspaceTheme(Brightness brightness) => buildAgpThemeData(
  tokens: brightness == Brightness.dark
      ? const AgpThemeTokens.warmEditorialDark()
      : const AgpThemeTokens.warmEditorialLight(),
);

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
