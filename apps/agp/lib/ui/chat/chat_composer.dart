import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_controller.dart';
import '../../desktop_meeting_picker.dart';
import '../../desktop_provider_profiles.dart';
import '../theme/agp_theme_tokens.dart';

/// Refined elevated desktop chat composer with model selector, optional
/// meeting-scope pill, keyboard send preference (`Enter` vs `Ctrl+Enter`), and
/// a fixed-geometry Send/Stop action button.
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.textController,
    required this.focusNode,
    required this.onSend,
    required this.onStop,
    required this.onOpenConnections,
    required this.onAct,
    this.sendWithEnter = true,
    this.meetings = const [],
    this.scopedMeeting,
    this.onScopeMeetingChanged,
  });

  final DesktopController controller;
  final TextEditingController textController;
  final FocusNode focusNode;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onOpenConnections;
  final Future<void> Function(Future<void> Function()) onAct;

  /// Matches `UiPreferences.sendWithEnter`:
  /// - `true`: Enter sends, Shift+Enter inserts a newline.
  /// - `false`: Ctrl/Cmd+Enter sends, Enter inserts a newline.
  final bool sendWithEnter;

  /// Available meetings for the optional scope selector pill.
  final List<Meeting> meetings;

  /// Currently scoped meeting, or `null` for `'All meetings'`.
  final Meeting? scopedMeeting;

  /// Called when the user selects or clears a meeting scope in the composer.
  final ValueChanged<Meeting?>? onScopeMeetingChanged;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focused = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      _focused = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    final next = widget.focusNode.hasFocus;
    if (next != _focused && mounted) {
      setState(() => _focused = next);
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }

    final composing = widget.textController.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    final ctrlOrMeta = keyboard.isControlPressed || keyboard.isMetaPressed;
    final shift = keyboard.isShiftPressed;
    final alt = keyboard.isAltPressed;

    if (ctrlOrMeta && !alt) {
      if (widget.controller.canStopAnswer) {
        widget.onStop();
      } else if (widget.controller.canSend(widget.textController.text)) {
        widget.onSend();
      }
      return KeyEventResult.handled;
    }

    if (widget.sendWithEnter && !shift && !ctrlOrMeta && !alt) {
      if (!widget.controller.canStopAnswer &&
          widget.controller.canSend(widget.textController.text)) {
        widget.onSend();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final showScope =
        widget.onScopeMeetingChanged != null && widget.meetings.isNotEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 520;
        final showHint = constraints.maxWidth >= (showScope ? 760 : 700);
        final hintText = widget.sendWithEnter
            ? 'Enter to send · Shift+Enter for new line'
            : 'Ctrl+Enter to send';

        return Padding(
          padding: EdgeInsets.fromLTRB(
            2,
            tokens.spaceSm,
            2,
            tokens.spaceLg + 4,
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.circular(tokens.radiusLg + 2),
              border: Border.all(
                color: _focused
                    ? tokens.accent.withValues(
                        alpha: tokens.isDark ? 0.65 : 0.55,
                      )
                    : tokens.borderSubtle,
                width: _focused ? 1.25 : 1.0,
              ),
              boxShadow: [
                if (_focused)
                  BoxShadow(
                    color: tokens.accent.withValues(alpha: 0.14),
                    blurRadius: 8,
                    spreadRadius: 1,
                  ),
                if (!tokens.isDark)
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: _focused ? 0.06 : 0.04,
                    ),
                    blurRadius: _focused ? 14 : 10,
                    offset: const Offset(0, 3),
                  ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              color: Colors.transparent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // On narrow viewports, tuck the meeting scope pill cleanly
                  // above the text field so the footer stays spacious and
                  // the Send/Stop button rect never shifts.
                  if (showScope && !wide)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        tokens.spaceMd,
                        tokens.spaceSm,
                        tokens.spaceMd,
                        0,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _MeetingScopePill(
                          meetings: widget.meetings,
                          scopedMeeting: widget.scopedMeeting,
                          enabled: !widget.controller.busy,
                          onSelected: widget.onScopeMeetingChanged!,
                        ),
                      ),
                    ),

                  // Multi-line input area
                  Focus(
                    skipTraversal: true,
                    onKeyEvent: _handleKeyEvent,
                    child: TextField(
                      controller: widget.textController,
                      focusNode: widget.focusNode,
                      minLines: 1,
                      maxLines: 6,
                      maxLength: 4000,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: tokens.textPrimary,
                      ),
                      buildCounter:
                          (
                            context, {
                            required currentLength,
                            required isFocused,
                            maxLength,
                          }) => currentLength >= 3600
                          ? Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Text(
                                '$currentLength/$maxLength',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                            )
                          : null,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: false,
                        contentPadding: EdgeInsets.fromLTRB(
                          tokens.spaceLg,
                          tokens.spaceMd + 2,
                          tokens.spaceLg,
                          tokens.spaceSm + 2,
                        ),
                        hintText: 'Ask a question or follow up',
                        hintStyle: theme.textTheme.bodyLarge?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ),
                  ),

                  Divider(height: 1, color: tokens.borderSubtle),

                  // Composer footer toolbar
                  ColoredBox(
                    color: tokens.surfaceSubtle.withValues(
                      alpha: tokens.isDark ? 0.5 : 0.45,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: tokens.spaceSm + 2,
                        vertical: tokens.spaceXs + 3,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  flex: 3,
                                  child: _ModelSelectorButton(
                                    controller: widget.controller,
                                    onOpenConnections: widget.onOpenConnections,
                                    onAct: widget.onAct,
                                  ),
                                ),
                                if (showScope && wide) ...[
                                  const SizedBox(width: 6),
                                  Flexible(
                                    flex: 2,
                                    child: _MeetingScopePill(
                                      meetings: widget.meetings,
                                      scopedMeeting: widget.scopedMeeting,
                                      enabled: !widget.controller.busy,
                                      onSelected: widget.onScopeMeetingChanged!,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (showHint) ...[
                            const SizedBox(width: 8),
                            Text(
                              hintText,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.textMuted,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          // Fixed-geometry slot guarantees identical Rect when
                          // toggling 'Send' <-> 'Stop'.
                          SizedBox(
                            width: 100,
                            height: 40,
                            child: ListenableBuilder(
                              listenable: widget.textController,
                              builder: (context, _) {
                                final stopping =
                                    widget.controller.canStopAnswer;
                                final canSubmit = widget.controller.canSend(
                                  widget.textController.text,
                                );
                                final tooltip = stopping
                                    ? 'Stop answer (Ctrl+Enter)'
                                    : widget.sendWithEnter
                                    ? 'Send (Enter)'
                                    : 'Send (Ctrl+Enter)';
                                return Tooltip(
                                  message: tooltip,
                                  child: FilledButton.icon(
                                    key: const ValueKey('composer-send-stop'),
                                    onPressed: stopping
                                        ? widget.onStop
                                        : canSubmit
                                        ? widget.onSend
                                        : null,
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      minimumSize: const Size(100, 40),
                                      maximumSize: const Size(100, 40),
                                      backgroundColor: stopping
                                          ? tokens.danger
                                          : tokens.accent,
                                      foregroundColor: stopping
                                          ? AgpThemeTokens.contrastingForeground(
                                              tokens.danger,
                                            )
                                          : tokens.accentForeground,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          tokens.radiusMd,
                                        ),
                                      ),
                                    ),
                                    icon: Icon(
                                      stopping
                                          ? Icons.stop_rounded
                                          : Icons.arrow_upward_rounded,
                                      size: 17,
                                    ),
                                    label: Text(
                                      stopping ? 'Stop' : 'Send',
                                      maxLines: 1,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ModelSelectorButton extends StatelessWidget {
  const _ModelSelectorButton({
    required this.controller,
    required this.onOpenConnections,
    required this.onAct,
  });

  final DesktopController controller;
  final VoidCallback onOpenConnections;
  final Future<void> Function(Future<void> Function()) onAct;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final current = controller.configuration;
    final routes = controller.readyRoutes(ProviderRole.chat);

    return PopupMenuButton<Object>(
      enabled: !controller.busy && !controller.changingProvider,
      position: PopupMenuPosition.over,
      tooltip: 'Choose chat model',
      onSelected: (route) {
        if (route == 'settings') {
          onOpenConnections();
        } else {
          final picked = route as ProviderRoute;
          if (controller.connectionAuthorized(picked.connectionId)) {
            onAct(
              () => controller.assignProviderRole(ProviderRole.chat, picked),
            );
          }
        }
      },
      itemBuilder: (_) => [
        for (final route in routes)
          CheckedPopupMenuItem<Object>(
            value: route,
            checked: route == controller.providerRoute(ProviderRole.chat),
            child: Text(controller.routeLabel(route)),
          ),
        if (routes.isNotEmpty) const PopupMenuDivider(),
        const PopupMenuItem<Object>(
          value: 'settings',
          child: Text('Connection settings'),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.hub_outlined,
              size: 15,
              color: current == null ? tokens.textMuted : tokens.accent,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                current?.modelId ?? 'Choose a model',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: current == null
                      ? tokens.textSecondary
                      : tokens.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.expand_more_rounded, size: 15, color: tokens.textMuted),
          ],
        ),
      ),
    );
  }
}

class _MeetingScopePill extends StatelessWidget {
  const _MeetingScopePill({
    required this.meetings,
    required this.scopedMeeting,
    required this.enabled,
    required this.onSelected,
  });

  final List<Meeting> meetings;
  final Meeting? scopedMeeting;
  final bool enabled;
  final ValueChanged<Meeting?> onSelected;

  static const _allSentinel = '__all_meetings__';

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final scoped = scopedMeeting;
    final label = scoped == null
        ? 'All meetings'
        : meetingDisplayTitle(context, scoped);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: PopupMenuButton<Object>(
            enabled: enabled,
            position: PopupMenuPosition.over,
            tooltip: 'Scope chat to a meeting',
            onSelected: (value) {
              if (value == _allSentinel) {
                onSelected(null);
              } else if (value is Meeting) {
                onSelected(value);
              }
            },
            itemBuilder: (context) => [
              CheckedPopupMenuItem<Object>(
                value: _allSentinel,
                checked: scoped == null,
                child: const Text('All meetings'),
              ),
              if (meetings.isNotEmpty) const PopupMenuDivider(),
              for (final meeting in meetings)
                CheckedPopupMenuItem<Object>(
                  value: meeting,
                  checked: meeting.id == scoped?.id,
                  child: Text(
                    meetingDisplayTitle(context, meeting),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: scoped != null ? tokens.accentSoft : tokens.surface,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(
                  color: scoped != null
                      ? tokens.citationBorder
                      : tokens.borderSubtle,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    scoped != null
                        ? Icons.filter_alt_outlined
                        : Icons.calendar_today_outlined,
                    size: 14,
                    color: scoped != null ? tokens.accent : tokens.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scoped != null
                            ? tokens.accent
                            : tokens.textSecondary,
                      ),
                    ),
                  ),
                  if (scoped == null) ...[
                    const SizedBox(width: 2),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 14,
                      color: tokens.textMuted,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (scoped != null) ...[
          const SizedBox(width: 2),
          Tooltip(
            message: 'Clear meeting scope',
            child: InkWell(
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              onTap: enabled ? () => onSelected(null) : null,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: tokens.accent,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
