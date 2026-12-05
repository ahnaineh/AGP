import 'dart:async';

import 'package:flutter/material.dart';

import '../../desktop_call_detection.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';

/// Shows the current [CallDetection] prompt, or nothing.
class CallPromptHost extends StatelessWidget {
  const CallPromptHost({super.key, required this.detection});

  final CallDetection detection;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: detection,
    builder: (context, _) {
      final prompt = detection.prompt;
      if (prompt == null) return const SizedBox.shrink();
      return CallPromptCard(
        key: ValueKey('call-prompt-${prompt.kind.name}-${prompt.app.id}'),
        prompt: prompt,
        canRecord: detection.capture.canStart,
        onRecord: () => unawaited(detection.record()),
        onNotNow: detection.notNow,
        onNever: () => unawaited(detection.neverForApp()),
        onStop: () => unawaited(detection.stopRecording()),
        onDismiss: detection.dismiss,
      );
    },
  );
}

/// A call prompt in the Heads Up pop-up style: Duo, a heading, one line and
/// the actions.
class CallPromptCard extends StatefulWidget {
  const CallPromptCard({
    super.key,
    required this.prompt,
    required this.onRecord,
    required this.onNotNow,
    required this.onNever,
    required this.onStop,
    required this.onDismiss,
    this.canRecord = true,
    this.noticeAutoHide = const Duration(seconds: 8),
  });

  final CallPrompt prompt;
  final bool canRecord;
  final VoidCallback onRecord, onNotNow, onNever, onStop, onDismiss;

  /// How long the "recording started" notice stays up.
  final Duration noticeAutoHide;

  @override
  State<CallPromptCard> createState() => _CallPromptCardState();
}

class _CallPromptCardState extends State<CallPromptCard> {
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    if (widget.prompt.kind == CallPromptKind.autoStarted) {
      _hide = Timer(widget.noticeAutoHide, widget.onDismiss);
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  static String callName(CallApp app) =>
      app.browser ? 'Browser call' : '${app.name} call';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final prompt = widget.prompt;
    final app = prompt.app;
    final compact = ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
    final (
      String eyebrow,
      String title,
      String detail,
      Color bar,
      DuoPose pose,
      List<Widget> actions,
    ) = switch (prompt.kind) {
      CallPromptKind.start => (
        'CALL DETECTED',
        '${callName(app)} detected',
        app.browser
            ? '${app.name} is using your mic, e.g. Google Meet. '
                  'Record this meeting?'
            : 'Record this meeting?',
        tokens.accent,
        DuoPose.headsUp,
        [
          FilledButton.icon(
            style: compact.merge(
              FilledButton.styleFrom(
                backgroundColor: tokens.recording,
                foregroundColor: AgpThemeTokens.contrastingForeground(
                  tokens.recording,
                ),
              ),
            ),
            onPressed: widget.onRecord,
            icon: const Icon(Icons.fiber_manual_record, size: 14),
            label: const Text('Record'),
          ),
          TextButton(
            style: compact,
            onPressed: widget.onNotNow,
            child: const Text('Not now'),
          ),
          TextButton(
            style: compact.merge(
              TextButton.styleFrom(foregroundColor: tokens.textSecondary),
            ),
            onPressed: widget.onNever,
            child: Text('Never for ${app.name}'),
          ),
        ],
      ),
      CallPromptKind.autoStarted => (
        'RECORDING',
        'Recording your ${callName(app).toLowerCase()}',
        'Duo started recording when the call began.',
        tokens.recording,
        DuoPose.listening,
        [
          TextButton(
            style: compact,
            onPressed: widget.onStop,
            child: const Text('Stop recording'),
          ),
          TextButton(
            style: compact.merge(
              TextButton.styleFrom(foregroundColor: tokens.textSecondary),
            ),
            onPressed: widget.onNever,
            child: Text('Never for ${app.name}'),
          ),
        ],
      ),
      CallPromptKind.ended => (
        'CALL ENDED',
        'Call ended — stop recording?',
        prompt.autoStop
            ? 'Duo stops in ${_grace(prompt)} unless you keep recording.'
            : 'The ${app.browser ? 'browser call' : '${app.name} call'} '
                  'has ended.',
        tokens.recording,
        DuoPose.idle,
        [
          FilledButton.icon(
            style: compact.merge(
              FilledButton.styleFrom(
                backgroundColor: tokens.recording,
                foregroundColor: AgpThemeTokens.contrastingForeground(
                  tokens.recording,
                ),
              ),
            ),
            onPressed: widget.onStop,
            icon: const Icon(Icons.stop, size: 15),
            label: const Text('Stop'),
          ),
          TextButton(
            style: compact,
            onPressed: widget.onDismiss,
            child: const Text('Keep recording'),
          ),
        ],
      ),
    };
    final setupHint = prompt.kind == CallPromptKind.start && !widget.canRecord;

    final card = Semantics(
      liveRegion: true,
      container: true,
      label: '$title. $detail',
      child: Material(
        color: tokens.surfaceElevated,
        elevation: 8,
        shadowColor: Colors.black.withValues(alpha: 0.28),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          side: BorderSide(color: tokens.companion.withValues(alpha: 0.65)),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: ColoredBox(color: bar),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DuoMark(size: 40, pose: pose, animate: !still),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  app.browser
                                      ? Icons.public
                                      : Icons.videocam_outlined,
                                  size: 14,
                                  color: bar,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    '$eyebrow · ${app.name.toUpperCase()}',
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: bar,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: prompt.kind == CallPromptKind.start
                            ? 'Not now'
                            : 'Close',
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        color: tokens.textMuted,
                        onPressed: widget.onDismiss,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 8),
                    child: Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  if (setupHint)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, right: 8),
                      child: Text(
                        'Pick your audio in the Record menu first.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.warning,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: actions,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final sized = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: card,
    );
    if (still) return sized;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(24 * (1 - t), 0),
          child: child,
        ),
      ),
      child: sized,
    );
  }

  static String _grace(CallPrompt prompt) {
    final seconds = prompt.stopAfter!.inSeconds;
    return seconds >= 60 && seconds % 60 == 0
        ? '${seconds ~/ 60} min'
        : '$seconds s';
  }
}
