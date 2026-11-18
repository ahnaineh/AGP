import 'package:flutter/material.dart';

import 'desktop_capture.dart';

/// In-app manual controls and the automatic-capture preference. Provides the
/// same offer actions if a Linux compositor does not surface the overlay.
final class DesktopCapturePanel extends StatelessWidget {
  const DesktopCapturePanel({super.key, required this.controller});

  final DesktopCaptureController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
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
                    onPressed: () => controller.acceptOffer(offer.occurrenceId),
                    child: const Text('Start capture'),
                  ),
                  TextButton(
                    onPressed: () =>
                        controller.dismissOffer(offer.occurrenceId),
                    child: const Text('Dismiss'),
                  ),
                ] else if (controller.canStart)
                  OutlinedButton(
                    onPressed: controller.startManual,
                    child: const Text('Start meeting'),
                  )
                else if (controller.canStop)
                  FilledButton(
                    onPressed: controller.stop,
                    child: const Text('Stop capture'),
                  ),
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
            if (controller.preferenceError case final error?)
              _CaptureError(error),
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
