import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_capture.dart';
import 'desktop_capture_host.dart';
import 'desktop_speech_run.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/duo/duo_loader.dart';

/// In-app manual controls and the automatic-capture preference. Provides the
/// same offer actions if a Linux compositor does not surface the overlay.
final class DesktopCapturePanel extends StatelessWidget {
  const DesktopCapturePanel({
    super.key,
    required this.controller,
    this.host,
    this.headsUpSetting,
  });

  final DesktopCaptureController controller;
  final DesktopCaptureHost? host;
  final Widget? headsUpSetting;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, host, host?.speech]),
    builder: (context, _) {
      final theme = Theme.of(context);
      final tokens = AgpThemeTokens.of(context);
      final offer = controller.offer;
      final state = controller.state;
      final status = switch (state) {
        DesktopCaptureState.idle =>
          offer == null ? 'Meeting capture' : 'Capture this meeting?',
        DesktopCaptureState.starting => 'Starting capture…',
        DesktopCaptureState.recording => 'Recording meeting',
        DesktopCaptureState.pausing => 'Pausing capture…',
        DesktopCaptureState.paused => 'Recording paused',
        DesktopCaptureState.resuming => 'Resuming capture…',
        DesktopCaptureState.stopping => 'Stopping capture…',
      };
      final isRecording = state == DesktopCaptureState.recording;
      final isPaused = state == DesktopCaptureState.paused;
      final (
        Color cardBg,
        Color cardBorder,
        Color iconBg,
        Color iconFg,
      ) = isRecording
          ? (
              tokens.recordingSoft,
              tokens.recording.withValues(alpha: 0.4),
              tokens.recording.withValues(alpha: 0.16),
              tokens.recording,
            )
          : isPaused
          ? (
              tokens.warningSoft,
              tokens.warning.withValues(alpha: 0.4),
              tokens.warning.withValues(alpha: 0.16),
              tokens.warning,
            )
          : offer != null
          ? (
              tokens.accentSoft,
              tokens.accent.withValues(alpha: 0.35),
              tokens.accent.withValues(alpha: 0.16),
              tokens.accent,
            )
          : (
              tokens.surfaceSubtle,
              tokens.borderSubtle,
              tokens.surface,
              tokens.accent,
            );

      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(color: cardBorder),
              ),
              child: Padding(
                padding: EdgeInsets.all(tokens.spaceMd),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: iconBg,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          isRecording
                              ? Icons.fiber_manual_record
                              : isPaused
                              ? Icons.pause_circle_outline
                              : Icons.mic_none,
                          color: iconFg,
                          size: 18,
                        ),
                      ),
                    ),
                    SizedBox(width: tokens.spaceSm + 2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              status,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          if (offer != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              offer.verifiedJoined
                                  ? 'Meeting joined in ${offer.application}.'
                                  : '${offer.application} may be in a meeting.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                          if (host case final host?) ...[
                            const SizedBox(height: 2),
                            Text(
                              _routeSummary(host),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: host.needsReselection
                                    ? tokens.warning
                                    : tokens.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: tokens.spaceSm + 2),
            Wrap(
              spacing: tokens.spaceSm,
              runSpacing: tokens.spaceSm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (offer != null) ...[
                  FilledButton(
                    onPressed: controller.canStart
                        ? () => controller.acceptOffer(offer.occurrenceId)
                        : null,
                    child: const Text('Start capture'),
                  ),
                  TextButton(
                    onPressed: () =>
                        controller.dismissOffer(offer.occurrenceId),
                    child: const Text('Dismiss'),
                  ),
                ] else if (state == DesktopCaptureState.idle)
                  FilledButton(
                    onPressed: controller.canStart
                        ? controller.startManual
                        : null,
                    child: const Text('Start meeting'),
                  )
                else if (controller.canStop)
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.recording,
                      foregroundColor: AgpThemeTokens.contrastingForeground(
                        tokens.recording,
                      ),
                    ),
                    onPressed: controller.stop,
                    child: const Text('Stop capture'),
                  ),
                if (controller.canPause || controller.canResume)
                  OutlinedButton(
                    onPressed: controller.canPause
                        ? controller.pause
                        : controller.resume,
                    child: Text(
                      controller.canPause ? 'Pause capture' : 'Resume capture',
                    ),
                  ),
                if (host case final host?) ...[
                  OutlinedButton(
                    onPressed: host.canConfigure
                        ? () => showDialog<void>(
                            context: context,
                            builder: (_) => _RouteDialog(host: host),
                          )
                        : null,
                    child: const Text('Audio routes'),
                  ),
                  TextButton(
                    onPressed: host.canConfigure
                        ? () => showDialog<void>(
                            context: context,
                            builder: (_) => _MediaDialog(host: host),
                          )
                        : null,
                    child: const Text('Saved media'),
                  ),
                ],
              ],
            ),
            if (headsUpSetting case final setting?) ...[
              Divider(height: tokens.spaceXl, color: tokens.borderSubtle),
              setting,
            ],
            if (host case final host?) ...[
              if (host.lastSaved case final saved?)
                Padding(
                  padding: EdgeInsets.only(top: tokens.spaceSm),
                  child: Text(
                    saved,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              if (host.speech?.status case final status?)
                Padding(
                  padding: EdgeInsets.only(top: tokens.spaceSm),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.info,
                      ),
                    ),
                  ),
                ),
              if (host.speech case final speech?)
                _LiveSpeechPreview(
                  key: ValueKey((speech, speech.liveCaptionMeetingId)),
                  speech: speech,
                ),
              if (host.selectionError case final error?) _CaptureError(error),
            ] else ...[
              SizedBox(height: tokens.spaceSm),
              Material(
                color: tokens.surfaceSubtle,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  side: BorderSide(color: tokens.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tokens.spaceMd,
                    vertical: tokens.spaceXs,
                  ),
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Automatically start capture',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      'Duo starts recording when it sees you join a meeting.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    value: controller.autoStart,
                    onChanged: controller.savingPreference
                        ? null
                        : controller.setAutoStart,
                  ),
                ),
              ),
            ],
            if (controller.captureError case final error?) _CaptureError(error),
            if (host == null && controller.preferenceError != null)
              _CaptureError(controller.preferenceError!),
          ],
        ),
      );
    },
  );
}

