import 'dart:async';

import 'package:agp_capture/agp_capture.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../theme/agp_theme_tokens.dart';
import '../duo/duo_loader.dart';

/// Formats a recording duration as `MM:SS` (or `H:MM:SS` once >= 1 hour).
String formatRecordingDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

/// Subtle live recording indicator dot with optional smooth pulse halo.
class AgpLiveRecordingDot extends StatefulWidget {
  const AgpLiveRecordingDot({
    super.key,
    required this.color,
    this.size = 8.0,
    this.pulsing = false,
  });

  final Color color;
  final double size;
  final bool pulsing;

  @override
  State<AgpLiveRecordingDot> createState() => _AgpLiveRecordingDotState();
}

class _AgpLiveRecordingDotState extends State<AgpLiveRecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant AgpLiveRecordingDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pulsing != widget.pulsing) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (widget.pulsing && !disableAnimations) {
      if (!_controller.isAnimating) {
        _controller.repeat(reverse: true);
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outerSize = widget.size * 2.0;
    return SizedBox(
      width: outerSize,
      height: outerSize,
      child: Center(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final t = _controller.value;
            final haloScale = widget.pulsing ? 1.0 + (t * 0.85) : 1.0;
            final haloAlpha = widget.pulsing ? (0.34 * (1.0 - t)) : 0.0;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (widget.pulsing)
                  Transform.scale(
                    scale: haloScale,
                    child: Container(
                      width: widget.size,
                      height: widget.size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.color.withValues(alpha: haloAlpha),
                      ),
                    ),
                  ),
                child!,
              ],
            );
          },
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color,
            ),
          ),
        ),
      ),
    );
  }
}

/// Elevated sheet anchored to the sidebar Record button.
///
/// Record opens it by itself when no audio is chosen yet, and right-click
/// (or Shift+F10) on Record opens it at any time. Before the first recording
/// it ticks the suggested microphone and system audio, so Record → Start is
/// two clicks, and it shows both sources before anything is recorded.
///
/// Wires directly to [DesktopCaptureHost] and [DesktopCaptureController] for
/// audio route selection, verified-meeting auto-start preference, manual
/// start/pause/resume/stop controls, and native companion window pop-out.
class AudioPopover extends StatefulWidget {
  const AudioPopover({
    super.key,
    this.capture,
    this.controller,
    this.onClose,
    this.elapsedOverride,
    this.maxWidth = 324.0,
    this.maxHeight = 460.0,
  }) : assert(
         capture != null || controller != null,
         'AudioPopover requires either capture or controller.',
       );

  final DesktopCaptureHost? capture;
  final DesktopCaptureController? controller;
  final VoidCallback? onClose;
  final Duration? elapsedOverride;
  final double maxWidth;
  final double maxHeight;

  DesktopCaptureController get effectiveController =>
      controller ?? capture!.controls;

  @override
  State<AudioPopover> createState() => _AudioPopoverState();
}

class _AudioPopoverState extends State<AudioPopover> {
  Timer? _ticker;
  bool _savingRoute = false;
  String? _routeActionError;

  /// The person unticked every source here, so stop suggesting defaults.
  bool _keepEmpty = false;

  DesktopCaptureController get _controls => widget.effectiveController;

  @override
  void initState() {
    super.initState();
    _controls.addListener(_onCaptureChanged);
    _syncTicker(_controls.state);
  }

