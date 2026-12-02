import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../recording/audio_popover.dart';
import '../theme/agp_theme_tokens.dart';

/// Top-level workspace destinations presented in [AgpSidebar].
enum AgpDestination { chat, meetings, memory, settings }

/// Lightweight summary of a bookmarked chat turn shown in the sidebar.
@immutable
class AgpBookmarkItem {
  const AgpBookmarkItem({
    required this.turnId,
    required this.title,
    this.subtitle,
  });

  final String turnId;
  final String title;
  final String? subtitle;
}

/// Lightweight summary of a recent meeting shown in the sidebar.
@immutable
class AgpRecentMeetingItem {
  const AgpRecentMeetingItem({
    required this.meetingId,
    required this.title,
    this.subtitle,
    this.isRecording = false,
    this.isTranscribing = false,
  });

  final String meetingId;
  final String title;
  final String? subtitle;
  final bool isRecording;
  final bool isTranscribing;
}

/// Unified chat-first left sidebar (desktop `>= 760px`) and compact top
/// navigation bar (narrow `< 760px`).
///
/// Enforces deterministic keyboard traversal order so `'Chat'` is always focus
/// stop #1 and `'Meetings'` is always focus stop #2 across both narrow and wide
/// viewports.
class AgpSidebar extends StatefulWidget {
  const AgpSidebar({
    super.key,
    required this.selected,
    required this.onSelectDestination,
    this.collapsed = false,
    this.onToggleCollapsed,
    this.compact,
    this.bookmarks = const <AgpBookmarkItem>[],
    this.onOpenBookmark,
    this.recentMeetings = const <AgpRecentMeetingItem>[],
    this.onOpenMeeting,
    this.onImportText,
    this.capture,
    this.captureController,
    this.audioPopoverOpen,
    this.onToggleAudioPopover,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged,
  });

  static const double expandedWidth = 248.0;
  static const double collapsedWidth = 68.0;
  static const double desktopBreakpoint = 760.0;

  final AgpDestination selected;
  final ValueChanged<AgpDestination> onSelectDestination;
  final bool collapsed;
  final VoidCallback? onToggleCollapsed;

  /// Overrides responsive narrow/desktop layout detection when non-null.
  final bool? compact;

  final List<AgpBookmarkItem> bookmarks;
  final ValueChanged<String>? onOpenBookmark;

  final List<AgpRecentMeetingItem> recentMeetings;
  final ValueChanged<String>? onOpenMeeting;
  final VoidCallback? onImportText;

  /// Optional desktop capture host. When both [capture] and [captureController]
  /// are `null`, the `Record ▾` button and audio popover are completely hidden.
  final DesktopCaptureHost? capture;

  /// Optional controller override (primarily for tests without a full host).
  final DesktopCaptureController? captureController;

  /// Optional external popover open state. When `null` and
  /// [onToggleAudioPopover] is `null`, [AgpSidebar] manages an anchored
  /// [AudioPopover] automatically via [OverlayPortal].
  final bool? audioPopoverOpen;
  final VoidCallback? onToggleAudioPopover;

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;

  @override
  State<AgpSidebar> createState() => _AgpSidebarState();
}

class _AgpSidebarState extends State<AgpSidebar> {
  final OverlayPortalController _popoverController = OverlayPortalController();
  final LayerLink _recordButtonLink = LayerLink();
  bool _internalPopoverOpen = false;

  DesktopCaptureController? get _effectiveControls =>
      widget.captureController ?? widget.capture?.controls;

  bool get _hasCapture => _effectiveControls != null;

  bool get _isPopoverOpen => widget.audioPopoverOpen ?? _internalPopoverOpen;

