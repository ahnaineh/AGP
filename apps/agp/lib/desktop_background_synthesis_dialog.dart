import 'desktop_provider_profiles.dart';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_settings_form.dart';

import 'desktop_controller.dart';
import 'desktop_synthesis.dart';

Future<void> showBackgroundSynthesisSettings(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => SynthesisSettingsPanel(controller),
);

class SynthesisSettingsPanel extends StatelessWidget {
  const SynthesisSettingsPanel(this.controller, {super.key});
  final DesktopController controller;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final config = controller.providerForRole(ProviderRole.memory);
      final enabled = controller.backgroundSynthesisEnabled;
      final running = controller.backgroundSynthesisRunning;
      final status = enabled
          ? (running
                ? 'Running'
                : controller.backgroundSynthesisPaused
                ? 'On · paused after an error'
                : controller.backgroundSynthesisWaiting
                ? 'On · waiting for the authorized connection'
                : 'On · waiting for eligible transcripts')
          : (running ? 'Pausing' : 'Off');
      return SettingsForm(
        title: const Text('Background synthesis'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(status, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                Text(
                  config == null
                      ? 'Connect a provider to enable background synthesis.'
                      : 'Enable to automatically synthesize eligible queued and future '
                            'transcripts in this workspace. Yari may send finalized meeting '
                            'evidence and existing accounts to ${config.routeLabel}. Each request may incur charges.',
                ),
                const SizedBox(height: 12),
                Text(
                  'For each set of finalized meeting evidence, Yari can send one '
                  'full-meeting request or up to ${SynthesisWindowPlan.maxWindows} '
                  'window requests plus one reconciliation request. Reconciliation '
                  'sends timeline notes and selected original passages. Each request '
                  'is capped at ${desktopSynthesisLimits.maxOutputTokens} output tokens '
                  'and ${desktopSynthesisLimits.timeout.inSeconds} seconds.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Charges depend on your provider and model. New evidence can start '
                  'another pass, and there is no session spending cap. A request already '
                  'sent may still incur a charge after pausing. Yari attempts each stage '
                  'at most once automatically. An attempt without a saved result '
                  'requires a manual retry from Meeting account.',
                ),
                const SizedBox(height: 12),
                const Text(
                  'Permission for the assigned route carries over when you reopen Yari. '
                  'Synthesis waits for the same authorized credential and route. '
                  'Meeting account shows pending requests and work that needs a retry.',
                ),
                if (controller.backgroundSynthesisError case final error?) ...[
                  const SizedBox(height: 12),
                  Text(error),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (!SettingsSurface.contains(context))
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          if (controller.backgroundSynthesisPaused)
            TextButton(
              onPressed: controller.changingProvider
                  ? null
                  : controller.retryBackgroundSynthesis,
              child: const Text('Resume authorized route'),
            ),
          if (enabled)
            FilledButton(
              onPressed: controller.pauseBackgroundSynthesis,
              child: const Text('Turn off background synthesis'),
            )
          else
            FilledButton(
              onPressed:
                  config == null || running || controller.changingProvider
                  ? null
                  : () => controller.enableBackgroundSynthesis(),
              child: const Text('Enable background synthesis'),
            ),
        ],
      );
    },
  );
}