  @override
  void didUpdateWidget(covariant AudioPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effectiveController != _controls) {
      oldWidget.effectiveController.removeListener(_onCaptureChanged);
      _controls.addListener(_onCaptureChanged);
    }
    _syncTicker(_controls.state);
  }

  @override
  void dispose() {
    _controls.removeListener(_onCaptureChanged);
    _ticker?.cancel();
    super.dispose();
  }

  void _onCaptureChanged() {
    _syncTicker(_controls.state);
  }

  void _syncTicker(DesktopCaptureState state) {
    if (state == DesktopCaptureState.recording) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  Duration get _displayElapsed => widget.elapsedOverride ?? _controls.elapsed;

  bool _sameTarget(CaptureTarget a, CaptureTarget? b) =>
      b != null &&
      a.kind == b.kind &&
      a.nodeSerial == b.nodeSerial &&
      a.serverCookie == b.serverCookie &&
      a.channels == b.channels;

  /// Whether the ticks shown are suggestions that are not saved yet.
  bool _suggesting(DesktopCaptureHost host) =>
      !host.hasSelection || host.needsReselection;

  /// The sources ticked in the sheet: the saved choice, or before the first
  /// recording (or after a saved source went away) the suggested defaults.
  List<CaptureTarget> _shownTargets(DesktopCaptureHost host) {
    final saved = host.selectedTargets;
    if (!_suggesting(host)) return saved;
    if (_keepEmpty && !host.hasSelection) return const [];
    final byKind = <CaptureTargetKind, CaptureTarget>{
      for (final target in host.suggestedTargets) target.kind: target,
      for (final target in saved) target.kind: target,
    };
    return [for (final kind in CaptureTargetKind.values) ?byKind[kind]];
  }

  Future<bool> _saveRoutes(
    DesktopCaptureHost host,
    List<CaptureTarget> chosen,
  ) async {
    if (_savingRoute || !host.canConfigure) return false;
    setState(() {
      _savingRoute = true;
      _routeActionError = null;
    });
    try {
      await host.saveRoutes(chosen);
      return true;
    } on DesktopCaptureFailure catch (error) {
      if (mounted) {
        setState(() => _routeActionError = error.message);
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _savingRoute = false);
      }
    }
  }

  Future<void> _updateRoute(
    DesktopCaptureHost host,
    CaptureTargetKind kind,
    CaptureTarget? selected,
  ) async {
    final nextByKind = <CaptureTargetKind, CaptureTarget>{
      for (final target in _shownTargets(host)) target.kind: target,
    };
    if (selected == null) {
      nextByKind.remove(kind);
    } else {
      nextByKind[kind] = selected;
    }
    _keepEmpty = nextByKind.isEmpty;
    await _saveRoutes(host, nextByKind.values.toList());
  }

  /// Start is ready when routes are saved, or when the suggested sources can
  /// be saved first.
  bool _canStart(DesktopCaptureController controls, DesktopCaptureHost? host) {
    if (controls.canStart) return true;
    return host != null &&
        controls.state == DesktopCaptureState.idle &&
        host.canConfigure &&
        host.audioAvailable &&
        !_savingRoute &&
        _suggesting(host) &&
        _shownTargets(host).isNotEmpty;
  }

  Future<void> _start(
    DesktopCaptureController controls,
    DesktopCaptureHost? host,
  ) async {
    if (host != null && _suggesting(host)) {
      final shown = _shownTargets(host);
      if (shown.isEmpty || !await _saveRoutes(host, shown)) return;
    }
    await controls.startManual();
  }

  String _routeKindLabel(CaptureTargetKind kind) => switch (kind) {
    CaptureTargetKind.microphone => 'Your microphone',
    CaptureTargetKind.playbackStream => 'What others say (system audio)',
  };

  String _routeMissing(CaptureTargetKind kind) => switch (kind) {
    CaptureTargetKind.microphone => 'No microphone found',
    CaptureTargetKind.playbackStream =>
      defaultTargetPlatform == TargetPlatform.windows
          ? 'No speakers found'
          : 'Nothing is playing yet. Join the call, then refresh.',
  };

  IconData _routeKindIcon(CaptureTargetKind kind) => switch (kind) {
    CaptureTargetKind.microphone => Icons.mic_none_rounded,
    CaptureTargetKind.playbackStream => Icons.volume_up_outlined,
  };

  String _statusLabel(DesktopCaptureState state, DesktopMeetingOffer? offer) =>
      switch (state) {
        DesktopCaptureState.idle =>
          offer != null ? 'Capture this meeting?' : 'Record a meeting',
        DesktopCaptureState.starting => 'Starting capture…',
        DesktopCaptureState.recording => 'Recording meeting',
        DesktopCaptureState.pausing => 'Pausing capture…',
        DesktopCaptureState.paused => 'Recording paused',
        DesktopCaptureState.resuming => 'Resuming capture…',
        DesktopCaptureState.stopping => 'Stopping capture…',
      };

  @override
  Widget build(BuildContext context) {
    final host = widget.capture;
    final controls = _controls;
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    final content = ListenableBuilder(
      listenable: Listenable.merge([controls, host, host?.speech]),
      builder: (context, _) {
        final state = controls.state;
        final offer = controls.offer;
        final isRecording = state == DesktopCaptureState.recording;
        final isPaused = state == DesktopCaptureState.paused;
        final isActive = isRecording || isPaused;
        final isTransitioning =
            state == DesktopCaptureState.starting ||
            state == DesktopCaptureState.pausing ||
            state == DesktopCaptureState.resuming ||
            state == DesktopCaptureState.stopping;

        return Material(
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: widget.maxWidth,
              maxHeight: widget.maxHeight,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surfaceElevated,
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                border: Border.all(color: tokens.borderSubtle, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: tokens.isDark ? 0.42 : 0.10,
                    ),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: tokens.isDark ? 0.24 : 0.04,
                    ),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(tokens.spaceLg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        children: [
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
                            Icon(
                              Icons.mic_none_rounded,
                              size: 18,
                              color: tokens.accent,
                            ),
                          SizedBox(width: tokens.spaceSm),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _statusLabel(state, offer),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          if (isActive) ...[
                            SizedBox(width: tokens.spaceSm),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: isRecording
                                    ? tokens.recordingSoft
                                    : tokens.warningSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                formatRecordingDuration(_displayElapsed),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: isRecording
                                      ? tokens.recording
                                      : tokens.warning,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (widget.onClose case final onClose?) ...[
                            SizedBox(width: tokens.spaceXs),
                            IconButton(
                              tooltip: 'Close audio controls',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 28,
                                height: 28,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: onClose,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: tokens.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),

                      // Detected meeting offer
                      if (offer != null &&
                          state == DesktopCaptureState.idle) ...[
                        SizedBox(height: tokens.spaceMd),
                        Container(
                          padding: EdgeInsets.all(tokens.spaceMd),
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(
                              tokens.radiusMd,
                            ),
                            border: Border.all(
                              color: tokens.accent.withValues(alpha: 0.28),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                offer.verifiedJoined
                                    ? 'Meeting joined in ${offer.application}.'
                                    : '${offer.application} may be in a meeting.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              SizedBox(height: tokens.spaceSm),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton(
                                      onPressed: controls.canStart
                                          ? () => controls.acceptOffer(
                                              offer.occurrenceId,
                                            )
                                          : null,
                                      child: const Text('Start capture'),
                                    ),
                                  ),
                                  SizedBox(width: tokens.spaceSm),
                                  TextButton(
                                    onPressed: () => controls.dismissOffer(
                                      offer.occurrenceId,
                                    ),
                                    child: const Text('Dismiss'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Audio routes section (when DesktopCaptureHost is provided)
                      if (host != null) ...[
                        SizedBox(height: tokens.spaceMd),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Record with',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: tokens.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Look for audio again',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 26,
                                height: 26,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: host.canConfigure && !_savingRoute
                                  ? () => unawaited(host.refresh())
                                  : null,
                              icon: Icon(
                                Icons.refresh_rounded,
                                size: 15,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: tokens.spaceXs),
                        if (!host.hasProbed)
                          _StatusHint(
                            icon: Icons.sensors_rounded,
                            text:
                                'Checking ${defaultTargetPlatform == TargetPlatform.windows ? 'Windows audio' : 'PipeWire audio'} routes…',
                            color: tokens.textMuted,
                          )
                        else if (!host.audioAvailable)
                          _StatusHint(
                            icon: Icons.warning_amber_rounded,
                            text:
                                '${defaultTargetPlatform == TargetPlatform.windows ? 'Windows audio' : 'PipeWire audio'} routes are unavailable.',
                            color: tokens.warning,
                          )
                        else ...[
                          for (final kind in CaptureTargetKind.values) ...[
                            _buildRouteSelector(context, host, kind),
                            SizedBox(height: tokens.spaceSm),
                          ],
                          _StatusHint(
                            icon: Icons.lock_outline_rounded,
                            text: 'Duo records only what is ticked. Audio stays on this computer.',
                            color: tokens.textMuted,
                          ),
                          SizedBox(height: tokens.spaceXs),
                          if (host.needsReselection)
                            Padding(
                              padding: EdgeInsets.only(bottom: tokens.spaceXs),
                              child: _StatusHint(
                                icon: Icons.error_outline_rounded,
                                text: 'A saved route is unavailable. Review your selection.',
                                color: tokens.danger,
                              ),
                            ),
                        ],
                      ],

                      Divider(
                        height: tokens.spaceLg,
                        color: tokens.borderSubtle,
                      ),

                      // Auto-detect verified meetings toggle
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Auto-detect meetings',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  'Start when I join a meeting',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: tokens.spaceSm),
                          Switch.adaptive(
                            value: controls.autoStart,
                            onChanged: controls.savingPreference
                                ? null
                                : (value) =>
                                      unawaited(controls.setAutoStart(value)),
                          ),
                        ],
                      ),

                      // Errors & speech status
                      if (_routeActionError case final error?) ...[
                        SizedBox(height: tokens.spaceSm),
                        _ErrorBanner(message: error),
                      ],
                      if (host?.selectionError case final error?) ...[
                        SizedBox(height: tokens.spaceSm),
                        _ErrorBanner(message: error),
                      ],
                      if (controls.captureError case final error?) ...[
                        SizedBox(height: tokens.spaceSm),
                        _ErrorBanner(message: error),
                      ],
                      if (controls.preferenceError case final error?) ...[
                        SizedBox(height: tokens.spaceSm),
                        _ErrorBanner(message: error),
                      ],
                      if (host?.speech?.status case final speechStatus?) ...[
                        SizedBox(height: tokens.spaceSm),
                        _StatusHint(
                          icon: Icons.subtitles_outlined,
                          text: speechStatus,
                          color: tokens.info,
                        ),
                      ],

                      SizedBox(height: tokens.spaceMd),

                      // Primary Start / Pause / Resume / Stop actions
                      if (state == DesktopCaptureState.idle)
                        FilledButton.icon(
                          onPressed: _canStart(controls, host)
                              ? () => unawaited(_start(controls, host))
                              : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.accent,
                            foregroundColor: tokens.accentForeground,
                            minimumSize: const Size.fromHeight(40),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                tokens.radiusMd,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.fiber_manual_record, size: 14),
                          label: const Text('Start recording'),
                        )
                      else if (isTransitioning)
                        FilledButton(
                          onPressed: null,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(40),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                tokens.radiusMd,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const DuoLoader(size: 18),
                              SizedBox(width: tokens.spaceSm),
                              Text(_statusLabel(state, offer)),
                            ],
                          ),
                        )
                      else
                        Row(
                          children: [
                            if (controls.canPause || controls.canResume) ...[
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: controls.canPause
                                      ? () => unawaited(controls.pause())
                                      : () => unawaited(controls.resume()),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 40),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        tokens.radiusMd,
                                      ),
                                    ),
                                  ),
                                  icon: Icon(
                                    controls.canPause
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    controls.canPause ? 'Pause' : 'Resume',
                                  ),
                                ),
                              ),
                              SizedBox(width: tokens.spaceSm),
                            ],
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: controls.canStop
                                    ? () => unawaited(controls.stop())
                                    : null,
                                style: FilledButton.styleFrom(
                                  backgroundColor: tokens.recording,
                                  foregroundColor:
                                      AgpThemeTokens.contrastingForeground(
                                        tokens.recording,
                                      ),
                                  minimumSize: const Size(0, 40),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      tokens.radiusMd,
                                    ),
                                  ),
                                ),
                                icon: const Icon(Icons.stop_rounded, size: 18),
                                label: const Text('Stop recording'),
                              ),
                            ),
                          ],
                        ),

                      // Companion window pop-out button (Linux native bridge)
                      if (host != null && host.supportsCompanionWindow) ...[
                        SizedBox(height: tokens.spaceSm),
                        OutlinedButton.icon(
                          onPressed: () {
                            unawaited(host.showCompanionWindow());
                            widget.onClose?.call();
                          },
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(36),
                            foregroundColor: tokens.textSecondary,
                            side: BorderSide(color: tokens.borderSubtle),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                tokens.radiusMd,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text('Pop out companion window'),
                        ),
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

    if (widget.onClose == null) return content;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose!,
      },
      child: Focus(autofocus: true, child: content),
    );
  }

  Widget _buildRouteSelector(
    BuildContext context,
    DesktopCaptureHost host,
    CaptureTargetKind kind,
  ) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final available = host.targets
        .where((target) => target.kind == kind)
        .toList();
    final shown = _shownTargets(host)
        .where((target) => target.kind == kind)
        .firstOrNull;
    final dropdownValue = available
        .where((target) => _sameTarget(target, shown))
        .firstOrNull;
    final enabled = host.canConfigure && !_savingRoute;
    final ticked = dropdownValue != null;
    final label = _routeKindLabel(kind);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 28,
          height: 24,
          child: Checkbox(
            value: ticked,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            semanticLabel: label,
            onChanged: enabled && available.isNotEmpty
                ? (value) => unawaited(
                    _updateRoute(
                      host,
                      kind,
                      value == true
                          ? (dropdownValue ??
                                host.suggestedTargets
                                    .where((target) => target.kind == kind)
                                    .firstOrNull ??
                                available.first)
                          : null,
                    ),
                  )
                : null,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    Icon(
                      _routeKindIcon(kind),
                      size: 14,
                      color: ticked ? tokens.textSecondary : tokens.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: ticked
                              ? tokens.textPrimary
                              : tokens.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              if (available.isEmpty)
                Text(
                  _routeMissing(kind),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: tokens.surfaceSubtle,
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<CaptureTarget>(
                      isExpanded: true,
                      isDense: true,
                      value: dropdownValue,
                      dropdownColor: tokens.surfaceElevated,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textPrimary,
                      ),
                      hint: Text(
                        'Not recorded',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                      items: [
                        for (final target in available)
                          DropdownMenuItem<CaptureTarget>(
                            value: target,
                            child: Text(
                              target.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: enabled
                          ? (value) =>
                                unawaited(_updateRoute(host, kind, value))
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusHint extends StatelessWidget {
  const _StatusHint({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.spaceSm,
          vertical: tokens.spaceXs + 2,
        ),
        decoration: BoxDecoration(
          color: tokens.dangerSoft,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
        ),
        child: Text(
          message,
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.danger),
        ),
      ),
    );
  }
}
