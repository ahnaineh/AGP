import 'package:flutter/material.dart';

import 'desktop_integrations.dart';
import 'ui/theme/agp_theme_tokens.dart';

/// Shared explicit approval UI for heads-up cards and chat. Dismissal returns
/// null. The application supplies a stable ID and owns status presentation.
Future<IntegrationReceipt?> reviewAndExecuteIntegrationAction(
  BuildContext context,
  DesktopIntegrations integrations, {
  required String operationId,
  required IntegrationAction action,
  String? extensionId,
  VoidCallback? checkCurrent,
}) async {
  final draft = integrations.draft(
    operationId: operationId,
    action: action,
    extensionId: extensionId,
  );
  final approval = await showDialog<IntegrationApproval>(
    context: context,
    builder: (context) => _IntegrationReview(
      draft: draft,
      integrations: integrations,
      checkCurrent: checkCurrent,
      calendarRetry: integrations.isCalendarRetry(draft),
    ),
  );
  if (approval == null) return null;
  return integrations.execute(approval);
}

class _IntegrationReview extends StatefulWidget {
  const _IntegrationReview({
    required this.draft,
    required this.integrations,
    this.checkCurrent,
    required this.calendarRetry,
  });
  final VoidCallback? checkCurrent;
  final bool calendarRetry;
  final IntegrationDraft draft;
  final DesktopIntegrations integrations;

  @override
  State<_IntegrationReview> createState() => _IntegrationReviewState();
}

class _IntegrationReviewState extends State<_IntegrationReview> {
  String? _error;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final draft = widget.draft;
    final action = draft.action;
    final calendar = action is CalendarEventAction;
    final details = <(String, String)>[
      ('Account', draft.account),
      if (draft.extensionId case final id?) ('Extension', id),
      if (calendar) ...[
        ('Calendar', 'Primary calendar'),
        ('Event', action.title),
        ('Starts', action.start),
        ('Ends', action.end),
        ('Time zone', action.timezone),
        (
          'Invitations',
          action.attendees.isEmpty ? 'None' : action.attendees.join('\n'),
        ),
      ] else if (action is SlackMessageAction) ...[
        ('Channel ID', action.target),
        ('Message', action.text),
      ],
    ];
    return AlertDialog(
      title: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                calendar ? Icons.calendar_month_outlined : Icons.forum_outlined,
                size: 18,
                color: tokens.accent,
              ),
            ),
          ),
          SizedBox(width: tokens.spaceSm + 2),
          Expanded(
            child: Text(
              calendar ? 'Review calendar event' : 'Review Slack message',
            ),
          ),
        ],
      ),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.calendarRetry)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceMd),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.infoSoft,
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    border: Border.all(
                      color: tokens.info.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, size: 16, color: tokens.info),
                        SizedBox(width: tokens.spaceSm),
                        Expanded(
                          child: Text(
                            'Check the event using the original approved details.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.info,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Padding(
                padding: EdgeInsets.all(tokens.spaceMd),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, item) in details.indexed) ...[
                      if (index > 0)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: tokens.spaceSm,
                          ),
                          child: Divider(height: 1, color: tokens.borderSubtle),
                        ),
                      _detail(context, item.$1, item.$2),
                    ],
                  ],
                ),
              ),
            ),
            if (_error case final error?) ...[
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
                      Icon(Icons.error_outline, size: 16, color: tokens.danger),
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
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _error == null
              ? () {
                  try {
                    widget.checkCurrent?.call();
                    final approval = widget.integrations.approve(draft);
                    Navigator.pop(context, approval);
                  } on IntegrationFailure catch (error) {
                    setState(() => _error = error.message);
                  }
                }
              : null,
          child: Text(
            widget.calendarRetry
                ? 'Check event status'
                : calendar
                ? (action.attendees.isEmpty
                      ? 'Create event'
                      : 'Create and invite')
                : 'Post message',
          ),
        ),
      ],
    );
  }

  Widget _detail(BuildContext context, String label, String value) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(color: tokens.textMuted),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }
}
