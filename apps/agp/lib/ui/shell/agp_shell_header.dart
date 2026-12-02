import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

/// Minimal per-view workspace header matching AGP's calm editorial canvas.
///
/// Renders a clean single-row bar on [AgpThemeTokens.canvas] with a subtle
/// hairline bottom border, ellipsis-safe title, optional leading control or
/// metadata badge, and right-aligned contextual actions.
class AgpShellHeader extends StatelessWidget {
  const AgpShellHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.badge,
    this.actions = const <Widget>[],
    this.backgroundColor,
    this.showBottomBorder = true,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? badge;
  final List<Widget> actions;
  final Color? backgroundColor;
  final bool showBottomBorder;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final height = (52.0 * tokens.densityScale).clamp(44.0, 60.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 480;
        final resolvedPadding =
            padding ??
            EdgeInsets.symmetric(
              horizontal: narrow ? tokens.spaceMd : tokens.spaceXl,
            );

        return DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor ?? tokens.canvas,
            border: showBottomBorder
                ? Border(
                    bottom: BorderSide(color: tokens.borderSubtle, width: 1),
                  )
                : null,
          ),
          child: SizedBox(
            height: height,
            child: Padding(
              padding: resolvedPadding,
              child: Row(
                children: [
                  if (leading case final leadingWidget?) ...[
                    leadingWidget,
                    SizedBox(width: tokens.spaceSm),
                  ],
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.15,
                                ),
                              ),
                              if (subtitle case final sub?
                                  when sub.isNotEmpty && !narrow)
                                Text(
                                  sub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.textMuted,
                                    height: 1.15,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (badge case final badgeWidget? when !narrow) ...[
                          SizedBox(width: tokens.spaceSm),
                          badgeWidget,
                        ],
                      ],
                    ),
                  ),
                  if (actions.isNotEmpty) ...[
                    SizedBox(width: tokens.spaceSm),
                    Flexible(
                      flex: 0,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < actions.length; i++) ...[
                              if (i > 0) SizedBox(width: tokens.spaceXs),
                              actions[i],
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
