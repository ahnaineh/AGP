import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_capture.dart';
import 'desktop_capture_host.dart';

/// In-app manual controls and the automatic-capture preference. Provides the
/// same offer actions if a Linux compositor does not surface the overlay.
final class DesktopCapturePanel extends StatelessWidget {
  const DesktopCapturePanel({super.key, required this.controller, this.host});

  final DesktopCaptureController controller;
  final DesktopCaptureHost? host;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, host]),
    builder: (context, _) {
      final theme = Theme.of(context);
      final offer = controller.offer;
      final state = controller.state;
      final status = switch (state) {
        DesktopCaptureState.idle =>
          offer == null ? 'Meeting capture' : 'Capture this meeting?',
        DesktopCaptureState.starting => 'Starting capture…',
        DesktopCaptureState.recording => 'Recording meeting',
        DesktopCaptureState.stopping => 'Stopping capture…',
      };

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  state == DesktopCaptureState.recording
                      ? Icons.fiber_manual_record
                      : Icons.mic_none,
                  color: state == DesktopCaptureState.recording
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
                Semantics(liveRegion: true, child: Text(status)),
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
                  OutlinedButton(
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
            if (offer != null)
              Text(
                offer.verifiedJoined
                    ? 'Meeting joined in ${offer.application}.'
                    : '${offer.application} may be in a meeting.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            if (host case final host?) ...[
              Text(
                _routeSummary(host),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
              if (host.lastSaved case final saved?) Text(saved),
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
  if (!host.hasProbed) return 'Checking PipeWire audio routes…';
  if (!host.audioAvailable) return 'PipeWire audio routes are unavailable.';
  if (host.needsReselection) {
    return 'A saved audio route is unavailable. Review Audio routes.';
  }
  if (!host.hasSelection) return 'Select audio routes to enable capture.';
  return host.selectedTargets
      .map((target) => '${_routeName(target.kind)} · ${target.label}')
      .join('  •  ');
}

String _routeName(CaptureTargetKind kind) => switch (kind) {
  CaptureTargetKind.microphone => 'Microphone',
  CaptureTargetKind.playbackStream => 'App playback',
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
                const Text(
                  'Choose a microphone, an app playback stream, or both. Capture uses only the routes you save.',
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
                                    ' · #${target.nodeSerial}',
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
      child: FutureBuilder<List<RecoveryEntry>>(
        future: _entries,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const _CaptureError(
              'Could not inspect the local media library.',
            );
          }
          if (!snapshot.hasData) {
            return const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            );
          }
          final entries = snapshot.data!;
          if (entries.isEmpty) {
            return const Text('No recordings in this workspace yet.');
          }
          return ListView.separated(
            shrinkWrap: true,
            itemCount: entries.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final spec = entry.spec;
              final kind = CaptureTargetKind.values
                  .where((kind) => kind.name == spec.trackId)
                  .firstOrNull;
              final ready =
                  entry.state == RecoveryState.ready ||
                  entry.state == RecoveryState.recovered;
              final status = switch (entry.state) {
                RecoveryState.ready => 'Ready',
                RecoveryState.recovered => 'Recovered',
                RecoveryState.interrupted => 'Interrupted • no finalized WAV',
                RecoveryState.missing => 'Missing',
                RecoveryState.corrupt => 'Corrupt',
              };
              final path = p.join(
                widget.host.mediaRoot.path,
                spec.relativePath,
              );
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(kind == null ? spec.trackId : _routeName(kind)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$status${ready ? ' • ${spec.format.channels == 1 ? 'mono' : 'stereo'}'
                                ' • ${((entry.frames ?? 0) / spec.format.sampleRate).toStringAsFixed(2)} s' : ''}',
                    ),
                    SelectableText(ready ? path : spec.sessionId),
                  ],
                ),
                trailing: ready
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
}
