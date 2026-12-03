import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

/// Viewport width threshold at which Settings renders as a centered sheet
/// overlay (`>= 900px`) versus a full-canvas edge-to-edge view (`< 900px`).
const double settingsSheetBreakpoint = 900.0;

/// Inline responsive host for AGP's Settings surface.
///
/// Designed to live directly inside the workspace [Stack] (wrapped in
/// `Visibility(maintainState: true)` by the shell) rather than in a modal
/// `showDialog` / `AlertDialog` route so that:
/// - Unsaved form drafts survive window resizes across [breakpoint].
/// - No `AlertDialog` is introduced into the widget tree.
/// - Tapping the backdrop scrim or close button triggers [onClose].
class SettingsOverlayHost extends StatelessWidget {
  const SettingsOverlayHost({
    super.key,
    required this.child,
    required this.onClose,
    this.breakpoint = settingsSheetBreakpoint,
    this.barrierLabel = 'Close settings',
  });

  /// The settings surface (typically a keyed `DesktopSettingsPage`).
  final Widget child;

  /// Invoked when the user taps the backdrop scrim or top-right close button.
  final VoidCallback onClose;

  /// Width breakpoint separating centered sheet mode from full-canvas mode.
  final double breakpoint;

  /// Accessible label for the backdrop dismissal region in sheet mode.
  final String barrierLabel;

  static const ValueKey<String> scrimKey = ValueKey<String>(
    'settings-overlay-scrim',
  );
  static const ValueKey<String> surfaceKey = ValueKey<String>(
    'settings-overlay-surface',
  );
  static const ValueKey<String> closeButtonKey = ValueKey<String>(
    'settings-overlay-close',
  );

  /// Returns `true` when [width] should display the centered sheet overlay.
  static bool isSheetWidth(
    double width, {
    double breakpoint = settingsSheetBreakpoint,
  }) => width >= breakpoint;

  /// Computes the centered sheet dimensions for a given [viewport] size,
  /// targeting ~90% × ~88% of the window within comfortable desktop bounds
  /// while guaranteeing zero overflow on short viewports.
  static Size sheetSizeFor(Size viewport) {
    final maxW = math.max(0.0, viewport.width - 24.0);
    final maxH = math.max(0.0, viewport.height - 24.0);
    final desiredW = (viewport.width * 0.90).clamp(820.0, 1140.0);
    final desiredH = (viewport.height * 0.88).clamp(560.0, 800.0);
    return Size(math.min(desiredW, maxW), math.min(desiredH, maxH));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final isSheet = isSheetWidth(viewport.width, breakpoint: breakpoint);
        final targetSize = isSheet ? sheetSizeFor(viewport) : viewport;
        final borderRadius = isSheet
            ? BorderRadius.circular(tokens.radiusXl)
            : BorderRadius.zero;
        final scrimColor = tokens.isDark
            ? Colors.black.withValues(alpha: 0.56)
            : Colors.black.withValues(alpha: 0.32);

        // Keep the exact same widget ancestor chain around [child] in both
        // sheet mode and full-canvas mode so Flutter preserves the child's
        // Element and State (unsaved form drafts, navigation stacks, scroll
        // offsets) across breakpoint resizes even without a GlobalKey.
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !isSheet,
                child: Semantics(
                  label: barrierLabel,
                  button: isSheet,
                  hidden: !isSheet,
                  child: GestureDetector(
                    key: scrimKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: isSheet ? onClose : null,
                    child: ColoredBox(
                      color: isSheet ? scrimColor : Colors.transparent,
                    ),
                  ),
                ),
              ),
            ),
            Center(
              child: SizedBox(
                key: surfaceKey,
                width: targetSize.width,
                height: targetSize.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: borderRadius,
                    border: isSheet
                        ? Border.all(color: tokens.borderSubtle, width: 1)
                        : null,
                    boxShadow: isSheet
                        ? <BoxShadow>[
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: tokens.isDark ? 0.44 : 0.14,
                              ),
                              blurRadius: 36,
                              offset: const Offset(0, 16),
                            ),
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: tokens.isDark ? 0.24 : 0.06,
                              ),
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : const <BoxShadow>[],
                  ),
                  child: ClipRRect(
                    borderRadius: borderRadius,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        child,
                        Positioned(
                          top: 10,
                          right: 12,
                          child: Tooltip(
                            message: 'Close settings (Esc)',
                            child: Material(
                              type: MaterialType.transparency,
                              child: IconButton(
                                key: closeButtonKey,
                                onPressed: onClose,
                                icon: const Icon(Icons.close_rounded, size: 18),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints.tightFor(
                                  width: 32,
                                  height: 32,
                                ),
                                padding: EdgeInsets.zero,
                                style: IconButton.styleFrom(
                                  foregroundColor: tokens.textSecondary,
                                  backgroundColor: isSheet
                                      ? tokens.surfaceSubtle.withValues(
                                          alpha: 0.85,
                                        )
                                      : tokens.surfaceSubtle.withValues(
                                          alpha: 0.65,
                                        ),
                                  hoverColor: tokens.surfaceHover,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      tokens.radiusSm,
                                    ),
                                    side: BorderSide(
                                      color: tokens.borderSubtle,
                                      width: 1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
