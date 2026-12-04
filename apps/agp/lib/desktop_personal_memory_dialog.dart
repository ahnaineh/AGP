import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_personal_memory.dart';
import 'desktop_settings_form.dart';
import 'ui/theme/agp_theme_tokens.dart';

/// Shows the personal memory entries an answer relied on.
Future<void> showPersonalReplyEvidence(
  BuildContext context,
  DesktopPersonalMemory memory,
  List<PersonalEvidence> evidence,
) {
  final entries = [
    for (final ref in evidence)
      if (memory.entry(ref.id) case final entry?)
        if (personalFingerprint(entry.toItem()) == ref.fingerprint) entry,
  ];
  final dates = MaterialLocalizations.of(context);
  return openSettingsDetail<void>(
    context: context,
    builder: (context) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      return SettingsForm(
        showPageTitle: true,
        scrollable: true,
        title: const Text('From personal memory'),
        content: SizedBox(
          width: 485,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (entries.length < evidence.length)
                Padding(
                  padding: EdgeInsets.only(bottom: tokens.spaceMd),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.warningSoft,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(
                        color: tokens.warning.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_outlined,
                            size: 16,
                            color: tokens.warning,
                          ),
                          SizedBox(width: tokens.spaceSm),
                          Expanded(
                            child: Text(
                              'Some cited entries were edited, forgotten, or are unavailable.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              for (final entry in entries)
                Padding(
                  padding: EdgeInsets.only(bottom: tokens.spaceSm + 2),
                  child: DecoratedBox(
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
                          SelectableText(
                            entry.statement,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.textPrimary,
                            ),
                          ),
                          SizedBox(height: tokens.spaceXs + 2),
                          Text(
                            [
                              entry.topic ?? 'General',
                              dates.formatMediumDate(
                                entry.recordedAt.toLocal(),
                              ),
                              if (entry.edited) 'edited',
                              if (!entry.current) 'replaced since',
                            ].join(' · '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}

/// "Learn from chat automatically": background learning on/off, its status,
/// and Retry after a failure. The choice is kept across restarts.
class PersonalMemoryLearningTile extends StatelessWidget {
  const PersonalMemoryLearningTile(this.controller, {super.key});
  final DesktopController controller;

  @override
  Widget build(BuildContext context) {
    final learner = controller.personalMemoryLearner;
    return ListenableBuilder(
      listenable: learner,
      builder: (context, _) {
        final theme = Theme.of(context);
        final tokens = AgpThemeTokens.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Learn from chat automatically',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
              subtitle: Text(
                learner.status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: learner.error != null
                      ? tokens.warning
                      : tokens.textSecondary,
                ),
              ),
              value: learner.enabled,
              onChanged: learner.setEnabled,
            ),
            if (learner.error != null && learner.active)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: learner.running ? null : learner.retry,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry now'),
                ),
              ),
          ],
        );
      },
    );
  }
}
