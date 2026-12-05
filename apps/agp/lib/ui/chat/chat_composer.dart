import 'dart:async';
import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_capture.dart' show DesktopCaptureFailure;
import '../../desktop_controller.dart';
import '../../desktop_dictation.dart';
import '../../desktop_meeting_picker.dart';
import '../../desktop_provider_profiles.dart';
import '../../desktop_speech_provider.dart' show SpeechFailure;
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
    this.onConnectModel,
    this.sendWithEnter = true,
    this.meetings = const [],
    this.scopedMeeting,
    this.onScopeMeetingChanged,
    this.transcribe,
    this.active = true,
  });

  final DesktopController controller;
  final TextEditingController textController;
  final FocusNode focusNode;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onOpenConnections;
  final Future<void> Function(Future<void> Function()) onAct;

  /// With no model connected, the model chip reads "Connect a model to ask"
  /// and opens the connect sheet through this.
  final VoidCallback? onConnectModel;
  final DictationTranscriber? transcribe;
  final bool active;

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
  static const _draftLimit = 4000;
  static const _waveformCapacity = 160;
  final _waveform = ValueNotifier<List<double>>(const []);
  bool _focused = false;
  _Dictation? _dictation;
  String? _dictationError;

  bool get _canSend =>
      widget.active &&
      switch (_dictation) {
        null => widget.controller.canSend(widget.textController.text),
        final current => current.recording && widget.controller.canStartAnswer,
      };

  void _submit() {
    if (!_canSend) return;
    if (_dictation case final current?) {
      current.sendWith = widget.controller.configuration;
      current.sendDraft = widget.textController.text;
      _stopDictation();
    } else {
      widget.onSend();
    }
  }

  void _stopDictation() {
    final current = _dictation;
    if (current == null || !current.recording) return;
    setState(() {
      current.recording = false;
      current.transcribing = true;
      current.finish.complete(true);
    });
  }

  Future<void> _startDictation() async {
    final transcribe = widget.transcribe;
    if (transcribe == null || !widget.active || _dictation != null) return;
    final current = _Dictation();
    _waveform.value = const [];
    setState(() {
      _dictation = current;
      _dictationError = null;
    });
    widget.focusNode.requestFocus();
    bool cancelled() => current.cancelled || !mounted || !widget.active;
    var send = false;
    try {
      final text = await transcribe(
        finish: current.finish.future,
        cancelled: cancelled,
        onRecording: () {
          if (!cancelled()) setState(() => current.recording = true);
        },
        onTranscribing: () {
          if (!cancelled()) {
            setState(() {
              current.recording = false;
              current.transcribing = true;
            });
          }
        },
        onLevel: (level) {
          if (cancelled() || !current.recording) return;
          final levels = _waveform.value;
          _waveform.value = [
            ...(levels.length == _waveformCapacity ? levels.skip(1) : levels),
            level,
          ];
        },
      );
      if (cancelled() || text == null) return;
      if (text.isEmpty) {
        _dictationError = 'No speech detected. Try again.';
        return;
      }
      final originalDraft = widget.textController.text;
      final draft = originalDraft.trimRight();
      final combined = draft.isEmpty ? text : '$draft $text';
      if (combined.characters.length > _draftLimit) {
        _dictationError = 'Dictation would exceed the message limit. Shorten the draft and try again.';
        return;
      }
      widget.textController.value = TextEditingValue(
        text: combined,
        selection: TextSelection.collapsed(offset: combined.length),
      );
      send =
          current.sendWith != null &&
          identical(widget.controller.configuration, current.sendWith) &&
          current.sendDraft == originalDraft &&
          widget.controller.canSend(combined);
      if (current.sendWith != null && !send) {
        _dictationError =
            'Transcript added to the draft. Press Send when ready.';
      }
    } catch (error) {
      if (!cancelled()) {
        _dictationError = switch (error) {
          SpeechFailure(:final message) ||
          DesktopCaptureFailure(:final message) => message,
          _ => 'Could not transcribe the microphone clip. Try again.',
        };
      }
    } finally {
      if (mounted) setState(() => _dictation = null);
    }
    if (send && !cancelled()) widget.onSend();
  }

  @override
  void initState() {
    super.initState();
    _focused = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active || oldWidget.controller != widget.controller) {
      _dictation?.cancel();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      _focused = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    _dictation?.cancel();
    _waveform.dispose();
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
    if (key == LogicalKeyboardKey.escape && _dictation != null) {
      setState(() => _dictation!.cancel());
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }

    final composing = widget.textController.value.composing;
    if (_dictation == null && composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    final ctrlOrMeta = keyboard.isControlPressed || keyboard.isMetaPressed;
    final shift = keyboard.isShiftPressed;
    final alt = keyboard.isAltPressed;

    if (ctrlOrMeta && !alt) {
      if (widget.controller.canStopAnswer) {
        widget.onStop();
      } else {
        _submit();
      }
      return KeyEventResult.handled;
    }

    if (widget.sendWithEnter && !shift && !ctrlOrMeta && !alt) {
      if (!widget.controller.canStopAnswer) _submit();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final dictation = _dictation;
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
                  if (widget.controller.configuration?.provider ==
                      LiveProvider.chatgpt)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: tokens.spaceMd),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text('Using ChatGPT plan'),
                          TextButton(
                            onPressed: () => widget.onAct(
                              widget.controller.manageChatGptUsage,
                            ),
                            child: const Text('Manage usage'),
                          ),
                        ],
                      ),
                    ),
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
                          enabled:
                              !widget.controller.busy && _dictation == null,
                          onSelected: widget.onScopeMeetingChanged!,
                        ),
                      ),
                    ),

                  // Multi-line input area
                  Focus(
                    skipTraversal: true,
                    onKeyEvent: _handleKeyEvent,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Offstage(
                          offstage: dictation != null,
                          child: TextField(
                            controller: widget.textController,
                            focusNode: widget.focusNode,
                            readOnly: dictation != null,
                            minLines: 1,
                            maxLines: 6,
                            maxLength: _draftLimit,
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
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(color: tokens.textMuted),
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
                        if (dictation != null)
                          _dictationInput(context, dictation),
                      ],
                    ),
                  ),

                  if (_dictationError != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _dictationError!,
                          style: TextStyle(color: theme.colorScheme.error),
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
                                    onConnectModel: widget.onConnectModel,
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
                                      enabled:
                                          !widget.controller.busy &&
                                          _dictation == null,
                                      onSelected: widget.onScopeMeetingChanged!,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (showHint && dictation == null) ...[
                            const SizedBox(width: 8),
                            Text(
                              hintText,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.textMuted,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                          if (widget.transcribe != null && dictation == null)
                            IconButton(
                              tooltip: 'Transcribe microphone',
                              onPressed:
                                  widget.active && !widget.controller.busy
                                  ? _startDictation
                                  : null,
                              icon: const Icon(Icons.mic_none_rounded),
                            ),
                          if (dictation != null && !dictation.cancelled)
                            IconButton(
                              tooltip: 'Cancel dictation',
                              onPressed: () => setState(dictation.cancel),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          if (dictation?.recording == true)
                            IconButton(
                              tooltip: 'Stop and transcribe',
                              onPressed: _stopDictation,
                              icon: const Icon(Icons.stop_rounded),
                            ),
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
                                final tooltip = stopping
                                    ? 'Stop answer (Ctrl+Enter)'
                                    : _dictation?.recording == true
                                    ? 'Stop recording, transcribe and send'
                                    : widget.sendWithEnter
                                    ? 'Send (Enter)'
                                    : 'Send (Ctrl+Enter)';
                                return Tooltip(
                                  message: tooltip,
                                  child: FilledButton.icon(
                                    key: const ValueKey('composer-send-stop'),
                                    onPressed: stopping
                                        ? widget.onStop
                                        : _canSend
                                        ? _submit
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

  Widget _dictationInput(BuildContext context, _Dictation current) {
    final tokens = AgpThemeTokens.of(context);
    return SizedBox(
      height: 56,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: tokens.spaceLg, vertical: 12),
        child: current.recording
            ? Semantics(
                label: 'Recording microphone',
                liveRegion: true,
                child: CustomPaint(
                  key: const ValueKey('dictation-waveform'),
                  painter: _WaveformPainter(_waveform, tokens.accent),
                ),
              )
            : Semantics(
                liveRegion: true,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    current.cancelled
                        ? 'Discarding dictation…'
                        : current.transcribing
                        ? 'Transcribing…'
                        : 'Starting microphone…',
                  ),
                ),
              ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.levels, this.color) : super(repaint: levels);

  final ValueNotifier<List<double>> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const spacing = 5.0;
    final count = (size.width / spacing).floor();
    final samples = levels.value;
    final paint = Paint()
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final sample = samples.length - count + i;
      final level = sample < 0 ? 0.0 : samples[sample].clamp(0.0, 1.0);
      final half = 1 + math.sqrt(level) * (size.height / 2 - 3);
      final x = (i + 0.5) * spacing;
      paint.color = level == 0 ? color.withValues(alpha: 0.32) : color;
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.levels != levels;
}

class _Dictation {
  final finish = Completer<bool>();
  bool recording = false;
  bool transcribing = false;
  bool cancelled = false;
  SessionProvider? sendWith;
  String? sendDraft;

  void cancel() {
    cancelled = true;
    recording = false;
    if (!finish.isCompleted) finish.complete(false);
  }
}

class _ModelSelectorButton extends StatelessWidget {
  const _ModelSelectorButton({
    required this.controller,
    required this.onOpenConnections,
    required this.onAct,
    this.onConnectModel,
  });

  final DesktopController controller;
  final VoidCallback onOpenConnections;
  final VoidCallback? onConnectModel;
  final Future<void> Function(Future<void> Function()) onAct;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final current = controller.configuration;
    final routes = controller.readyRoutes(ProviderRole.chat);

    if (current == null && routes.isEmpty && onConnectModel != null) {
      final enabled = !controller.busy && !controller.changingProvider;
      return Tooltip(
        message: 'Connect an AI model',
        child: Material(
          color: tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            side: BorderSide(color: tokens.borderSubtle),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            onTap: enabled ? onConnectModel : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.hub_outlined, size: 15, color: tokens.accent),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Connect a model to ask',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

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
                current == null
                    ? 'Choose a model'
                    : current.provider.installed
                    ? providerName(current.provider)
                    : current.provider == LiveProvider.chatgpt
                    ? controller.planModelLabel(
                        controller
                                .providerRoute(ProviderRole.chat)
                                ?.connectionId ??
                            '',
                        current.modelId,
                      )
                    : current.modelId,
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
