import 'package:flutter/material.dart';

import '../../desktop_agent_actions.dart';
import '../theme/agp_theme_tokens.dart';

/// The writes and sends one chat turn asked for: an approval card while it
/// waits (Ask me), then a one-line receipt.
class AgentActionsForTurn extends StatelessWidget {
  const AgentActionsForTurn({
    super.key,
    required this.actions,
    required this.runId,
    this.meetingTitle,
  });

  final DesktopAgentActions actions;
  final String runId;

  /// The title of a meeting an action changes, by id.
  final String? Function(String meetingId)? meetingTitle;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: actions,
    builder: (context, _) {
      final entries = actions.forRun(runId);
      if (entries.isEmpty) return const SizedBox.shrink();
      final tokens = AgpThemeTokens.of(context);
      return Padding(
        padding: EdgeInsets.only(bottom: tokens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in entries)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceSm),
                child: entry.state == AgentActionState.waiting
                    ? AgentActionCard(
                        entry: entry,
                        meetingTitle: meetingTitle,
                        onApprove: () => actions.approve(entry),
                        onDeny: () => actions.deny(entry),
                      )
                    : AgentActionReceipt(entry: entry),
              ),
          ],
        ),
      );
    },
  );
}

/// What the assistant wants to do, with Approve and Deny.
class AgentActionCard extends StatelessWidget {
  const AgentActionCard({
    super.key,
    required this.entry,
    required this.onApprove,
    required this.onDeny,
    this.meetingTitle,
  });

  final AgentActionEntry entry;
  final VoidCallback onApprove, onDeny;
  final String? Function(String meetingId)? meetingTitle;

  static const approveKey = ValueKey<String>('agent-action-approve');
  static const denyKey = ValueKey<String>('agent-action-deny');

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final action = entry.action;
    final details = [
      if (action.meetingId case final id?)
        ('Meeting', meetingTitle?.call(id) ?? id),
      ...action.details,
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.accent.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(_icon(action.tool), size: 18, color: tokens.accent),
                SizedBox(width: tokens.spaceSm),
                Expanded(
                  child: Text(
                    action.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                Text(
                  'Needs your OK',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
            if (details.isNotEmpty) ...[
              SizedBox(height: tokens.spaceSm),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Padding(
                  padding: EdgeInsets.all(tokens.spaceSm + 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, (label, value)) in details.indexed)
                        Padding(
                          padding: EdgeInsets.only(
                            top: index == 0 ? 0 : tokens.spaceSm,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                              const SizedBox(height: 2),
                              // The whole value stays reviewable: long
                              // messages scroll instead of being cut off.
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: 240,
                                ),
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    value,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            SizedBox(height: tokens.spaceSm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: denyKey,
                  onPressed: onDeny,
                  child: const Text('Deny'),
                ),
                SizedBox(width: tokens.spaceSm),
                FilledButton.icon(
                  key: approveKey,
                  onPressed: onApprove,
                  icon: const Icon(Icons.check, size: 16),
                  label: Text(
                    action.tool == 'agp_web_search' ? 'Search' : 'Approve',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Done: …", "Not confirmed: …", "Denied: …" or "Failed: …" after an
/// action.
class AgentActionReceipt extends StatelessWidget {
  const AgentActionReceipt({super.key, required this.entry});
  final AgentActionEntry entry;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final title = entry.action.title;
    final (icon, color, text) = switch (entry.state) {
      AgentActionState.done => (
        Icons.check_circle_outline,
        tokens.success,
        'Done: $title',
      ),
      AgentActionState.uncertain => (
        Icons.help_outline,
        tokens.warning,
        'Not confirmed: $title${entry.error == null ? '' : ' — ${entry.error}'}',
      ),
      AgentActionState.denied => (
        Icons.block,
        tokens.textMuted,
        'Denied: $title',
      ),
      AgentActionState.failed => (
        Icons.error_outline,
        tokens.danger,
        'Failed: $title${entry.error == null ? '' : ' — ${entry.error}'}',
      ),
      _ => (Icons.more_horiz, tokens.textMuted, 'Working: $title'),
    };
    final summary = entry.action.details.isEmpty
        ? null
        : entry.action.details.first.$2;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: text,
                  style: TextStyle(color: color),
                ),
                if (summary != null && entry.state == AgentActionState.done)
                  TextSpan(
                    text:
                        ' · ${summary.length > 80 ? '${summary.substring(0, 80)}…' : summary}',
                    style: TextStyle(color: tokens.textMuted),
                  ),
              ],
            ),
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

IconData _icon(String tool) => switch (tool) {
  'agp_note_add' || 'agp_note_revise' => Icons.edit_note,
  'agp_personal_save' || 'agp_personal_forget' => Icons.person_outline,
  'calendar_create_event' => Icons.calendar_month_outlined,
  'slack_post_message' => Icons.forum_outlined,
  'agp_web_search' => Icons.travel_explore,
  _ => Icons.extension_outlined,
};
