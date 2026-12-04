import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:crypto/crypto.dart';

import 'desktop_integrations.dart';
import 'iana_time_zones.dart';

/// What the chat's integration tools need from the workspace integrations.
/// [DesktopIntegrationsForAgent] is the real one; tests pass a fake.
abstract interface class AgentIntegrations {
  /// The workspace's own grants (not an extension's).
  List<IntegrationDestination> grants();
  Future<List<IntegrationSource>> readCalendar({
    required DateTime from,
    required DateTime until,
    int limit,
  });
  Future<List<IntegrationSource>> readSlack({
    required String channel,
    int limit,
  });

  /// Binds [action] to the grant and account connected now, before the
  /// user reviews it. Sending later goes to that account, or fails if the
  /// grant changed meanwhile. [operationId] makes a retry idempotent.
  BoundIntegrationAction bind(String operationId, IntegrationAction action);
}

/// An integration write tied to the account it was reviewed for.
class BoundIntegrationAction {
  const BoundIntegrationAction({required this.account, required this.send});

  /// The connected account, shown on the approval card.
  final String account;

  /// Runs once the user approved (or chose Auto-accept).
  final Future<IntegrationReceipt> Function() send;
}

/// [AgentIntegrations] over the workspace [DesktopIntegrations]: the same
/// grants, receipts and idempotency as the Heads Up buttons.
class DesktopIntegrationsForAgent implements AgentIntegrations {
  DesktopIntegrationsForAgent(this._host);
  final DesktopIntegrations _host;

  @override
  List<IntegrationDestination> grants() => _host.grants();

  @override
  Future<List<IntegrationSource>> readCalendar({
    required DateTime from,
    required DateTime until,
    int limit = 10,
  }) => _host.readCalendar(from: from, until: until, limit: limit);

  @override
  Future<List<IntegrationSource>> readSlack({
    required String channel,
    int limit = 5,
  }) => _host.readSlack(channel: channel, limit: limit);

  @override
  BoundIntegrationAction bind(String operationId, IntegrationAction action) {
    // Drafted before review, like the Heads Up review, so approve() rejects
    // a grant that was disconnected or reconnected under another account.
    final draft = _host.draft(operationId: operationId, action: action);
    return BoundIntegrationAction(
      account: draft.account,
      // The chat's approval card (or the Auto-accept setting) is the
      // explicit confirmation of this exact draft.
      send: () => _host.execute(_host.approve(draft)),
    );
  }
}

const _string = {'type': 'string'};

