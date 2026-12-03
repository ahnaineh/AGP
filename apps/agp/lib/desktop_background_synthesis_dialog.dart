import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_settings_form.dart';
import 'desktop_synthesis.dart';
import 'ui/theme/agp_theme_tokens.dart';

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
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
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
      final (Color badgeBg, Color badgeFg) = running
          ? (tokens.infoSoft, tokens.info)
          : controller.backgroundSynthesisPaused
          ? (tokens.warningSoft, tokens.warning)
          : enabled
          ? (tokens.successSoft, tokens.success)
          : (tokens.surfaceSubtle, tokens.textSecondary);
      return SettingsForm(
        title: const Text('Background synthesis'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      border: Border.all(color: badgeFg.withValues(alpha: 0.3)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: tokens.spaceMd,
                        vertical: tokens.spaceXs + 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: badgeFg,
                            ),
                          ),
                          SizedBox(width: tokens.spaceSm),
                          Flexible(
                            child: Text(
                              status,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: badgeFg,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: tokens.spaceMd),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surfaceSubtle,
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          config == null
                              ? 'Connect a provider to enable background synthesis.'
                              : 'Enable to automatically synthesize eligible queued and future '
                                    'transcripts in this workspace. AGP may send finalized meeting '
                                    'evidence and existing accounts to ${config.routeLabel}. Each request may incur charges.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        SizedBox(height: tokens.spaceMd),
                        Text(
                          'For each set of finalized meeting evidence, AGP can send one '
                          'full-meeting request or up to ${SynthesisWindowPlan.maxWindows} '
                          'window requests plus one reconciliation request. Reconciliation '
                          'sends timeline notes and selected original passages. Each request '
                          'is capped at ${desktopSynthesisLimits.maxOutputTokens} output tokens '
                          'and ${desktopSynthesisLimits.timeout.inSeconds} seconds.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        SizedBox(height: tokens.spaceMd),
                        Text(
                          'Charges depend on your provider and model. New evidence can start '
                          'another pass, and there is no session spending cap. A request already '
                          'sent may still incur a charge after pausing. AGP attempts each stage '
                          'at most once automatically. An attempt without a saved result '
                          'requires a manual retry from Meeting account.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        SizedBox(height: tokens.spaceMd),
                        Text(
                          'Permission for the assigned route carries over when you reopen AGP. '
                          'Synthesis waits for the same authorized credential and route. '
                          'Meeting account shows pending requests and work that needs a retry.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (controller.backgroundSynthesisError case final error?) ...[
                  SizedBox(height: tokens.spaceMd),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.dangerSoft,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(
                        color: tokens.danger.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 16,
                            color: tokens.danger,
                          ),
                          SizedBox(width: tokens.spaceSm),
                          Expanded(
                            child: Text(
                              error,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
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
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: AgpThemeTokens.contrastingForeground(
                  tokens.danger,
                ),
              ),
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
