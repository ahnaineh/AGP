import 'package:flutter/material.dart';

import 'desktop_integrations.dart';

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
    final draft = widget.draft;
    final action = draft.action;
    final calendar = action is CalendarEventAction;
    return AlertDialog(
      title: Text(calendar ? 'Review calendar event' : 'Review Slack message'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _detail('Account', draft.account),
            if (widget.calendarRetry)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'Check the event using the original approved details.',
                ),
              ),
            if (draft.extensionId case final id?) _detail('Extension', id),
            if (calendar) ...[
              _detail('Calendar', 'Primary calendar'),
              _detail('Event', action.title),
              _detail('Starts', action.start),
              _detail('Ends', action.end),
              _detail('Time zone', action.timezone),
              _detail(
                'Invitations',
                action.attendees.isEmpty ? 'None' : action.attendees.join('\n'),
              ),
            ] else if (action is SlackMessageAction) ...[
              _detail('Channel ID', action.target),
              _detail('Message', action.text),
            ],
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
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

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        SelectableText(value),
      ],
    ),
  );
}