  @override
  void didUpdateWidget(covariant AgpSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasCapture && _popoverController.isShowing) {
      _popoverController.hide();
      _internalPopoverOpen = false;
    } else if (widget.audioPopoverOpen != null &&
        widget.onToggleAudioPopover == null) {
      if (widget.audioPopoverOpen! && !_popoverController.isShowing) {
        _popoverController.show();
      } else if (!widget.audioPopoverOpen! && _popoverController.isShowing) {
        _popoverController.hide();
      }
    }
  }

  void _handleRecordPressed() {
    if (widget.onToggleAudioPopover != null) {
      widget.onToggleAudioPopover!();
      return;
    }
    if (!_hasCapture) return;
    setState(() {
      _internalPopoverOpen = !_internalPopoverOpen;
      if (_internalPopoverOpen) {
        _popoverController.show();
      } else {
        _popoverController.hide();
      }
    });
  }

  void _closePopover() {
    if (widget.onToggleAudioPopover != null) {
      if (_isPopoverOpen) widget.onToggleAudioPopover!();
      return;
    }
    if (_internalPopoverOpen || _popoverController.isShowing) {
      setState(() {
        _internalPopoverOpen = false;
        if (_popoverController.isShowing) {
          _popoverController.hide();
        }
      });
    }
  }

  ThemeMode _nextThemeMode(ThemeMode current) => switch (current) {
    ThemeMode.system => ThemeMode.light,
    ThemeMode.light => ThemeMode.dark,
    ThemeMode.dark => ThemeMode.system,
  };

  IconData _themeModeIcon(ThemeMode mode) => switch (mode) {
    ThemeMode.system => Icons.brightness_auto_outlined,
    ThemeMode.light => Icons.light_mode_outlined,
    ThemeMode.dark => Icons.dark_mode_outlined,
  };

  String _themeModeTooltip(ThemeMode mode) => switch (mode) {
    ThemeMode.system => 'Theme: System (click to switch to Light)',
    ThemeMode.light => 'Theme: Light (click to switch to Dark)',
    ThemeMode.dark => 'Theme: Dark (click to switch to System)',
  };

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = widget.compact ?? screenWidth < AgpSidebar.desktopBreakpoint;

    final body = FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: isCompact
          ? _buildCompactBar(context)
          : _buildDesktopSidebar(context),
    );

    if (!_hasCapture || widget.onToggleAudioPopover != null) {
      return body;
    }

    return OverlayPortal(
      controller: _popoverController,
      overlayChildBuilder: (overlayContext) =>
          _buildPopoverOverlay(overlayContext, isCompact: isCompact),
      child: body,
    );
  }

  Widget _buildPopoverOverlay(
    BuildContext context, {
    required bool isCompact,
  }) {
    final size = MediaQuery.sizeOf(context);
    final maxWidth = math.min(324.0, math.max(240.0, size.width - 24.0));
    final maxHeight = math.min(460.0, math.max(220.0, size.height - 96.0));

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _closePopover,
          ),
        ),
        CompositedTransformFollower(
          link: _recordButtonLink,
          showWhenUnlinked: false,
          targetAnchor: isCompact ? Alignment.bottomRight : Alignment.topLeft,
          followerAnchor: isCompact
              ? Alignment.topRight
              : Alignment.bottomLeft,
          offset: isCompact ? const Offset(0, 8) : const Offset(0, -8),
          child: AudioPopover(
            capture: widget.capture,
            controller: widget.captureController,
            onClose: _closePopover,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
          ),
        ),
      ],
    );
  }

  Widget _buildBrandMark(AgpThemeTokens tokens, {required bool showWordmark}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            border: Border.all(color: tokens.accent.withValues(alpha: 0.25)),
          ),
          child: Icon(
            Icons.graphic_eq_rounded,
            size: 16,
            color: tokens.accent,
          ),
        ),
        if (showWordmark) ...[
          const SizedBox(width: 9),
          Text(
            'AGP',
            style: TextStyle(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 15,
              letterSpacing: -0.35,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCompactBar(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Material(
      color: tokens.sidebarSurface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: tokens.borderSubtle, width: 1),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _buildBrandMark(tokens, showWordmark: true),
                  const Spacer(),
                  if (widget.onThemeModeChanged != null)
                    _buildThemeCycleButton(tokens, compact: true),
                  if (_hasCapture) ...[
                    const SizedBox(width: 6),
                    CompositedTransformTarget(
                      link: _recordButtonLink,
                      child: FocusTraversalOrder(
                        order: const NumericFocusOrder(60.0),
                        child: _buildRecordButton(
                          context,
                          tokens,
                          compact: true,
                          collapsedRail: false,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildCompactNavChip(
                      context,
                      tokens: tokens,
                      order: 1.0,
                      label: 'Chat',
                      icon: Icons.chat_bubble_outline_rounded,
                      selectedIcon: Icons.chat_bubble_rounded,
                      selected: widget.selected == AgpDestination.chat,
                      shortcut: 'Ctrl+1',
                      onTap: () =>
                          widget.onSelectDestination(AgpDestination.chat),
                    ),
                    const SizedBox(width: 4),
                    _buildCompactNavChip(
                      context,
                      tokens: tokens,
                      order: 2.0,
                      label: 'Meetings',
                      icon: Icons.calendar_today_outlined,
                      selectedIcon: Icons.calendar_today_rounded,
                      selected: widget.selected == AgpDestination.meetings,
                      shortcut: 'Ctrl+2',
                      onTap: () =>
                          widget.onSelectDestination(AgpDestination.meetings),
                    ),
                    const SizedBox(width: 4),
                    _buildCompactNavChip(
                      context,
                      tokens: tokens,
                      order: 3.0,
                      label: 'Memory',
                      icon: Icons.auto_awesome_outlined,
                      selectedIcon: Icons.auto_awesome_rounded,
                      selected: widget.selected == AgpDestination.memory,
                      shortcut: 'Ctrl+3',
                      onTap: () =>
                          widget.onSelectDestination(AgpDestination.memory),
                    ),
                    const SizedBox(width: 4),
                    _buildCompactNavChip(
                      context,
                      tokens: tokens,
                      order: 4.0,
                      label: 'Settings',
                      icon: Icons.tune_rounded,
                      selectedIcon: Icons.tune_rounded,
                      selected: widget.selected == AgpDestination.settings,
                      shortcut: 'Ctrl+,',
                      onTap: () =>
                          widget.onSelectDestination(AgpDestination.settings),
                    ),
                    if (widget.onImportText != null) ...[
                      const SizedBox(width: 4),
                      _buildCompactNavChip(
                        context,
                        tokens: tokens,
                        order: 5.0,
                        label: 'Import text',
                        icon: Icons.note_add_outlined,
                        selectedIcon: Icons.note_add_outlined,
                        selected: false,
                        onTap: widget.onImportText!,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopSidebar(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final collapsed = widget.collapsed;
    final targetWidth = collapsed
        ? AgpSidebar.collapsedWidth
        : AgpSidebar.expandedWidth;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: targetWidth,
      decoration: BoxDecoration(
        color: tokens.sidebarSurface,
        border: Border(
          right: BorderSide(color: tokens.borderSubtle, width: 1),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top brand & collapse toggle
            Padding(
              padding: EdgeInsets.fromLTRB(
                collapsed ? 10 : 14,
                14,
                collapsed ? 10 : 10,
                10,
              ),
              child: collapsed
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildBrandMark(tokens, showWordmark: false),
                        if (widget.onToggleCollapsed != null) ...[
                          const SizedBox(height: 8),
                          _buildCollapseButton(tokens, collapsed: true),
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        _buildBrandMark(tokens, showWordmark: true),
                        const Spacer(),
                        if (widget.onToggleCollapsed != null)
                          _buildCollapseButton(tokens, collapsed: false),
                      ],
                    ),
            ),

            // Primary destinations
            Padding(
              padding: EdgeInsets.symmetric(horizontal: collapsed ? 10 : 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDesktopNavItem(
                    context,
                    tokens: tokens,
                    order: 1.0,
                    label: 'Chat',
                    icon: Icons.chat_bubble_outline_rounded,
                    selectedIcon: Icons.chat_bubble_rounded,
                    selected: widget.selected == AgpDestination.chat,
                    collapsed: collapsed,
                    shortcut: 'Ctrl+1',
                    onTap: () =>
                        widget.onSelectDestination(AgpDestination.chat),
                  ),
                  const SizedBox(height: 2),
                  _buildDesktopNavItem(
                    context,
                    tokens: tokens,
                    order: 2.0,
                    label: 'Meetings',
                    icon: Icons.calendar_today_outlined,
                    selectedIcon: Icons.calendar_today_rounded,
                    selected: widget.selected == AgpDestination.meetings,
                    collapsed: collapsed,
                    shortcut: 'Ctrl+2',
                    onTap: () =>
                        widget.onSelectDestination(AgpDestination.meetings),
                  ),
                  const SizedBox(height: 2),
                  _buildDesktopNavItem(
                    context,
                    tokens: tokens,
                    order: 3.0,
                    label: 'Memory',
                    icon: Icons.auto_awesome_outlined,
                    selectedIcon: Icons.auto_awesome_rounded,
                    selected: widget.selected == AgpDestination.memory,
                    collapsed: collapsed,
                    shortcut: 'Ctrl+3',
                    onTap: () =>
                        widget.onSelectDestination(AgpDestination.memory),
                  ),
                ],
              ),
            ),

            // Scrollable quick-access lists (expanded) or spacer (collapsed)
            if (collapsed) ...[
              if (widget.onImportText != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Divider(height: 1, color: tokens.borderSubtle),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: _buildDesktopNavItem(
                    context,
                    tokens: tokens,
                    order: 5.0,
                    label: 'Import text',
                    icon: Icons.note_add_outlined,
                    selectedIcon: Icons.note_add_outlined,
                    selected: false,
                    collapsed: true,
                    onTap: widget.onImportText!,
                  ),
                ),
              ],
              const Spacer(),
            ] else
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 1, color: tokens.borderSubtle),
                      const SizedBox(height: 12),
                      _buildBookmarksSection(context, tokens),
                      const SizedBox(height: 16),
                      _buildRecentMeetingsSection(context, tokens),
                    ],
                  ),
                ),
              ),

            // Bottom-left pinned utility bar
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: tokens.borderSubtle, width: 1),
                ),
              ),
              padding: EdgeInsets.fromLTRB(
                collapsed ? 10 : 10,
                10,
                collapsed ? 10 : 10,
                10,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_hasCapture) ...[
                    CompositedTransformTarget(
                      link: _recordButtonLink,
                      child: FocusTraversalOrder(
                        order: const NumericFocusOrder(60.0),
                        child: _buildRecordButton(
                          context,
                          tokens,
                          compact: false,
                          collapsedRail: collapsed,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (collapsed)
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildDesktopNavItem(
                          context,
                          tokens: tokens,
                          order: 4.0,
                          label: 'Settings',
                          icon: Icons.tune_rounded,
                          selectedIcon: Icons.tune_rounded,
                          selected: widget.selected == AgpDestination.settings,
                          collapsed: true,
                          shortcut: 'Ctrl+,',
                          onTap: () => widget.onSelectDestination(
                            AgpDestination.settings,
                          ),
                        ),
                        if (widget.onThemeModeChanged != null) ...[
                          const SizedBox(height: 4),
                          _buildThemeCycleButton(tokens, compact: false),
                        ],
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: _buildDesktopNavItem(
                            context,
                            tokens: tokens,
                            order: 4.0,
                            label: 'Settings',
                            icon: Icons.tune_rounded,
                            selectedIcon: Icons.tune_rounded,
                            selected:
                                widget.selected == AgpDestination.settings,
                            collapsed: false,
                            shortcut: 'Ctrl+,',
                            onTap: () => widget.onSelectDestination(
                              AgpDestination.settings,
                            ),
                          ),
                        ),
                        if (widget.onThemeModeChanged != null) ...[
                          const SizedBox(width: 4),
                          _buildThemeCycleButton(tokens, compact: false),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCollapseButton(
    AgpThemeTokens tokens, {
    required bool collapsed,
  }) {
    return ExcludeFocus(
      child: IconButton(
        tooltip: collapsed ? 'Expand sidebar' : 'Collapse sidebar',
        onPressed: widget.onToggleCollapsed,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
        padding: EdgeInsets.zero,
        icon: Icon(
          collapsed
              ? Icons.keyboard_double_arrow_right_rounded
              : Icons.keyboard_double_arrow_left_rounded,
          size: 16,
          color: tokens.textMuted,
        ),
      ),
    );
  }

  Widget _buildThemeCycleButton(
    AgpThemeTokens tokens, {
    required bool compact,
  }) {
    return ExcludeFocus(
      child: IconButton(
        tooltip: _themeModeTooltip(widget.themeMode),
        onPressed: () =>
            widget.onThemeModeChanged?.call(_nextThemeMode(widget.themeMode)),
        visualDensity: VisualDensity.compact,
        constraints: BoxConstraints.tightFor(
          width: compact ? 30 : 34,
          height: compact ? 30 : 34,
        ),
        padding: EdgeInsets.zero,
        icon: Icon(
          _themeModeIcon(widget.themeMode),
          size: 17,
          color: tokens.textSecondary,
        ),
      ),
    );
  }

  Widget _buildCompactNavChip(
    BuildContext context, {
    required AgpThemeTokens tokens,
    required double order,
    required String label,
    required IconData icon,
    required IconData selectedIcon,
    required bool selected,
    String? shortcut,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final chip = FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
          color: selected ? tokens.surfaceSelected : Colors.transparent,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            hoverColor: tokens.surfaceHover,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 15,
                    color: selected ? tokens.accent : tokens.textSecondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected
                          ? tokens.textPrimary
                          : tokens.textSecondary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return shortcut == null
        ? chip
        : Tooltip(message: '$label ($shortcut)', child: chip);
  }

  Widget _buildDesktopNavItem(
    BuildContext context, {
    required AgpThemeTokens tokens,
    required double order,
    required String label,
    required IconData icon,
    required IconData selectedIcon,
    required bool selected,
    required bool collapsed,
    String? shortcut,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final tooltipMessage = shortcut == null ? label : '$label ($shortcut)';

    final tile = FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
          color: selected ? tokens.surfaceSelected : Colors.transparent,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            hoverColor: tokens.surfaceHover,
            child: SizedBox(
              height: (36.0 * tokens.densityScale).clamp(32.0, 42.0),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 10),
                child: collapsed
                    ? Center(
                        child: Icon(
                          selected ? selectedIcon : icon,
                          size: 18,
                          color: selected
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                      )
                    : Row(
                        children: [
                          Icon(
                            selected ? selectedIcon : icon,
                            size: 17,
                            color: selected
                                ? tokens.accent
                                : tokens.textSecondary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: selected
                                    ? tokens.textPrimary
                                    : tokens.textSecondary,
                                fontWeight: selected
                                    ? FontWeight.w600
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
    );

    if (collapsed || shortcut != null) {
      return Tooltip(message: tooltipMessage, child: tile);
    }
    return tile;
  }

  Widget _buildBookmarksSection(BuildContext context, AgpThemeTokens tokens) {
    final theme = Theme.of(context);
    final items = widget.bookmarks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'BOOKMARKS',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.textMuted,
                    letterSpacing: 0.7,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (items.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceSubtle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${items.length}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              'Bookmarked answers appear here.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          )
        else
          for (var i = 0; i < items.length; i++)
            FocusTraversalOrder(
              order: NumericFocusOrder(10.0 + i),
              child: _buildQuickAccessRow(
                context,
                tokens: tokens,
                icon: Icons.bookmark_outline_rounded,
                title: items[i].title,
                subtitle: items[i].subtitle,
                onTap: widget.onOpenBookmark == null
                    ? null
                    : () => widget.onOpenBookmark!(items[i].turnId),
              ),
            ),
      ],
    );
  }

  Widget _buildRecentMeetingsSection(
    BuildContext context,
    AgpThemeTokens tokens,
  ) {
    final theme = Theme.of(context);
    final recent = widget.recentMeetings.take(5).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            'RECENT MEETINGS',
            style: theme.textTheme.labelSmall?.copyWith(
              color: tokens.textMuted,
              letterSpacing: 0.7,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (recent.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              'No meetings yet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          )
        else
          for (var i = 0; i < recent.length; i++)
            FocusTraversalOrder(
              order: NumericFocusOrder(30.0 + i),
              child: _buildQuickAccessRow(
                context,
                tokens: tokens,
                icon: Icons.description_outlined,
                title: recent[i].title,
                subtitle: recent[i].subtitle,
                statusDotColor: recent[i].isRecording
                    ? tokens.recording
                    : recent[i].isTranscribing
                    ? tokens.info
                    : null,
                onTap: widget.onOpenMeeting == null
                    ? null
                    : () => widget.onOpenMeeting!(recent[i].meetingId),
              ),
            ),
        if (widget.onImportText != null) ...[
          const SizedBox(height: 6),
          FocusTraversalOrder(
            order: const NumericFocusOrder(5.0),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              child: InkWell(
                onTap: widget.onImportText,
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                hoverColor: tokens.surfaceHover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.note_add_outlined,
                        size: 15,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Import text',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.accent,
                            fontWeight: FontWeight.w600,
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
      ],
    );
  }

  Widget _buildQuickAccessRow(
    BuildContext context, {
    required AgpThemeTokens tokens,
    required IconData icon,
    required String title,
    String? subtitle,
    Color? statusDotColor,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(tokens.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        hoverColor: tokens.surfaceHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              if (statusDotColor != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: statusDotColor,
                    ),
                  ),
                )
              else
                Icon(icon, size: 14, color: tokens.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                    if (subtitle case final sub? when sub.isNotEmpty)
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.textMuted,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRecordButton(
    BuildContext context,
    AgpThemeTokens tokens, {
    required bool compact,
    required bool collapsedRail,
  }) {
    final controls = _effectiveControls!;
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: Listenable.merge([controls, widget.capture]),
      builder: (context, _) {
        final state = controls.state;
        final isRecording = state == DesktopCaptureState.recording;
        final isPaused = state == DesktopCaptureState.paused;
        final hasOffer = controls.offer != null && state == DesktopCaptureState.idle;
        final hasIssue = controls.captureError != null;

        final background = isRecording
            ? tokens.recordingSoft
            : isPaused
            ? tokens.warningSoft
            : _isPopoverOpen
            ? tokens.surfaceSelected
            : tokens.surfaceSubtle;
        final borderColor = isRecording
            ? tokens.recording.withValues(alpha: 0.45)
            : isPaused
            ? tokens.warning.withValues(alpha: 0.45)
            : tokens.borderSubtle;
        final foreground = isRecording
            ? tokens.recording
            : isPaused
            ? tokens.warning
            : tokens.textPrimary;

        final label = switch (state) {
          DesktopCaptureState.recording => 'Recording',
          DesktopCaptureState.paused => 'Paused',
          DesktopCaptureState.starting => 'Starting…',
          DesktopCaptureState.stopping => 'Stopping…',
          DesktopCaptureState.pausing => 'Pausing…',
          DesktopCaptureState.resuming => 'Resuming…',
          DesktopCaptureState.idle => 'Record',
        };

        final indicator = isRecording
            ? AgpLiveRecordingDot(
                color: tokens.recording,
                size: 7,
                pulsing: true,
              )
            : isPaused
            ? AgpLiveRecordingDot(
                color: tokens.warning,
                size: 7,
                pulsing: false,
              )
            : Icon(
                Icons.mic_none_rounded,
                size: compact ? 15 : 16,
                color: hasIssue
                    ? tokens.danger
                    : hasOffer
                    ? tokens.accent
                    : tokens.textSecondary,
              );

        final button = Semantics(
          button: true,
          label: label,
          child: Material(
            color: background,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              side: BorderSide(color: borderColor, width: 1),
            ),
            child: InkWell(
              onTap: _handleRecordPressed,
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              hoverColor: tokens.surfaceHover,
              child: collapsedRail
                  ? SizedBox(height: 36, child: Center(child: indicator))
                  : Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 10 : 12,
                        vertical: compact ? 6 : 8,
                      ),
                      child: Row(
                        mainAxisSize: compact
                            ? MainAxisSize.min
                            : MainAxisSize.max,
                        children: [
                          indicator,
                          const SizedBox(width: 7),
                          if (compact)
                            Text(
                              label,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: foreground,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          else
                            Expanded(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: foreground,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          const SizedBox(width: 2),
                          Icon(
                            _isPopoverOpen
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: foreground.withValues(alpha: 0.78),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        );

        return Tooltip(
          message: isRecording
              ? 'Recording controls'
              : 'Audio recording controls',
          child: button,
        );
      },
    );
  }
}

/// Responsive shell container that arranges [sidebar] and [child] in a single
/// [Flex] whose axis switches smoothly between horizontal (`>= 760px`) and
/// vertical (`< 760px`) without remounting [child].
///
/// Optionally layers [floatingOverlay] (such as a `FloatingRecordingPill`) over
/// the workspace canvas.
class AgpShellLayout extends StatelessWidget {
  const AgpShellLayout({
    super.key,
    required this.sidebar,
    required this.child,
    this.floatingOverlay,
    this.breakpoint = AgpSidebar.desktopBreakpoint,
  });

  final Widget sidebar;
  final Widget child;
  final Widget? floatingOverlay;
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= breakpoint;
        return ColoredBox(
          color: tokens.canvas,
          child: Flex(
            direction: isWide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              sidebar,
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    child,
                    ?floatingOverlay,
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
