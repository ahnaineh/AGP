import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../../desktop_notes.dart';
import '../../desktop_speech_run.dart';
import '../theme/agp_theme_tokens.dart';
import 'audio_popover.dart';

/// Callback invoked when the user saves a quick timestamped note from
/// [FloatingRecordingPill].
typedef QuickNoteSaveCallback =
    FutureOr<void> Function(String text, RecordingNoteAnchor? anchor);

/// Sleek in-app floating recording & transcription pill overlaid over the
/// workspace canvas whenever capture is active, paused, or transcribing.
///
/// Completely hidden when idle or when both [capture] and [controller] are
/// `null` (such as on Windows or in standard UI tests).
class FloatingRecordingPill extends StatefulWidget {
  const FloatingRecordingPill({
    super.key,
    this.capture,
    this.controller,
    this.speech,
    this.isTranscribing,
    this.transcribingLabel,
    this.onSaveQuickNote,
    this.elapsedOverride,
    this.alignment = Alignment.bottomCenter,
    this.margin = const EdgeInsets.fromLTRB(12, 12, 12, 16),
  });

  final DesktopCaptureHost? capture;
  final DesktopCaptureController? controller;
  final DesktopSpeechRun? speech;

  /// Optional explicit transcribing override for tests or custom hosts.
  final bool? isTranscribing;
  final String? transcribingLabel;

  /// Optional callback to handle saving a quick timestamped note. When omitted,
  /// saves directly to `capture.notes` for `capture.activeMeetingId`.
  final QuickNoteSaveCallback? onSaveQuickNote;

  /// Optional deterministic elapsed override (primarily for tests).
  final Duration? elapsedOverride;

  final AlignmentGeometry alignment;
  final EdgeInsetsGeometry margin;

  DesktopCaptureController? get effectiveController =>
      controller ?? capture?.controls;

  DesktopSpeechRun? get effectiveSpeech => speech ?? capture?.speech;

  @override
  State<FloatingRecordingPill> createState() => _FloatingRecordingPillState();
}

class _FloatingRecordingPillState extends State<FloatingRecordingPill> {
  Timer? _ticker;
  Timer? _savedToastTimer;
  final Stopwatch _stopwatch = Stopwatch();
  Duration _elapsed = Duration.zero;
  DesktopCaptureState? _lastState;

  bool _noteOpen = false;
  bool _savingNote = false;
  bool _recentlySaved = false;
  String? _noteError;
  RecordingNoteAnchor? _noteAnchor;
  String? _noteTimestamp;
  final TextEditingController _noteText = TextEditingController();
  final FocusNode _noteFocus = FocusNode();

  DesktopCaptureController? get _controls => widget.effectiveController;

  @override
  void initState() {
    super.initState();
    _controls?.addListener(_onCaptureChanged);
    if (_controls != null) {
      _syncClock(_controls!.state);
    }
  }

