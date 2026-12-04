import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_synthesis.dart';
import 'ui/settings/settings_kit.dart';
import 'ui/theme/agp_theme_tokens.dart';

class SynthesisSettingsPanel extends StatelessWidget {
  const SynthesisSettingsPanel(this.controller, {super.key});
  final DesktopController controller;

  static const ValueKey<String> toggleKey = ValueKey<String>(
    'background-synthesis-toggle',
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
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
      final statusColor = running
          ? tokens.info
          : controller.backgroundSynthesisPaused
          ? tokens.warning
          : enabled
          ? tokens.success
          : tokens.textSecondary;
      final compact = ButtonStyle(
        visualDensity: VisualDensity.compact,
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRow(
            label: 'Background synthesis',
            helper: config == null
                ? 'Connect a provider to turn this on.'
                : '$status · sends finished meetings to ${config.routeLabel}',
            helperColor: config == null ? null : statusColor,
            control: Wrap(
              spacing: 6,
              children: [
                if (controller.backgroundSynthesisPaused)
                  TextButton(
                    style: compact,
                    onPressed: controller.changingProvider
                        ? null
                        : controller.retryBackgroundSynthesis,
                    child: const Text('Resume'),
                  ),
                if (enabled)
                  OutlinedButton(
                    key: toggleKey,
                    style: compact.copyWith(
                      foregroundColor: WidgetStatePropertyAll(tokens.danger),
                    ),
                    onPressed: controller.pauseBackgroundSynthesis,
                    child: const Text('Turn off'),
                  )
                else
                  FilledButton(
                    key: toggleKey,
                    style: compact,
                    onPressed:
                        config == null || running || controller.changingProvider
                        ? null
                        : () => controller.enableBackgroundSynthesis(),
                    child: const Text('Turn on'),
                  ),
              ],
            ),
          ),
          if (controller.backgroundSynthesisError case final error?)
            SettingsNotice(error),
          SettingsLearnMore(
            title: 'What background synthesis sends',
            paragraphs: [
              if (config != null)
                'Enable to automatically synthesize eligible queued and future '
                    'transcripts in this workspace. Duo may send finalized meeting '
                    'evidence and existing accounts to ${config.routeLabel}. Each request may incur charges.',
              'For each set of finalized meeting evidence, Duo can send one '
                  'full-meeting request or up to ${SynthesisWindowPlan.maxWindows} '
                  'window requests plus one reconciliation request. Reconciliation '
                  'sends timeline notes and selected original passages. Each request '
                  'is capped at ${desktopSynthesisLimits.maxOutputTokens} output tokens '
                  'and ${desktopSynthesisLimits.timeout.inSeconds} seconds.',
              'Charges depend on your provider and model. New evidence can start '
                  'another pass, and there is no session spending cap. A request already '
                  'sent may still incur a charge after pausing. Duo attempts each stage '
                  'at most once automatically. An attempt without a saved result '
                  'requires a manual retry from Meeting account.',
              'Permission for the assigned route carries over when you reopen Duo. '
                  'Synthesis waits for the same authorized credential and route. '
                  'Meeting account shows pending requests and work that needs a retry.',
            ],
          ),
        ],
      );
    },
  );
}
