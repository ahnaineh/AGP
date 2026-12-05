import 'package:flutter/material.dart';

import '../../desktop_agent_actions.dart';
import '../../desktop_heads_up.dart';
import '../../desktop_integration_review.dart';
import '../../desktop_integrations.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';
import 'heads_up_card.dart';

/// The card actions shared by every Heads Up list: Mark done, Snooze,
/// Remind me and the Slack follow-up. Pass the result's fields straight to
/// [HeadsUpItemCard].
typedef HeadsUpFollowUpActions = ({
  HeadsUpItemState state,
  VoidCallback onToggleDone,
  ValueChanged<DateTime> onSnooze,
  ValueChanged<DateTime> onRemind,
  VoidCallback? onSlackDraft,
});

HeadsUpFollowUpActions headsUpFollowUpActions(
  BuildContext context, {
  required DesktopHeadsUp detector,
  required HeadsUpItem item,
  DesktopIntegrations? integrations,
  DesktopAgentActions? agentActions,
}) {
  final state = detector.itemState(item);
  void save(VoidCallback change) {
    try {
      change();
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not save the heads-up change.')),
      );
    }
  }

  return (
    state: state,
    onToggleDone: () => save(() => detector.markDone(item, !state.done)),
    onSnooze: (at) => save(() => detector.snooze(item, at)),
    onRemind: (at) => save(() => detector.remindAt(item, at)),
    // Offered only once a Slack channel allows posting.
    onSlackDraft: headsUpSlackChannels(integrations).isEmpty
        ? null
        : () => showHeadsUpSlackFollowUp(
            context,
            detector: detector,
            item: item,
            integrations: integrations!,
            autoAccept: agentActions?.mode == AgentActionMode.auto,
          ),
  );
}

/// The Slack channels the user allowed Duo to post to.
List<String> headsUpSlackChannels(DesktopIntegrations? integrations) {
  try {
    return [
      for (final grant
          in integrations?.grants() ?? const <IntegrationDestination>[])
        if (grant.operation == IntegrationOperation.slackPost) grant.target,
    ];
  } catch (_) {
    return const [];
  }
}

/// Duo drafts a Slack message about [item]; the user edits it and picks a
/// channel. With "Ask me" the existing review dialog approves the exact
/// message; with Auto-accept "Send" posts it at once. Nothing is sent
/// before one of those.
Future<IntegrationReceipt?> showHeadsUpSlackFollowUp(
  BuildContext context, {
  required DesktopHeadsUp detector,
  required HeadsUpItem item,
  required DesktopIntegrations integrations,
  bool autoAccept = false,
  @visibleForTesting Future<String>? draft,
  @visibleForTesting
  Future<IntegrationReceipt?> Function(SlackMessageAction action)? send,
}) async {
  final channels = headsUpSlackChannels(integrations);
  final remembered = detector.slackChannel;
  final result = await showDialog<(String, String)>(
    context: context,
    builder: (context) => _SlackDraftDialog(
      draft: draft ?? detector.draftSlackFollowUp(item),
      channel: channels.isEmpty || channels.contains(remembered)
          ? remembered
          : channels.first,
      autoAccept: autoAccept,
    ),
  );
  if (result == null || !context.mounted) return null;
  final (channel, text) = result;
  try {
    detector.setSlackChannel(channel);
    final action = SlackMessageAction(target: channel, text: text);
    final operationId =
        'heads-up/${item.id}/slack/${DateTime.now().microsecondsSinceEpoch}';
    final receipt = send != null
        ? await send(action)
        : autoAccept
        ? await integrations.execute(
            integrations.approve(
              integrations.draft(operationId: operationId, action: action),
            ),
          )
        : await reviewAndExecuteIntegrationAction(
            context,
            integrations,
            operationId: operationId,
            action: action,
          );
    if (receipt != null && context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('Sent to Slack.')));
    }
    return receipt;
  } on Object catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            error is IntegrationFailure
                ? error.message
                : 'Could not send the Slack message.',
          ),
        ),
      );
    }
    return null;
  }
}

class _SlackDraftDialog extends StatefulWidget {
  const _SlackDraftDialog({
    required this.draft,
    required this.channel,
    required this.autoAccept,
  });

  final Future<String> draft;
  final String channel;
  final bool autoAccept;

  @override
  State<_SlackDraftDialog> createState() => _SlackDraftDialogState();
}

class _SlackDraftDialogState extends State<_SlackDraftDialog> {
  late final _channel = TextEditingController(text: widget.channel);
  final _text = TextEditingController();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    widget.draft
        .then((text) => _text.text = text)
        .catchError((Object _) => '')
        .whenComplete(() {
          if (mounted) setState(() => _loading = false);
        });
    _channel.addListener(() => setState(() {}));
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _channel.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final ready =
        !_loading &&
        _channel.text.trim().isNotEmpty &&
        _text.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Text('Slack follow-up'),
      content: SizedBox(
        width: 440,
        child: _loading
            ? Row(
                children: [
                  DuoMark(
                    size: 40,
                    pose: DuoPose.searching,
                    animate: !MediaQuery.disableAnimationsOf(context),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Duo is drafting the message…',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('heads-up-slack-channel'),
                    controller: _channel,
                    decoration: const InputDecoration(
                      labelText: 'Channel ID',
                      hintText: 'C0123456789',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('heads-up-slack-text'),
                    controller: _text,
                    minLines: 3,
                    maxLines: 8,
                    maxLength: 1500,
                    decoration: const InputDecoration(
                      labelText: 'Message',
                      isDense: true,
                    ),
                  ),
                  Text(
                    widget.autoAccept
                        ? 'Auto-accept is on, so Send posts it right away.'
                        : 'You review the exact message before it is sent.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ready
              ? () =>
                    Navigator.of(context)
                        .pop((_channel.text.trim(), _text.text.trim()))
              : null,
          child: Text(widget.autoAccept ? 'Send' : 'Review'),
        ),
      ],
    );
  }
}
