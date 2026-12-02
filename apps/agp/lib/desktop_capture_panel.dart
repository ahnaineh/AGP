import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_capture.dart';
import 'desktop_capture_host.dart';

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
      final colors = theme.colorScheme;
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

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      state == DesktopCaptureState.recording
                          ? Icons.fiber_manual_record
                          : Icons.mic_none,
                      color: state == DesktopCaptureState.recording
                          ? colors.error
                          : colors.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              status,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          if (offer != null)
                            Text(
                              offer.verifiedJoined
                                  ? 'Meeting joined in ${offer.application}.'
                                  : '${offer.application} may be in a meeting.',
                            ),
                          if (host case final host?)
                            Text(
                              _routeSummary(host),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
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
                  TextButton(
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
              const Divider(height: 20),
              setting,
            ],
            if (host case final host?) ...[
              if (host.lastSaved case final saved?) Text(saved),
              if (host.speech?.status case final status?)
                Semantics(liveRegion: true, child: Text(status)),
              for (final text in host.speech?.liveText ?? const <String>[])
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 112),
                  child: SingleChildScrollView(
                    primary: false,
                    reverse: true,
                    child: Text(text),
                  ),
                ),
              if (host.selectionError case final error?) _CaptureError(error),
            ] else
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Automatically start capture'),
                subtitle: const Text(
                  'Starts recording when AGP verifies you joined a meeting.',
                ),
                value: controller.autoStart,
                onChanged: controller.savingPreference
                    ? null
                    : controller.setAutoStart,
              ),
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
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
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
      final host = widget.host;
      return AlertDialog(
        title: const Text('Audio routes'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _windows
                      ? 'Choose the default microphone, the system audio of the default output device, or both. Capture uses only the routes you save.'
                      : 'Choose a microphone, an app playback stream, or both. Capture uses only the routes you save.',
                ),
                if (host.needsReselection)
                  const _CaptureError(
                    'A saved route is unavailable. Review both choices before saving.',
                  ),
                if (_error case final error?) _CaptureError(error),
                for (final kind in CaptureTargetKind.values) ...[
                  const SizedBox(height: 16),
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
              child: LinearProgressIndicator(),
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
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, index) => switch (rows[index]) {
              String id => ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Recording'),
                subtitle: SelectableText(id),
              ),
              RecoveryEntry entry => _segmentTile(context, entry),
              RecoveryTrack track => _gapTile(track),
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

  Widget _gapTile(RecoveryTrack track) {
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
      title: Text('${_trackLabel(track.trackId)} interruption'),
      subtitle: Text(
        '$reason Audio is unavailable from frame ${gap.beforeFrame}. '
        'The length of the gap is unknown.',
      ),
    );
  }

  Widget _segmentTile(BuildContext context, RecoveryEntry entry) {
    final spec = entry.spec;
    final frames = entry.frames ?? 0;
    final status = switch (entry.state) {
      RecoveryState.ready => 'Ready',
      RecoveryState.recovered => 'Recovered',
      RecoveryState.interrupted => 'Interrupted • no finalized WAV',
      RecoveryState.missing => 'Missing',
      RecoveryState.corrupt => 'Corrupt',
    };
    final path = p.join(widget.host.mediaRoot.path, spec.relativePath);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${_trackLabel(spec.trackId)} · ${spec.segmentId}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$status${entry.isPlayable ? ' • ${spec.format.channels == 1 ? 'mono' : 'stereo'}'
                      ' • ${(frames / spec.format.sampleRate).toStringAsFixed(2)} s' : ''}',
          ),
          Text(
            entry.isPlayable
                ? 'Track frames ${spec.startFrame}–${spec.startFrame + frames - 1}'
                : 'From frame ${spec.startFrame}',
          ),
          SelectableText(entry.isPlayable ? path : spec.relativePath),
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
              icon: const Icon(Icons.copy),
            )
          : null,
    );
  }
}