/// Chat tools for the connected integrations. A tool is offered only while
/// its permission is granted; writes go through the agent-action approval.
/// [runId] scopes operation IDs so a retried turn reuses its receipts.
List<HostTool> integrationAgentTools(
  AgentIntegrations integrations, {
  required String runId,
  String Function() timeZone = systemTimeZone,
  DateTime Function() clock = DateTime.now,
}) {
  final granted = integrations.grants();
  bool has(IntegrationOperation op) => granted.any((d) => d.operation == op);
  List<String> channels(IntegrationOperation op) => [
    for (final d in granted)
      if (d.operation == op) d.target,
  ];
  // Hashes the validated action, not the raw JSON, so the same call with
  // its arguments in another order reuses the same durable claim.
  String operationId(String tool, IntegrationAction action) {
    final canonical = switch (action) {
      CalendarEventAction e => [
        e.title,
        e.start,
        e.end,
        e.timezone,
        e.attendees,
      ],
      SlackMessageAction m => [m.target, m.text],
    };
    final digest = sha256
        .convert(utf8.encode(jsonEncode([tool, canonical])))
        .toString()
        .substring(0, 24);
    return 'agent:$runId:$tool:$digest';
  }

  // One binding per tool call: describeAction makes it before review and
  // call sends it after. Both get the same input map.
  final bindings = Expando<BoundIntegrationAction>();
  BoundIntegrationAction bound(
    String tool,
    IntegrationAction action,
    Map<String, dynamic> input,
  ) {
    try {
      return bindings[input] ??= integrations.bind(
        operationId(tool, action),
        action,
      );
    } on IntegrationFailure catch (e) {
      throw HostToolException('integration_failed', e.message);
    }
  }

  Object? sent(IntegrationReceipt receipt, String what) {
    final result = {
      'status': receipt.outcome == IntegrationOutcome.sent
          ? 'done'
          : 'uncertain',
      if (receipt.outcome == IntegrationOutcome.uncertain)
        'message':
            'The provider did not confirm $what. Ask the user to check before '
            'trying again.',
      'link': ?receipt.sourceUrl?.toString(),
    };
    // The chat shows "Not confirmed" rather than "Done".
    return receipt.outcome == IntegrationOutcome.sent
        ? result
        : UncertainActionResult(
            result,
            'The provider did not confirm $what. Check before trying again.',
          );
  }

  Map<String, Object?> source(IntegrationSource s) => {
    'id': s.id,
    'time': ?s.time,
    'text': s.text,
    'link': s.url.toString(),
  };

  CalendarEventAction event(Map<String, dynamic> input) {
    String text(String key) => switch (input[key]) {
      final String v when v.trim().isNotEmpty => v.trim(),
      _ => throw ArgumentError('$key is required.'),
    };
    try {
      return CalendarEventAction(
        title: text('title'),
        start: text('start'),
        end: text('end'),
        timezone: switch (input['timezone']) {
          final String zone when zone.trim().isNotEmpty => zone.trim(),
          _ => timeZone(),
        },
        // Sorted so the operation ID and the stored fingerprint agree
        // when the model repeats a call with attendees in another order.
        attendees: [
          for (final a in (input['attendees'] as List?) ?? const [])
            '$a'.trim(),
        ]..sort(),
      );
    } on IntegrationFailure catch (e) {
      throw ArgumentError(e.message);
    }
  }

  SlackMessageAction message(Map<String, dynamic> input) {
    try {
      return SlackMessageAction(
        target: '${input['channel'] ?? ''}'.trim(),
        text: '${input['text'] ?? ''}',
      );
    } on IntegrationFailure catch (e) {
      throw ArgumentError(e.message);
    }
  }

  Future<Object?> guarded(Future<Object?> Function() run) async {
    try {
      return await run();
    } on IntegrationFailure catch (e) {
      throw HostToolException('integration_failed', e.message);
    }
  }

  final readChannels = channels(IntegrationOperation.slackRead);
  final postChannels = channels(IntegrationOperation.slackPost);
  return [
    if (has(IntegrationOperation.calendarRead))
      HostTool(
        name: 'calendar_list_events',
        description:
            "List events on the user's Google Calendar (primary). from/until "
            'are ISO dates or times; default is the next 7 days. Each event '
            'has a link.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'from': _string,
            'until': _string,
            'limit': {'type': 'integer', 'minimum': 1, 'maximum': 25},
          },
        },
        call: (input) => guarded(() async {
          DateTime? at(String key) => switch (input[key]) {
            final String v when v.trim().isNotEmpty =>
              DateTime.tryParse(v.trim()) ??
                  (throw ArgumentError('$key must be an ISO date.')),
            _ => null,
          };
          final from = at('from') ?? clock();
          final until = at('until') ?? from.add(const Duration(days: 7));
          final events = await integrations.readCalendar(
            from: from,
            until: until,
            limit: (input['limit'] as int?) ?? 10,
          );
          return {
            'events': [for (final e in events) source(e)],
            if (events.isEmpty) 'note': 'No events in that range.',
          };
        }),
      ),
    if (has(IntegrationOperation.calendarCreate))
      HostTool(
        name: 'calendar_create_event',
        description:
            "Create an event on the user's Google Calendar (primary). start "
            'and end are local times with an offset, like '
            '2026-12-05T15:00:00+02:00. timezone is IANA (default: the '
            "user's). attendees are email addresses and get invitations.",
        inputSchema: {
          'type': 'object',
          'properties': {
            'title': _string,
            'start': _string,
            'end': _string,
            'timezone': _string,
            'attendees': {'type': 'array', 'items': _string},
          },
          'required': ['title', 'start', 'end'],
        },
        mutatesHostState: true,
        describeAction: (input) {
          final e = event(input);
          final account = bound('calendar_create_event', e, input).account;
          return AgentAction(
            tool: 'calendar_create_event',
            title: e.attendees.isEmpty
                ? 'Create a calendar event'
                : 'Create a calendar event and send invitations',
            details: [
              ('Event', e.title),
              ('Starts', e.start),
              ('Ends', e.end),
              ('Time zone', e.timezone),
              if (e.attendees.isNotEmpty) ('Invite', e.attendees.join(', ')),
              ('Account', account),
            ],
          );
        },
        call: (input) => guarded(() async {
          final action = event(input);
          return sent(
            await bound('calendar_create_event', action, input).send(),
            'the event',
          );
        }),
      ),
    if (readChannels.isNotEmpty)
      HostTool(
        name: 'slack_read_channel',
        description:
            'Read the latest messages of a Slack channel the user allowed. '
            'channel is one of: ${readChannels.join(', ')}. Each message has '
            'a link.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'channel': {'enum': readChannels},
            'limit': {'type': 'integer', 'minimum': 1, 'maximum': 10},
          },
          'required': ['channel'],
        },
        call: (input) => guarded(() async {
          final channel = '${input['channel'] ?? ''}';
          if (!readChannels.contains(channel)) {
            throw ArgumentError(
              'channel must be one of ${readChannels.join(', ')}.',
            );
          }
          final messages = await integrations.readSlack(
            channel: channel,
            limit: (input['limit'] as int?) ?? 5,
          );
          return {
            'messages': [for (final m in messages) source(m)],
            if (messages.isEmpty) 'note': 'No recent messages.',
          };
        }),
      ),
    if (postChannels.isNotEmpty)
      HostTool(
        name: 'slack_post_message',
        description:
            'Post a plain-text message to a Slack channel the user allowed. '
            'channel is one of: ${postChannels.join(', ')}.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'channel': {'enum': postChannels},
            'text': _string,
          },
          'required': ['channel', 'text'],
        },
        mutatesHostState: true,
        describeAction: (input) {
          final m = message(input);
          if (!postChannels.contains(m.target)) {
            throw ArgumentError(
              'channel must be one of ${postChannels.join(', ')}.',
            );
          }
          final account = bound('slack_post_message', m, input).account;
          return AgentAction(
            tool: 'slack_post_message',
            title: 'Post a Slack message',
            details: [
              ('Channel', m.target),
              ('Message', m.text),
              ('Account', account),
            ],
          );
        },
        call: (input) => guarded(() async {
          final action = message(input);
          return sent(
            await bound('slack_post_message', action, input).send(),
            'the message',
          );
        }),
      ),
  ];
}
