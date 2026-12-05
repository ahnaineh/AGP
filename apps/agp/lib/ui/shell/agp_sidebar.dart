import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../duo/duo_mark.dart';
import '../find/find_palette.dart' show findShortcutLabel;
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
    this.isPaused = false,
    this.isTranscribing = false,
  });

  final String meetingId;
  final String title;
  final String? subtitle;
  final bool isRecording;
  final bool isPaused;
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
    this.onAskOrFind,
    this.capture,
    this.captureController,
    this.audioPopoverOpen,
    this.onToggleAudioPopover,
    this.onOpenLiveMeeting,
    this.openRecordOptions,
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

  /// Opens the find palette (same as Ctrl+K, or ⌘K on macOS). Hidden when
  /// null.
  final VoidCallback? onAskOrFind;

  /// Optional desktop capture host. When both [capture] and [captureController]
  /// are `null`, the Record button and audio popover are completely hidden.
  final DesktopCaptureHost? capture;

  /// Optional controller override (primarily for tests without a full host).
  final DesktopCaptureController? captureController;

  /// Optional external popover open state. When `null` and
  /// [onToggleAudioPopover] is `null`, [AgpSidebar] manages an anchored
  /// [AudioPopover] automatically via [OverlayPortal].
  final bool? audioPopoverOpen;
  final VoidCallback? onToggleAudioPopover;

  /// While recording or paused, Record shows the timer and opens the live
  /// meeting through this. Without it, Record opens the recording options.
  final VoidCallback? onOpenLiveMeeting;

  /// Each notification opens the recording options, for example when Record
  /// is pressed elsewhere before any audio is chosen.
  final Listenable? openRecordOptions;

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
  void initState() {
    super.initState();
    widget.openRecordOptions?.addListener(_openRecordOptions);
  }

  @override
  void dispose() {
    widget.openRecordOptions?.removeListener(_openRecordOptions);
    super.dispose();
  }

  void _openRecordOptions() {
    if (!mounted || !_hasCapture || _isPopoverOpen) return;
    _handleRecordPressed();
  }

  @override
  void didUpdateWidget(covariant AgpSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openRecordOptions != widget.openRecordOptions) {
      oldWidget.openRecordOptions?.removeListener(_openRecordOptions);
      widget.openRecordOptions?.addListener(_openRecordOptions);
    }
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
    final isCompact =
        widget.compact ?? screenWidth < AgpSidebar.desktopBreakpoint;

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

  Widget _buildPopoverOverlay(BuildContext context, {required bool isCompact}) {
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
          targetAnchor: isCompact
              ? Alignment.bottomRight
              : Alignment.bottomLeft,
          followerAnchor: isCompact ? Alignment.topRight : Alignment.topLeft,
          offset: const Offset(0, 8),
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
        const DuoMark(key: ValueKey('duo-sidebar-brand'), size: 32),
        if (showWordmark) ...[
          const SizedBox(width: 10),
          Text(
            'Duo',
            style: TextStyle(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 18,
              letterSpacing: -0.4,
            ),
          ),
        ],
      ],
    );
  }

  ({String label, IconData icon, IconData selectedIcon}) _destinationSpec(
    AgpDestination destination,
  ) => switch (destination) {
    AgpDestination.chat => (
      label: 'Ask',
      icon: Icons.chat_bubble_outline_rounded,
      selectedIcon: Icons.chat_bubble_rounded,
    ),
    AgpDestination.meetings => (
      label: 'Meetings',
      icon: Icons.calendar_today_outlined,
      selectedIcon: Icons.calendar_today_rounded,
    ),
    AgpDestination.memory => (
      label: 'Memory',
      icon: Icons.auto_awesome_outlined,
      selectedIcon: Icons.auto_awesome_rounded,
    ),
    AgpDestination.settings => (
      label: 'Settings',
      icon: Icons.tune_rounded,
      selectedIcon: Icons.tune_rounded,
    ),
  };

  static const _shortcuts = {
    AgpDestination.chat: 'Ctrl+1',
    AgpDestination.meetings: 'Ctrl+2',
    AgpDestination.memory: 'Ctrl+3',
    AgpDestination.settings: 'Ctrl+,',
  };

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
                  if (widget.onAskOrFind != null)
                    ExcludeFocus(
                      child: IconButton(
                        tooltip: _askOrFindLabel(context),
                        onPressed: widget.onAskOrFind,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.search_rounded,
                          size: 19,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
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
                    for (final (i, destination)
                        in AgpDestination.values.indexed) ...[
                      if (i > 0) const SizedBox(width: 4),
                      _buildCompactNavChip(
                        context,
                        tokens: tokens,
                        order: i + 1.0,
                        label: _destinationSpec(destination).label,
                        icon: _destinationSpec(destination).icon,
                        selectedIcon: _destinationSpec(destination)
                            .selectedIcon,
                        selected: widget.selected == destination,
                        shortcut: _shortcuts[destination],
                        onTap: () => widget.onSelectDestination(destination),
                      ),
                    ],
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
    final pad = collapsed ? 10.0 : 12.0;

    Widget navItem(AgpDestination destination, double order) {
      final spec = _destinationSpec(destination);
      return _buildDesktopNavItem(
        context,
        tokens: tokens,
        order: order,
        label: spec.label,
        icon: spec.icon,
        selectedIcon: spec.selectedIcon,
        selected: widget.selected == destination,
        collapsed: collapsed,
        shortcut: _shortcuts[destination],
        onTap: () => widget.onSelectDestination(destination),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: targetWidth,
      decoration: BoxDecoration(
        color: tokens.sidebarSurface,
        border: Border(right: BorderSide(color: tokens.borderSubtle, width: 1)),
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Brand & collapse toggle
            Padding(
              padding: EdgeInsets.fromLTRB(collapsed ? 10 : 14, 14, pad, 12),
              child: collapsed
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildBrandMark(tokens, showWordmark: false),
                        if (widget.onToggleCollapsed != null) ...[
                          const SizedBox(height: 6),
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

            // Primary actions: Record, then Ask or find.
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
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
                    const SizedBox(height: 8),
                  ],
                  if (widget.onAskOrFind != null) ...[
                    _buildAskOrFind(context, tokens, collapsed: collapsed),
                    const SizedBox(height: 10),
                  ],
                  navItem(AgpDestination.chat, 1.0),
                  const SizedBox(height: 2),
                  navItem(AgpDestination.meetings, 2.0),
                  const SizedBox(height: 2),
                  navItem(AgpDestination.memory, 3.0),
                ],
              ),
            ),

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
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildRecentMeetingsSection(context, tokens),
                      const SizedBox(height: 14),
                      _buildBookmarksSection(context, tokens),
                    ],
                  ),
                ),
              ),

            // Pinned bottom: Settings, theme, and where data lives.
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: tokens.borderSubtle, width: 1),
                ),
              ),
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (collapsed) ...[
                    navItem(AgpDestination.settings, 4.0),
                    if (widget.onThemeModeChanged != null) ...[
                      const SizedBox(height: 4),
                      _buildThemeCycleButton(tokens, compact: false),
                    ],
                  ] else
                    Row(
                      children: [
                        Expanded(child: navItem(AgpDestination.settings, 4.0)),
                        if (widget.onThemeModeChanged != null) ...[
                          const SizedBox(width: 4),
                          _buildThemeCycleButton(tokens, compact: false),
                        ],
                      ],
                    ),
                  const SizedBox(height: 4),
                  _buildOnDeviceNote(context, tokens, collapsed: collapsed),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOnDeviceNote(
    BuildContext context,
    AgpThemeTokens tokens, {
    required bool collapsed,
  }) {
    final theme = Theme.of(context);
    const message =
        'Recordings, transcripts, notes and memory are stored on this '
        'computer. Text is sent to your AI provider only when a feature needs '
        'it, such as answering a question.';
    return Tooltip(
      message: message,
      child: Semantics(
        label: 'On this device. $message',
        excludeSemantics: true,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? 0 : 10,
            vertical: 4,
          ),
          child: Row(
            mainAxisAlignment: collapsed
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: tokens.success),
              if (!collapsed) ...[
                const SizedBox(width: 7),
                Text(
                  'On this device',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _askOrFindLabel(BuildContext context) =>
      'Ask or find (${findShortcutLabel(Theme.of(context).platform)})';

  Widget _buildAskOrFind(
    BuildContext context,
    AgpThemeTokens tokens, {
    required bool collapsed,
  }) {
    final theme = Theme.of(context);
    final child = Semantics(
      button: true,
      label: _askOrFindLabel(context),
      onTap: widget.onAskOrFind,
      excludeSemantics: true,
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        child: InkWell(
          onTap: widget.onAskOrFind,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          hoverColor: tokens.surfaceHover,
          child: SizedBox(
            height: 36,
            child: collapsed
                ? Center(
                    child: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: tokens.textSecondary,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        Icon(
                          Icons.search_rounded,
                          size: 17,
                          color: tokens.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Ask or find…',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.surfaceSubtle,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: tokens.borderSubtle),
                          ),
                          child: Text(
                            findShortcutLabel(theme.platform)
                                .replaceAll('+', ' '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.textSecondary,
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
    );
    return FocusTraversalOrder(
      order: const NumericFocusOrder(61.0),
      child: collapsed
          ? Tooltip(message: _askOrFindLabel(context), child: child)
          : child,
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
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            hoverColor: tokens.surfaceHover,
            child: Container(
              height: (36.0 * tokens.densityScale).clamp(32.0, 42.0),
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(
                    color: selected ? tokens.accent : Colors.transparent,
                    width: 3,
                  ),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 9),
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
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Saved answers',
                  style: _sectionStyle(theme, tokens),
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
          child: Text('Recent meetings', style: _sectionStyle(theme, tokens)),
        ),
        if (recent.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                const DuoMark(
                  key: ValueKey('duo-sidebar-empty'),
                  size: 28,
                  pose: DuoPose.waving,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'No meetings yet.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ),
              ],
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
                    : recent[i].isPaused
                    ? tokens.warning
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

  TextStyle? _sectionStyle(ThemeData theme, AgpThemeTokens tokens) =>
      theme.textTheme.labelMedium?.copyWith(
        color: tokens.textMuted,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      );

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

  /// One click starts recording when audio is chosen; the first time it opens
  /// the audio choice instead. While recording or paused it opens the live
  /// meeting. Right-click, long-press or Shift+F10 open the options any time.
  void _handleRecordPrimary() {
    final controls = _effectiveControls;
    if (controls == null) return;
    final state = controls.state;
    if (state == DesktopCaptureState.idle && controls.canStart) {
      if (_isPopoverOpen) _closePopover();
      unawaited(controls.startManual());
      return;
    }
    final openLive = widget.onOpenLiveMeeting;
    if (openLive != null &&
        (state == DesktopCaptureState.recording ||
            state == DesktopCaptureState.paused)) {
      if (_isPopoverOpen) _closePopover();
      openLive();
      return;
    }
    _handleRecordPressed();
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
        final isIdle = state == DesktopCaptureState.idle;
        final isRecording = state == DesktopCaptureState.recording;
        final isPaused = state == DesktopCaptureState.paused;
        final hasOffer = controls.offer != null && isIdle;
        final hasIssue = controls.captureError != null;
        final ready = isIdle && controls.canStart;

        final background = isRecording
            ? tokens.recordingSoft
            : isPaused
            ? tokens.warningSoft
            : isIdle
            ? tokens.accent
            : tokens.surfaceSubtle;
        final borderColor = isRecording
            ? tokens.recording.withValues(alpha: 0.45)
            : isPaused
            ? tokens.warning.withValues(alpha: 0.45)
            : isIdle
            ? tokens.accent
            : tokens.borderSubtle;
        final foreground = isRecording
            ? tokens.recording
            : isPaused
            ? tokens.warning
            : isIdle
            ? tokens.accentForeground
            : tokens.textSecondary;

        final label = state.label;
        final live = isRecording || isPaused;

        final indicator = isRecording
            ? AgpLiveRecordingDot(
                color: tokens.recording,
                size: 8,
                pulsing: true,
              )
            : isPaused
            ? AgpLiveRecordingDot(color: tokens.warning, size: 8)
            : isIdle
            ? Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    Icons.fiber_manual_record_rounded,
                    size: compact ? 13 : 14,
                    color: foreground,
                  ),
                  if (hasIssue || hasOffer)
                    PositionedDirectional(
                      top: -3,
                      end: -3,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: hasIssue ? tokens.danger : tokens.warning,
                          border: Border.all(color: background, width: 1.2),
                        ),
                      ),
                    ),
                ],
              )
            : SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: foreground,
                ),
              );

        final opensMeeting = live && widget.onOpenLiveMeeting != null;
        final primaryTooltip = isIdle
            ? ready
                  ? 'Record · right-click for audio options'
                  : 'Choose audio and record'
            : opensMeeting
            ? 'Open the live meeting · right-click for recording options'
            : 'Recording controls';
        final shape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: borderColor, width: 1),
        );
        final labelStyle =
            (compact ? theme.textTheme.labelMedium : theme.textTheme.labelLarge)
                ?.copyWith(color: foreground, fontWeight: FontWeight.w600);
        final timer = live
            ? _RecordingElapsed(
                controls: controls,
                style: labelStyle?.copyWith(
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              )
            : null;

        Widget options(Widget child) => CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.f10, shift: true):
                _handleRecordPressed,
            const SingleActivator(LogicalKeyboardKey.contextMenu):
                _handleRecordPressed,
          },
          child: Semantics(
            button: true,
            label: label,
            value: live ? formatRecordingDuration(controls.elapsed) : null,
            onTap: _handleRecordPrimary,
            customSemanticsActions: {
              const CustomSemanticsAction(label: 'Recording options'):
                  _handleRecordPressed,
            },
            excludeSemantics: true,
            child: child,
          ),
        );

        if (collapsedRail) {
          return Tooltip(
            message: primaryTooltip,
            child: options(
              Material(
                color: background,
                shape: shape,
                child: InkWell(
                  onTap: _handleRecordPrimary,
                  onLongPress: _handleRecordPressed,
                  onSecondaryTap: _handleRecordPressed,
                  customBorder: shape,
                  child: SizedBox(height: 38, child: Center(child: indicator)),
                ),
              ),
            ),
          );
        }

        return Tooltip(
          message: primaryTooltip,
          child: options(
            Material(
              color: background,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _handleRecordPrimary,
                onLongPress: _handleRecordPressed,
                onSecondaryTap: _handleRecordPressed,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 10 : 12,
                    vertical: compact ? 6 : 10,
                  ),
                  child: Row(
                    mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
                    children: [
                      indicator,
                      const SizedBox(width: 8),
                      if (compact)
                        Text(label, style: labelStyle)
                      else
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: labelStyle,
                          ),
                        ),
                      if (timer != null) ...[
                        SizedBox(width: compact ? 6 : 8),
                        timer,
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The running time on the Record button. It ticks once a second while
/// recording and holds still while paused.
class _RecordingElapsed extends StatefulWidget {
  const _RecordingElapsed({required this.controls, this.style});

  final DesktopCaptureController controls;
  final TextStyle? style;

  @override
  State<_RecordingElapsed> createState() => _RecordingElapsedState();
}

class _RecordingElapsedState extends State<_RecordingElapsed> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.controls.state == DesktopCaptureState.recording) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    formatRecordingDuration(widget.controls.elapsed),
    maxLines: 1,
    style: widget.style,
  );
}

/// Responsive shell container that arranges [sidebar] and [child] in a single
/// [Flex] whose axis switches smoothly between horizontal (`>= 760px`) and
/// vertical (`< 760px`) without remounting [child].
///
/// Docks [bottomBar] beneath the workspace so scrollable content has a
/// viewport clear of the recording controls.
class AgpShellLayout extends StatelessWidget {
  const AgpShellLayout({
    super.key,
    required this.sidebar,
    required this.child,
    this.bottomBar,
    this.breakpoint = AgpSidebar.desktopBreakpoint,
  });

  final Widget sidebar;
  final Widget child;
  final Widget? bottomBar;
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= breakpoint;
        return Material(
          color: tokens.canvas,
          child: Flex(
            direction: isWide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              sidebar,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: child),
                    ?bottomBar,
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