class _CaptureError extends StatelessWidget {
  const _CaptureError(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(top: tokens.spaceSm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.dangerSoft,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          border: Border.all(color: tokens.danger.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: tokens.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.error_outline,
                  size: 16,
                  color: tokens.danger,
                ),
              ),
              SizedBox(width: tokens.spaceSm),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: tokens.danger),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _routeSummary(DesktopCaptureHost host) {
  final service = _windows ? 'Windows audio' : 'PipeWire audio';
  if (!host.hasProbed) return 'Checking $service routes…';
  if (!host.audioAvailable) return '$service routes are unavailable.';
  if (host.needsReselection) {
    return 'A saved audio route is unavailable. Review Audio routes.';
  }
  if (!host.hasSelection) return 'Select audio routes to enable capture.';
  return host.selectedTargets
      .map((target) => '${_routeName(target.kind)} · ${target.label}')
      .join('  •  ');
}

bool get _windows => defaultTargetPlatform == TargetPlatform.windows;

String _routeName(CaptureTargetKind kind) => switch (kind) {
  CaptureTargetKind.microphone => 'Microphone',
  CaptureTargetKind.playbackStream =>
    _windows ? 'System audio' : 'App playback',
};

final class _RouteDialog extends StatefulWidget {
  const _RouteDialog({required this.host});

  final DesktopCaptureHost host;

  @override
  State<_RouteDialog> createState() => _RouteDialogState();
}

final class _RouteDialogState extends State<_RouteDialog> {
  late final _chosen = {
    for (final target in widget.host.selectedTargets) target.kind: target,
  };
  bool _saving = false;
  String? _error;