  @override
  void didUpdateWidget(covariant FloatingRecordingPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effectiveController != _controls) {
      oldWidget.effectiveController?.removeListener(_onCaptureChanged);
      _controls?.addListener(_onCaptureChanged);
      if (_controls != null) {
        _syncClock(_controls!.state);
      } else {
        _resetClock();
      }
    }
  }

  @override
  void dispose() {
    _controls?.removeListener(_onCaptureChanged);
    _ticker?.cancel();
    _savedToastTimer?.cancel();
    _stopwatch.stop();
    _noteText.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  void _onCaptureChanged() {
    final controls = _controls;
    if (controls == null) return;
    _syncClock(controls.state);
  }

  void _resetClock() {
    _stopwatch
      ..stop()
      ..reset();
    _ticker?.cancel();
    _ticker = null;
    _elapsed = Duration.zero;
    _lastState = null;
  }

  void _syncClock(DesktopCaptureState state) {
    if (_lastState == state) return;
    _lastState = state;
    if (state == DesktopCaptureState.recording) {
      if (!_stopwatch.isRunning) {
        _stopwatch.start();
      }
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _elapsed = _stopwatch.elapsed);
      });
    } else if (state == DesktopCaptureState.paused ||
        state == DesktopCaptureState.pausing ||
        state == DesktopCaptureState.resuming) {
      _stopwatch.stop();
      _ticker?.cancel();
      _ticker = null;
      _elapsed = _stopwatch.elapsed;
    } else if (state == DesktopCaptureState.idle) {
      _stopwatch
        ..stop()
        ..reset();
      _ticker?.cancel();
      _ticker = null;
      _elapsed = Duration.zero;
      if (_noteOpen && mounted) {
        setState(() {
          _noteOpen = false;
          _noteError = null;
          _noteAnchor = null;
          _noteTimestamp = null;
        });
      }
    }
  }

  Duration get _displayElapsed => widget.elapsedOverride ?? _elapsed;

  bool get _canTakeQuickNote {
    if (widget.onSaveQuickNote != null) return true;
    final host = widget.capture;
    return host != null &&
        host.notes != null &&
        host.activeMeetingId != null;
  }

  void _toggleQuickNote() {
    if (!_noteOpen) {
      final host = widget.capture;
      final meetingId = host?.activeMeetingId;
      final anchor =
          (host != null && meetingId != null) ? host.markNow(meetingId) : null;
      setState(() {
        _noteOpen = true;
        _noteError = null;
        _noteAnchor = anchor;
        _noteTimestamp = formatRecordingDuration(_displayElapsed);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _noteOpen) {
          _noteFocus.requestFocus();
        }
      });
    } else {
      _closeQuickNote();
    }
  }

  void _closeQuickNote() {
    if (!_noteOpen) return;
    setState(() {
      _noteOpen = false;
      _noteError = null;
      _noteAnchor = null;
      _noteTimestamp = null;
    });
  }

  Future<void> _saveQuickNote() async {
    if (_savingNote) return;
    final trimmed = _noteText.text.trim();
    if (trimmed.isEmpty || trimmed.length > maxMeetingNoteLength) {
      setState(() {
        _noteError = 'Enter a note of 1–$maxMeetingNoteLength characters.';
      });
      return;
    }

    setState(() {
      _savingNote = true;
      _noteError = null;
    });

    try {
      if (widget.onSaveQuickNote case final callback?) {
        await callback(trimmed, _noteAnchor);
      } else {
        final host = widget.capture;
        final notes = host?.notes;
        final meetingId = host?.activeMeetingId;
        if (notes == null || meetingId == null) {
          throw StateError('No active recording for quick note.');
        }
        final noteId = DesktopNotes.newUserId();
        notes.addUser(meetingId, noteId, trimmed, anchor: _noteAnchor);
        host?.onSubmitNote?.call((meetingId: meetingId, noteId: noteId));
      }

      if (!mounted) return;
      _noteText.clear();
      _savedToastTimer?.cancel();
      setState(() {
        _savingNote = false;
        _noteOpen = false;
        _noteAnchor = null;
        _noteTimestamp = null;
        _recentlySaved = true;
      });
      _savedToastTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() => _recentlySaved = false);
        }
      });
    } on ArgumentError {
      if (!mounted) return;
      setState(() {
        _savingNote = false;
        _noteError = 'Enter a note of 1–$maxMeetingNoteLength characters.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _savingNote = false;
        _noteError = 'Could not save the note. Check local storage and retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controls = _controls;
    if (controls == null) return const SizedBox.shrink();

    final host = widget.capture;
    final speech = widget.effectiveSpeech;

    return ListenableBuilder(
      listenable: Listenable.merge([controls, host, speech]),
      builder: (context, _) {
        final state = controls.state;
        final captureActive = state != DesktopCaptureState.idle;
        final transcribing = widget.isTranscribing ?? (speech?.busy ?? false);

        if (!captureActive && !transcribing) {
          return const SizedBox.shrink();
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final narrow = maxWidth < 460;

            return Align(
              alignment: widget.alignment,
              child: Padding(
                padding: widget.margin,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (_noteOpen && captureActive) ...[
                      _buildQuickNoteCard(context, maxWidth: maxWidth),
                      const SizedBox(height: 8),
                    ],
                    if (captureActive)
                      _buildActiveRecordingPill(
                        context,
                        controls: controls,
                        host: host,
                        narrow: narrow,
                        maxWidth: maxWidth,
                      )
                    else
                      _buildTranscribingPill(
                        context,
                        speech: speech,
                        maxWidth: maxWidth,
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildActiveRecordingPill(
    BuildContext context, {
    required DesktopCaptureController controls,
    required DesktopCaptureHost? host,
    required bool narrow,
    required double maxWidth,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final state = controls.state;
    final isRecording = state == DesktopCaptureState.recording;
    final isPaused = state == DesktopCaptureState.paused;
    final isTransitioning =
        state == DesktopCaptureState.starting ||
        state == DesktopCaptureState.pausing ||
        state == DesktopCaptureState.resuming ||
        state == DesktopCaptureState.stopping;

    final statusSuffix = switch (state) {
      DesktopCaptureState.starting => 'Starting…',
      DesktopCaptureState.pausing => 'Pausing…',
      DesktopCaptureState.paused => 'Paused',
      DesktopCaptureState.resuming => 'Resuming…',
      DesktopCaptureState.stopping => 'Stopping…',
      _ => null,
    };

    final supportsPopOut = host != null && host.supportsCompanionWindow;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: math.max(220.0, maxWidth - 24.0)),
      child: Material(
        color: Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isRecording
                  ? tokens.recording.withValues(alpha: 0.36)
                  : tokens.borderStrong,
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: tokens.isDark ? 0.44 : 0.12,
                ),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: tokens.isDark ? 0.24 : 0.05,
                ),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: narrow ? 10 : 14,
              vertical: 6,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Pulsing live dot
                if (isRecording)
                  AgpLiveRecordingDot(
                    color: tokens.recording,
                    size: 8,
                    pulsing: true,
                  )
                else if (isPaused)
                  AgpLiveRecordingDot(
                    color: tokens.warning,
                    size: 8,
                    pulsing: false,
                  )
                else
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                    ),
                  ),
                SizedBox(width: narrow ? 6 : 8),

                // Monotonic tabular elapsed timer
                Semantics(
                  liveRegion: true,
                  label: isPaused ? 'Recording paused' : 'Recording elapsed',
                  child: Text(
                    formatRecordingDuration(_displayElapsed),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),

                if (statusSuffix != null && !narrow) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      statusSuffix,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isPaused ? tokens.warning : tokens.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ] else if (_recentlySaved && !narrow) ...[
                  const SizedBox(width: 6),
                  Text(
                    'Note saved',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],

                // Divider before action buttons
                Container(
                  margin: EdgeInsets.symmetric(horizontal: narrow ? 6 : 10),
                  width: 1,
                  height: 18,
                  color: tokens.borderSubtle,
                ),

                // Quick timestamped Note button
                if (_canTakeQuickNote) ...[
                  _PillActionButton(
                    icon: Icons.edit_note_rounded,
                    label: narrow ? null : 'Note',
                    tooltip: 'Add timestamped note',
                    selected: _noteOpen,
                    onPressed: isTransitioning ? null : _toggleQuickNote,
                  ),
                  SizedBox(width: narrow ? 2 : 4),
                ],

                // Pause / Resume button
                if (controls.canPause || controls.canResume) ...[
                  _PillIconButton(
                    icon: controls.canPause
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    tooltip: controls.canPause
                        ? 'Pause recording'
                        : 'Resume recording',
                    color: tokens.textPrimary,
                    onPressed: controls.canPause
                        ? () => unawaited(controls.pause())
                        : () => unawaited(controls.resume()),
                  ),
                  SizedBox(width: narrow ? 2 : 4),
                ],

                // Stop button
                if (controls.canStop)
                  _PillStopButton(
                    compact: narrow,
                    onPressed: () => unawaited(controls.stop()),
                  ),

                // Native companion window pop-out button
                if (supportsPopOut) ...[
                  SizedBox(width: narrow ? 2 : 4),
                  _PillIconButton(
                    icon: Icons.open_in_new_rounded,
                    tooltip: 'Pop out recording window',
                    color: tokens.textSecondary,
                    onPressed: () => unawaited(host.showCompanionWindow()),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTranscribingPill(
    BuildContext context, {
    required DesktopSpeechRun? speech,
    required double maxWidth,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final label =
        widget.transcribingLabel ?? speech?.status ?? 'Transcribing recording…';

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: math.max(200.0, maxWidth - 24.0)),
      child: Material(
        color: Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.borderSubtle, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: tokens.isDark ? 0.40 : 0.10,
                ),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.info,
                  ),
                ),
                const SizedBox(width: 9),
                Flexible(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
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

  Widget _buildQuickNoteCard(
    BuildContext context, {
    required double maxWidth,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final cardWidth = math.min(340.0, math.max(240.0, maxWidth - 24.0));
    final stamp = _noteTimestamp;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _closeQuickNote,
      },
      child: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: cardWidth,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              border: Border.all(color: tokens.borderSubtle, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: tokens.isDark ? 0.42 : 0.12,
                  ),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Padding(
              padding: EdgeInsets.all(tokens.spaceMd),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.edit_note_rounded,
                        size: 16,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          stamp == null
                              ? 'Quick note'
                              : 'Quick note · $stamp',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close quick note',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: _closeQuickNote,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 15,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _noteText,
                    focusNode: _noteFocus,
                    minLines: 2,
                    maxLines: 4,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => unawaited(_saveQuickNote()),
                    decoration: InputDecoration(
                      hintText: 'Add a timestamped note…',
                      isDense: true,
                      filled: true,
                      fillColor: tokens.surfaceSubtle,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                  ),
                  if (_noteError case final error?) ...[
                    const SizedBox(height: 6),
                    Text(
                      error,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _savingNote ? null : _closeQuickNote,
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 6),
                      FilledButton(
                        onPressed: _savingNote
                            ? null
                            : () => unawaited(_saveQuickNote()),
                        style: FilledButton.styleFrom(
                          backgroundColor: tokens.accent,
                          foregroundColor: tokens.accentForeground,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: Text(_savingNote ? 'Saving…' : 'Save note'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillActionButton extends StatelessWidget {
  const _PillActionButton({
    required this.icon,
    this.label,
    required this.tooltip,
    required this.selected,
    required this.onPressed,
  });

  final IconData icon;
  final String? label;
  final String tooltip;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? tokens.accentSoft : tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(999),
          hoverColor: tokens.surfaceHover,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: label == null ? 7 : 10,
              vertical: 6,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? tokens.accent : tokens.textPrimary,
                ),
                if (label case final text?) ...[
                  const SizedBox(width: 4),
                  Text(
                    text,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected ? tokens.accent : tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PillIconButton extends StatelessWidget {
  const _PillIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          hoverColor: tokens.surfaceHover,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Center(child: Icon(icon, size: 17, color: color)),
          ),
        ),
      ),
    );
  }
}

class _PillStopButton extends StatelessWidget {
  const _PillStopButton({required this.compact, required this.onPressed});

  final bool compact;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final fg = AgpThemeTokens.contrastingForeground(tokens.recording);
    return Tooltip(
      message: 'Stop recording',
      child: Semantics(
        button: true,
        label: 'Stop recording',
        child: Material(
          color: tokens.recording,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(999),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 7 : 10,
                vertical: 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.stop_rounded, size: 15, color: fg),
                  if (!compact) ...[
                    const SizedBox(width: 4),
                    Text(
                      'Stop',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