  bool _same(CaptureTarget a, CaptureTarget? b) =>
      a.kind == b?.kind &&
      a.nodeSerial == b?.nodeSerial &&
      a.serverCookie == b?.serverCookie &&
      a.channels == b?.channels;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.host.saveRoutes(_chosen.values.toList());
      if (mounted) Navigator.of(context).pop();
    } on DesktopCaptureFailure catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.host,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final host = widget.host;
      return AlertDialog(
        title: const Text('Audio routes'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _windows
                      ? 'Choose the default microphone, the system audio of the default output device, or both. Capture uses only the routes you save.'
                      : 'Choose a microphone, an app playback stream, or both. Capture uses only the routes you save.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                if (host.needsReselection)
                  const _CaptureError(
                    'A saved route is unavailable. Review both choices before saving.',
                  ),
                if (_error case final error?) _CaptureError(error),
                for (final kind in CaptureTargetKind.values) ...[
                  SizedBox(height: tokens.spaceLg),
                  Builder(
                    builder: (context) {
                      final targets = host.targets
                          .where((target) => target.kind == kind)
                          .toList();
                      final selected = targets
                          .where((target) => _same(target, _chosen[kind]))
                          .firstOrNull;
                      final changed =
                          selected == null && _chosen.containsKey(kind);
                      return InputDecorator(
                        decoration: InputDecoration(
                          labelText: _routeName(kind),
                          helperText: changed
                              ? 'Selection disappeared. Clear it or choose a current route.'
                              : (targets.isEmpty ? 'No route available' : null),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<CaptureTarget>(
                            isExpanded: true,
                            value: selected,
                            hint: const Text('None'),
                            items: [
                              const DropdownMenuItem(child: Text('None')),
                              for (final target in targets)
                                DropdownMenuItem(
                                  value: target,
                                  child: Text(
                                    '${target.label} · ${target.channels == 1 ? 'mono' : 'stereo'}'
                                    '${_windows ? '' : ' · #${target.nodeSerial}'}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _saving
                                ? null
                                : (target) => setState(() {
                                    if (target == null) {
                                      _chosen.remove(kind);
                                    } else {
                                      _chosen[kind] = target;
                                    }
                                  }),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving || !host.canConfigure ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save routes'),
          ),
        ],
      );
    },
  );
}

final class _MediaDialog extends StatefulWidget {
  const _MediaDialog({required this.host});

  final DesktopCaptureHost host;

  @override
  State<_MediaDialog> createState() => _MediaDialogState();
}

final class _MediaDialogState extends State<_MediaDialog> {
  late final _entries = widget.host.inspectMedia();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Saved media'),
    content: SizedBox(
      width: 600,
      height: 320,
      child: FutureBuilder<MediaCatalog?>(
        future: _entries,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const _CaptureError(
              'Could not inspect the local media library.',
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Align(
              alignment: Alignment.topCenter,
              child: DuoLoader.inline(),
            );
          }

          final catalog = snapshot.data;
          if (catalog == null) {
            return const Text('No recordings in this workspace yet.');
          }
          final sessions = <String, List<Object>>{};
          for (final segment in catalog.segments) {
            (sessions[segment.spec.sessionId] ??= []).add(segment);
          }
          for (final track in catalog.tracks) {
            if (track.gap != null) {
              (sessions[track.sessionId] ??= []).add(track);
            }
          }
          if (sessions.isEmpty) {
            return const Text('No recordings in this workspace yet.');
          }
          final ids = sessions.keys.toList()..sort((a, b) => b.compareTo(a));
          final rows = <Object>[];
          for (final id in ids) {
            final entries = sessions[id]!..sort(_compareTrackRows);
            rows.add(id);
            rows.addAll(entries);
          }
          return ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (context, _) => Divider(
              height: 1,
              color: AgpThemeTokens.of(context).borderSubtle,
            ),
            itemBuilder: (context, index) => switch (rows[index]) {
              String id => Material(
                color: AgpThemeTokens.of(context).surfaceSubtle,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    AgpThemeTokens.of(context).radiusSm,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  title: Text(
                    'Recording',
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: AgpThemeTokens.of(context).accent),
                  ),
                  subtitle: SelectableText(
                    id,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AgpThemeTokens.of(context).textPrimary,
                    ),
                  ),
                ),
              ),
              RecoveryEntry entry => _segmentTile(context, entry),
              RecoveryTrack track => _gapTile(context, track),
              _ => throw StateError('Unknown media row'),
            },
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );

  static (String, String, int, bool) _rowOrder(Object row) => switch (row) {
    RecoveryEntry(:final spec) => (
      spec.trackId,
      spec.epochId,
      spec.startFrame,
      false,
    ),
    RecoveryTrack(:final trackId, :final epochId, :final endFrame) => (
      trackId,
      epochId,
      endFrame,
      true,
    ),
    _ => throw StateError('Unknown media row'),
  };

  static int _compareTrackRows(Object a, Object b) {
    final left = _rowOrder(a);
    final right = _rowOrder(b);
    final track = left.$1.compareTo(right.$1);
    if (track != 0) return track;
    final epoch = left.$2.compareTo(right.$2);
    if (epoch != 0) return epoch;
    final frame = left.$3.compareTo(right.$3);
    if (frame != 0) return frame;
    return (left.$4 ? 1 : 0) - (right.$4 ? 1 : 0);
  }

  String _trackLabel(String track) {
    final kind = CaptureTargetKind.values
        .where((kind) => kind.name == track)
        .firstOrNull;
    return kind == null ? track : _routeName(kind);
  }

  Widget _gapTile(BuildContext context, RecoveryTrack track) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final gap = track.gap!;
    final reason = switch (gap.reason) {
      'captureUnclosed' => 'Capture did not close cleanly.',
      'targetUnavailable' ||
      'routeUnverified' => 'The selected route changed or disappeared.',
      'pipeWireUnavailable' || 'recorderExited' => 'The recorder disconnected.',
      'storageFailure' => 'Saving audio failed.',
      'deviceUnavailable' => 'The audio device was removed or unavailable.',
      'deviceBusy' => 'Another app took exclusive control of the device.',
      'accessDenied' => 'Microphone access was denied.',
      'noAudio' => 'The recorder delivered no more audio.',
      'mediaUnavailable' => 'A saved segment is unavailable.',
      _ => 'Capture was interrupted.',
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${_trackLabel(track.trackId)} interruption',
        style: theme.textTheme.titleSmall?.copyWith(color: tokens.warning),
      ),
      subtitle: Text(
        '$reason Audio is unavailable from frame ${gap.beforeFrame}. '
        'The length of the gap is unknown.',
        style: theme.textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
      ),
    );
  }

  Widget _segmentTile(BuildContext context, RecoveryEntry entry) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final spec = entry.spec;
    final frames = entry.frames ?? 0;
    final status = switch (entry.state) {
      RecoveryState.ready => 'Ready',
      RecoveryState.recovered => 'Recovered',
      RecoveryState.interrupted => 'Interrupted • no finalized WAV',
      RecoveryState.missing => 'Missing',
      RecoveryState.corrupt => 'Corrupt',
    };
    final statusColor = switch (entry.state) {
      RecoveryState.ready || RecoveryState.recovered => tokens.success,
      RecoveryState.interrupted => tokens.warning,
      RecoveryState.missing || RecoveryState.corrupt => tokens.danger,
    };
    final path = p.join(widget.host.mediaRoot.path, spec.relativePath);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${_trackLabel(spec.trackId)} · ${spec.segmentId}',
        style: theme.textTheme.titleSmall?.copyWith(color: tokens.textPrimary),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$status${entry.isPlayable ? ' • ${spec.format.channels == 1 ? 'mono' : 'stereo'}'
                      ' • ${(frames / spec.format.sampleRate).toStringAsFixed(2)} s' : ''}',
            style: theme.textTheme.labelSmall?.copyWith(color: statusColor),
          ),
          Text(
            entry.isPlayable
                ? 'Track frames ${spec.startFrame}–${spec.startFrame + frames - 1}'
                : 'From frame ${spec.startFrame}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          SelectableText(
            entry.isPlayable ? path : spec.relativePath,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted),
          ),
        ],
      ),
      trailing: entry.isPlayable
          ? IconButton(
              tooltip: 'Copy WAV path',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: path));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('WAV path copied')),
                  );
                }
              },
              icon: const Icon(Icons.copy, size: 18),
            )
          : null,
    );
  }
}

class _LiveSpeechPreview extends StatefulWidget {
  const _LiveSpeechPreview({super.key, required this.speech});

  final DesktopSpeechRun speech;

  @override
  State<_LiveSpeechPreview> createState() => _LiveSpeechPreviewState();
}

class _LiveSpeechPreviewState extends State<_LiveSpeechPreview> {
  late final _names = widget.speech.memory.speakerNames(
    widget.speech.liveCaptionMeetingId,
  );

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return FutureBuilder<SpeakerNames>(
      future: _names,
      builder: (context, snapshot) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final text in widget.speech.liveTextWithNames(
            snapshot.data ?? const SpeakerNames.empty(),
          ))
            Padding(
              padding: EdgeInsets.only(top: tokens.spaceXs),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 112),
                child: SingleChildScrollView(
                  primary: false,
                  reverse: true,
                  child: Text(
                    text,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
