import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/agent_integration_tools.dart';
import 'package:agp/desktop_agent_actions.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_integrations.dart';
import 'package:agp/desktop_mcp.dart';
import 'package:agp/ui/chat/agent_action_card.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;
import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

Future<void> _until(bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > const Duration(seconds: 20)) {
      fail('Timed out waiting.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Tool names offered in an OpenAI Responses request body.
List<String> _offered(http.Request request) => [
  for (final t
      in (jsonDecode(request.body) as Map)['tools'] as List? ?? const [])
    (t as Map)['name'] as String,
];

class _FakeIntegrations implements AgentIntegrations {
  _FakeIntegrations(this.granted);
  final List<IntegrationDestination> granted;
  final sent = <(String, IntegrationAction)>[];
  var outcome = IntegrationOutcome.sent;

  @override
  List<IntegrationDestination> grants() => granted;

  @override
  Future<List<IntegrationSource>> readCalendar({
    required DateTime from,
    required DateTime until,
    int limit = 10,
  }) async => [
    IntegrationSource(
      id: 'e1',
      text: 'Design review',
      time: '2026-12-05T10:00:00Z',
      url: Uri.parse('https://calendar.google.com/calendar/event?eid=abc'),
    ),
  ];

  @override
  Future<List<IntegrationSource>> readSlack({
    required String channel,
    int limit = 5,
  }) async => [
    IntegrationSource(
      id: '1.2',
      text: 'Ship on Friday',
      url: Uri.parse('https://x.slack.com/archives/$channel/p12'),
    ),
  ];

  /// The account connected now; a reconnect may change it.
  var account = 'me@example.test';
  final sentAccounts = <String>[];

  @override
  BoundIntegrationAction bind(String operationId, IntegrationAction action) {
    final boundAccount = account;
    return BoundIntegrationAction(
      account: boundAccount,
      send: () async {
        sent.add((operationId, action));
        sentAccounts.add(boundAccount);
        return IntegrationReceipt(
          outcome: outcome,
          remoteId: 'r1',
          sourceUrl: Uri.parse('https://x.slack.com/archives/C0123456789/p1'),
        );
      },
    );
  }
}

class _FakeConnection implements McpConnection {
  _FakeConnection(this.tools);
  final List<McpToolInfo> tools;
  final calls = <(String, Map<String, dynamic>)>[];
  bool closed = false;

  @override
  Future<List<McpToolInfo>> listTools() async => tools;

  @override
  Future<String> callTool(String name, Map<String, dynamic> arguments) async {
    calls.add((name, arguments));
    return 'ok from $name';
  }

  @override
  Future<void> close() async => closed = true;
}

/// A server whose tool calls never finish.
class _SlowConnection extends _FakeConnection {
  _SlowConnection(super.tools);
  @override
  Future<String> callTool(String name, Map<String, dynamic> arguments) =>
      Completer<String>().future;
}

const _demoTools = [
  McpToolInfo(
    name: 'lookup',
    description: 'Look something up.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'q': {'type': 'string'},
      },
    },
    readOnly: true,
  ),
  McpToolInfo(
    name: 'create.ticket',
    description: 'Create a ticket.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'title': {'type': 'string'},
      },
    },
  ),
];

void main() {
  group('agent actions through a chat turn', () {
    late Directory dir;
    late DesktopController c;
    late _FakeConnection connection;
    final connected = <(McpServerConfig, Map<String, String>)>[];

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('agp-agent-actions-');
      connected.clear();
      c = await DesktopController.open(
        dir,
        mcpConnector: (config, env, headers) async {
          connected.add((config, env));
          return connection = _FakeConnection(_demoTools);
        },
      );
      await c.seedSynthetic();
      c.configure(offlineProvider());
    });
    tearDown(() async {
      await c.close();
      await dir.delete(recursive: true);
    });

    MockClient noteThenAnswer(List<http.Request> seen) {
      final meeting = c.meetings.first.id;
      return MockClient((request) async {
        seen.add(request);
        if (seen.length == 1) {
          return openAiResponse(
            call('agp_note_add', {
              'meeting_id': meeting,
              'text': 'The fee is two dollars.',
            }, 'add'),
          );
        }
        return openAiResponse(message('{"answer":"Okay.","citations":[]}'));
      });
    }

    test('Ask me is the default and is remembered', () async {
      expect(c.agentActions.mode, AgentActionMode.ask);
      await c.agentActions.setMode(AgentActionMode.auto);
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.agentActions.mode, AgentActionMode.auto);
    });

    test('Ask: the note waits for Approve, then is written', () async {
      final meeting = c.meetings.first.id;
      final seen = <http.Request>[];
      final asking = c.ask('Note the fee.', client: noteThenAnswer(seen));
      await _until(
        () =>
            c.turns.isNotEmpty &&
            c.agentActions.forRun(c.turns.last.runId).isNotEmpty,
      );
      final entry = c.agentActions.forRun(c.turns.last.runId).single;
      expect(entry.state, AgentActionState.waiting);
      expect(entry.action.title, 'Add a note to a meeting');
      expect(entry.action.meetingId, meeting);
      expect(c.notes.list(meeting), isEmpty);
      c.agentActions.approve(entry);
      await asking;
      expect(c.notes.list(meeting).single.text, 'The fee is two dollars.');
      expect(entry.state, AgentActionState.done);
    });

    test(
      'Ask: a replacement shows the complete stored note before approval',
      () async {
        final meeting = c.meetings.first.id;
        const tail = 'The backup plan is to move the meeting to Friday.';
        final original = '${'Original planning notes. ' * 290}$tail';
        const replacement = 'The meeting stays on Thursday.';
        c.notes.addUser(meeting, 'long-note', original);
        var step = 0;
        final asking = c.ask(
          'Replace my note with the new schedule.',
          client: MockClient((request) async {
            switch (step++) {
              case 0:
                return openAiResponse(
                  call('agp_user_notes', {'meeting_id': meeting}, 'notes'),
                );
              case 1:
                expect(request.body, contains('Original planning notes.'));
                expect(request.body, isNot(contains(tail)));
                return openAiResponse(
                  call('agp_note_revise', {
                    'note': 'N1',
                    'text': replacement,
                  }, 'revise'),
                );
              default:
                return openAiResponse(
                  message('{"answer":"Updated.","citations":[]}'),
                );
            }
          }),
        );
        await _until(
          () =>
              c.turns.isNotEmpty &&
              c.agentActions.forRun(c.turns.last.runId).isNotEmpty,
        );
        final entry = c.agentActions.forRun(c.turns.last.runId).single;
        try {
          expect(entry.state, AgentActionState.waiting);
          expect(entry.action.details, [
            ('Before', original),
            ('After', replacement),
          ]);
          expect(c.notes.list(meeting).single.text, original);
          c.agentActions.approve(entry);
        } finally {
          if (entry.state == AgentActionState.waiting) {
            c.agentActions.deny(entry);
          }
          await asking;
        }
        expect(c.notes.list(meeting).single.text, replacement);
        expect(entry.state, AgentActionState.done);
      },
    );

    test('Ask: Deny skips the note and the agent continues', () async {
      final meeting = c.meetings.first.id;
      final seen = <http.Request>[];
      final asking = c.ask('Note the fee.', client: noteThenAnswer(seen));
      await _until(
        () =>
            c.turns.isNotEmpty &&
            c.agentActions.forRun(c.turns.last.runId).isNotEmpty,
      );
      final entry = c.agentActions.forRun(c.turns.last.runId).single;
      c.agentActions.deny(entry);
      await asking;
      expect(c.notes.list(meeting), isEmpty);
      expect(entry.state, AgentActionState.denied);
      expect(seen.last.body, contains('declined'));
      expect(c.turns.last.answer, isNotNull);
    });

    test('Auto-accept: the note is written at once with a receipt', () async {
      await c.agentActions.setMode(AgentActionMode.auto);
      final meeting = c.meetings.first.id;
      await c.ask('Note the fee.', client: noteThenAnswer([]));
      expect(c.notes.list(meeting).single.text, 'The fee is two dollars.');
      final entry = c.agentActions.forRun(c.turns.last.runId).single;
      expect(entry.state, AgentActionState.done);
    });

    test('Stop denies a waiting action', () async {
      final meeting = c.meetings.first.id;
      final asking = c.ask('Note the fee.', client: noteThenAnswer([]));
      await _until(
        () =>
            c.turns.isNotEmpty &&
            c.agentActions.forRun(c.turns.last.runId).isNotEmpty,
      );
      c.cancel();
      await asking;
      expect(c.notes.list(meeting), isEmpty);
      expect(
        c.agentActions.forRun(c.turns.last.runId).single.state,
        AgentActionState.denied,
      );
    });

    test('MCP tools are offered namespaced; reads run without asking, '
        'writes follow the approval mode', () async {
      await c.mcp.addFromJson(
        jsonEncode({
          'mcpServers': {
            'demo': {
              'command': 'demo-server',
              'args': ['--stdio'],
              'env': {'DEMO_TOKEN': 'secret-value'},
            },
          },
        }),
      );
      await _until(() => c.mcp.servers.single.status == McpStatus.connected);
      expect(connected.single.$2, {'DEMO_TOKEN': 'secret-value'});
      // The secret is not in the plain JSON file.
      final saved = File(p.join(dir.path, DesktopMcp.fileName));
      expect(saved.readAsStringSync(), isNot(contains('secret-value')));

      final seen = <http.Request>[];
      final client = MockClient((request) async {
        seen.add(request);
        return switch (seen.length) {
          1 => openAiResponse(call('mcp__demo__lookup', {'q': 'fees'}, 'read')),
          2 => openAiResponse(
            call('mcp__demo__create_ticket', {'title': 'Fee'}, 'write'),
          ),
          _ => openAiResponse(
            message('{"answer":"Ticket made.","citations":[]}'),
          ),
        };
      });
      final asking = c.ask('Make a ticket.', client: client);
      await _until(
        () =>
            c.turns.isNotEmpty &&
            c.agentActions.forRun(c.turns.last.runId).isNotEmpty,
      );
      expect(_offered(seen.first), contains('mcp__demo__lookup'));
      expect(_offered(seen.first), contains('mcp__demo__create_ticket'));
      // The read already ran; the write waits.
      expect(connection.calls.map((c) => c.$1), ['lookup']);
      final entry = c.agentActions.forRun(c.turns.last.runId).single;
      expect(entry.action.tool, 'mcp__demo__create_ticket');
      c.agentActions.approve(entry);
      await asking;
      expect(connection.calls.map((c) => c.$1), ['lookup', 'create.ticket']);
      expect(seen[2].body, contains('ok from create.ticket'));

      // Turning the server off removes its tools and stops it.
      await c.mcp.setEnabled('demo', false);
      expect(connection.closed, isTrue);
      expect(c.mcp.agentTools(), isEmpty);
    });

    test('closing the workspace stops MCP servers', () async {
      await c.mcp.addFromJson(
        '{"mcpServers":{"demo":{"url":"https://mcp.example.test/mcp"}}}',
      );
      await _until(() => c.mcp.servers.single.status == McpStatus.connected);
      await c.close();
      expect(connection.closed, isTrue);
      // Reopened, the saved server starts again.
      c = await DesktopController.open(
        dir,
        mcpConnector: (config, env, headers) async =>
            connection = _FakeConnection(_demoTools),
      );
      await _until(
        () =>
            c.mcp.servers.isNotEmpty &&
            c.mcp.servers.single.status == McpStatus.connected,
      );
    });
  });

  group('integration tools', () {
    const channel = 'C0123456789';

    test('are offered only for granted permissions', () {
      expect(
        integrationAgentTools(_FakeIntegrations([]), runId: 'r1'),
        isEmpty,
      );
      final names = [
        for (final t in integrationAgentTools(
          _FakeIntegrations([
            (operation: IntegrationOperation.calendarRead, target: 'primary'),
            (operation: IntegrationOperation.slackPost, target: channel),
          ]),
          runId: 'r1',
        ))
          t.name,
      ];
      expect(names, ['calendar_list_events', 'slack_post_message']);
    });

    test('reads return clean text with links', () async {
      final tools = {
        for (final t in integrationAgentTools(
          _FakeIntegrations([
            (operation: IntegrationOperation.calendarRead, target: 'primary'),
            (operation: IntegrationOperation.slackRead, target: channel),
          ]),
          runId: 'r1',
          clock: () => DateTime.utc(2026, 12, 4),
        ))
          t.name: t,
      };
      expect(tools['calendar_list_events']!.describeAction, isNull);
      final events =
          await tools['calendar_list_events']!.call({}) as Map<String, Object?>;
      expect(jsonEncode(events), contains('Design review'));
      expect(jsonEncode(events), contains('calendar.google.com'));
      final messages = await tools['slack_read_channel']!.call({
        'channel': channel,
      }) as Map<String, Object?>;
      expect(jsonEncode(messages), contains('Ship on Friday'));
    });

    test('writes describe the action and reuse an operation ID', () async {
      final fake = _FakeIntegrations([
        (operation: IntegrationOperation.slackPost, target: channel),
        (operation: IntegrationOperation.calendarCreate, target: 'primary'),
      ]);
      final tools = {
        for (final t in integrationAgentTools(
          fake,
          runId: 'r1',
          timeZone: () => 'Europe/Paris',
        ))
          t.name: t,
      };
      final post = tools['slack_post_message']!;
      final input = {'channel': channel, 'text': 'Ship it'};
      final action = post.describeAction!(input);
      expect(action.title, 'Post a Slack message');
      expect(action.details, contains(('Message', 'Ship it')));
      expect(
        () => post.describeAction!({'channel': 'C9999999999', 'text': 'x'}),
        throwsArgumentError,
      );
      final result = await post.call(input) as Map<String, Object?>;
      expect(result['status'], 'done');
      await post.call(input);
      expect(fake.sent[0].$1, fake.sent[1].$1);
      expect(fake.sent[0].$1, startsWith('agent:r1:slack_post_message:'));

      final event = tools['calendar_create_event']!.describeAction!({
        'title': 'Fee review',
        'start': '2026-12-05T15:00:00+01:00',
        'end': '2026-12-05T15:30:00+01:00',
      });
      expect(event.details, contains(('Time zone', 'Europe/Paris')));
    });

    test('an approval stays bound to the account it was shown for', () async {
      final fake = _FakeIntegrations([
        (operation: IntegrationOperation.slackPost, target: channel),
      ]);
      final post = integrationAgentTools(fake, runId: 'r1').single;
      final input = {'channel': channel, 'text': 'Ship it'};
      final action = post.describeAction!(input);
      expect(action.details, contains(('Account', 'me@example.test')));
      // Reconnected under another account while the card waits.
      fake.account = 'other@example.test';
      await post.call(input);
      expect(fake.sentAccounts, ['me@example.test']);
    });

    test('reordered arguments reuse the same operation ID', () async {
      final fake = _FakeIntegrations([
        (operation: IntegrationOperation.slackPost, target: channel),
        (operation: IntegrationOperation.calendarCreate, target: 'primary'),
      ]);
      final tools = {
        for (final t in integrationAgentTools(
          fake,
          runId: 'r1',
          timeZone: () => 'UTC',
        ))
          t.name: t,
      };
      await tools['slack_post_message']!.call({
        'channel': channel,
        'text': 'Hello',
      });
      await tools['slack_post_message']!.call({
        'text': 'Hello',
        'channel': channel,
      });
      expect(fake.sent[0].$1, fake.sent[1].$1);
      await tools['calendar_create_event']!.call({
        'title': 'Sync',
        'start': '2026-12-05T15:00:00Z',
        'end': '2026-12-05T15:30:00Z',
        'attendees': ['b@example.test', 'a@example.test'],
      });
      await tools['calendar_create_event']!.call({
        'attendees': ['a@example.test', 'b@example.test'],
        'end': '2026-12-05T15:30:00Z',
        'start': '2026-12-05T15:00:00Z',
        'title': 'Sync',
      });
      expect(fake.sent[2].$1, fake.sent[3].$1);
      // The dispatched payload is canonical too, so its durable fingerprint
      // matches the operation ID instead of rejecting the repeat.
      expect(
        jsonEncode(fake.sent[2].$2.toJson()),
        jsonEncode(fake.sent[3].$2.toJson()),
      );
      expect(fake.sent[2].$1, isNot(fake.sent[0].$1));
    });

    test('an unconfirmed send shows "Not confirmed", not "Done"', () async {
      final fake = _FakeIntegrations([
        (operation: IntegrationOperation.slackPost, target: channel),
      ])..outcome = IntegrationOutcome.uncertain;
      final post = integrationAgentTools(fake, runId: 'r1').single;
      final input = {'channel': channel, 'text': 'Ship it'};
      final result = await post.call(input);
      expect(result, isA<UncertainActionResult>());
      expect(
        ((result! as UncertainActionResult).result! as Map)['status'],
        'uncertain',
      );

      final dir = Directory.systemTemp.createTempSync('agp-uncertain-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final actions = DesktopAgentActions(dir);
      addTearDown(actions.dispose);
      await actions.setMode(AgentActionMode.auto);
      final action = post.describeAction!(input);
      expect(await actions.gateFor('r1')(action), isTrue);
      actions.finishedFor('r1')(action, result);
      final entry = actions.forRun('r1').single;
      expect(entry.state, AgentActionState.uncertain);
      expect(entry.error, contains('Check before trying again'));
    });
  });

  group('MCP config', () {
    test('quick toggles of two servers both survive a reopen', () async {
      final dir = Directory.systemTemp.createTempSync('agp-mcp-toggle-');
      addTearDown(() => dir.deleteSync(recursive: true));
      Future<McpConnection> connect(
        McpServerConfig config,
        Map<String, String> env,
        Map<String, String> headers,
      ) async => _FakeConnection(_demoTools);
      final mcp = DesktopMcp(dir, connector: connect);
      await mcp.addFromJson(
        '{"mcpServers":{"a":{"url":"https://a.example.test/mcp"},'
        '"b":{"url":"https://b.example.test/mcp"}}}',
      );
      // Not awaited one by one: the second save starts before the first ends.
      await Future.wait([
        mcp.setEnabled('a', false),
        mcp.setEnabled('b', false),
      ]);
      await mcp.close();
      final reopened = DesktopMcp(dir, connector: connect);
      await reopened.load();
      expect(
        {for (final s in reopened.servers) s.config.name: s.config.enabled},
        {'a': false, 'b': false},
      );
      await reopened.close();
    });

    test('parses the standard mcpServers shape', () {
      final drafts = parseMcpServers('''
{"mcpServers": {
  "files": {"command": "npx", "args": ["-y", "server"], "env": {"K": "v"}},
  "remote": {"url": "https://mcp.example.test/mcp", "headers": {"Authorization": "Bearer t"}}
}}''');
      expect(drafts, hasLength(2));
      expect(drafts[0].config.isStdio, isTrue);
      expect(drafts[0].config.args, ['-y', 'server']);
      expect(drafts[0].env, {'K': 'v'});
      expect(drafts[0].config.envKeys, ['K']);
      expect(drafts[1].config.url.toString(), 'https://mcp.example.test/mcp');
      expect(drafts[1].headers, {'Authorization': 'Bearer t'});
      expect(
        () => parseMcpServers('{"mcpServers": {"bad name": {"command": "x"}}}'),
        throwsA(isA<McpConfigException>()),
      );
      expect(
        () => parseMcpServers('{"mcpServers": {"x": {}}}'),
        throwsA(isA<McpConfigException>()),
      );
    });

    test('secrets go to the keyring and come back after restart', () async {
      final dir = await Directory.systemTemp.createTemp('agp-mcp-');
      addTearDown(() => dir.delete(recursive: true));
      final keyring = ControlledKeyring();
      final seenEnv = <Map<String, String>>[];
      Future<McpConnection> connector(
        McpServerConfig config,
        Map<String, String> env,
        Map<String, String> headers,
      ) async {
        seenEnv.add(env);
        return _FakeConnection(_demoTools);
      }

      var mcp = DesktopMcp(dir, keyring: keyring, connector: connector);
      await mcp.load();
      await mcp.addFromJson(
        '{"mcpServers":{"demo":{"command":"x","env":{"TOKEN":"abc"}}}}',
      );
      await _until(() => mcp.servers.single.status == McpStatus.connected);
      expect(keyring.items.values.single, contains('abc'));
      await mcp.close();
      mcp = DesktopMcp(dir, keyring: keyring, connector: connector);
      await mcp.load();
      await _until(() => mcp.servers.single.status == McpStatus.connected);
      expect(seenEnv.last, {'TOKEN': 'abc'});
      expect(
        [for (final t in mcp.agentTools()) t.name],
        ['mcp__demo__lookup', 'mcp__demo__create_ticket'],
      );
      await mcp.remove('demo');
      expect(keyring.items, isEmpty);
      await mcp.close();
    });

    test('quick mode changes save the last choice', () async {
      final dir = Directory.systemTemp.createTempSync('agp-mode-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final actions = DesktopAgentActions(dir);
      final first = actions.setMode(AgentActionMode.auto);
      final second = actions.setMode(AgentActionMode.ask);
      await Future.wait([first, second]);
      actions.dispose();
      expect(DesktopAgentActions(dir).mode, AgentActionMode.ask);
      expect(
        File(p.join(dir.path, DesktopAgentActions.fileName)).readAsStringSync(),
        contains('"ask"'),
      );
    });

    test('non-object server entries are config errors', () {
      for (final text in [
        '{"mcpServers":{"files":null}}',
        '{"mcpServers":{"files":"npx"}}',
        '{"mcpServers":{"files":[1]}}',
      ]) {
        expect(
          () => parseMcpServers(text),
          throwsA(isA<McpConfigException>()),
          reason: text,
        );
      }
    });

    test('a write that times out is unconfirmed; a read fails', () async {
      final dir = Directory.systemTemp.createTempSync('agp-mcp-slow-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final mcp = DesktopMcp(
        dir,
        connector: (config, env, headers) async => _SlowConnection(_demoTools),
        callTimeout: const Duration(milliseconds: 50),
      );
      await mcp.load();
      await mcp.addFromJson('{"mcpServers":{"demo":{"command":"x"}}}');
      await _until(() => mcp.servers.single.status == McpStatus.connected);
      final tools = {for (final t in mcp.agentTools()) t.name: t};
      final write = await tools['mcp__demo__create_ticket']!.call({});
      expect(write, isA<UncertainActionResult>());
      expect(
        ((write! as UncertainActionResult).result! as Map)['status'],
        'uncertain',
      );
      await expectLater(
        tools['mcp__demo__lookup']!.call({}),
        throwsA(isA<HostToolException>()),
      );
      await mcp.close();
    });

    test('tool names stay distinct when they would collide', () {
      final names = DesktopMcp.agentToolNames([
        ('demo', 'lookup'),
        ('demo', 'create.ticket'),
        ('demo', 'a.b'),
        ('demo', 'a_b'),
        ('a', 'b__c'),
        ('a__b', 'c'),
        ('demo', 'x' * 80),
        ('demo', '${'x' * 80}y'),
        ('demo', 'lookup'),
      ]);
      expect(names.take(2), ['mcp__demo__lookup', 'mcp__demo__create_ticket']);
      final offered = names.whereType<String>().toList();
      expect(offered, hasLength(8));
      expect(offered.toSet(), hasLength(8));
      for (final name in offered) {
        expect(name, matches(RegExp(r'^[A-Za-z0-9_-]{1,64}$')));
      }
      // The repeated pair is offered once.
      expect(names.last, isNull);
    });

    test('a connection that arrives after the timeout is closed', () async {
      final dir = Directory.systemTemp.createTempSync('agp-mcp-late-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final late = Completer<McpConnection>();
      final mcp = DesktopMcp(
        dir,
        connector: (config, env, headers) => late.future,
        startTimeout: const Duration(milliseconds: 50),
      );
      await mcp.load();
      await mcp.addFromJson('{"mcpServers":{"slow":{"command":"x"}}}');
      await _until(() => mcp.servers.single.status == McpStatus.error);
      final connection = _FakeConnection(_demoTools);
      late.complete(connection);
      await _until(() => connection.closed);
      expect(mcp.agentTools(), isEmpty);
      await mcp.close();
    });

    test('replacing a server drops its old session secrets', () async {
      final dir = Directory.systemTemp.createTempSync('agp-mcp-replace-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final seen = <(Map<String, String>, Map<String, String>)>[];
      // No keyring: secrets live only for this session.
      final mcp = DesktopMcp(
        dir,
        connector: (config, env, headers) async {
          seen.add((env, headers));
          return _FakeConnection(_demoTools);
        },
      );
      await mcp.load();
      await mcp.addFromJson(
        '{"mcpServers":{"r":{"url":"https://a.example.test/mcp",'
        '"headers":{"Authorization":"Bearer old"}}}}',
      );
      await _until(() => seen.length == 1);
      await mcp.addFromJson(
        '{"mcpServers":{"r":{"url":"https://a.example.test/mcp",'
        '"headers":{"Authorization":"Bearer new"}}}}',
      );
      await _until(() => seen.length == 2);
      expect(seen.last.$2, {'Authorization': 'Bearer new'});
      await mcp.addFromJson(
        '{"mcpServers":{"r":{"url":"https://b.example.test/mcp"}}}',
      );
      await _until(() => seen.length == 3);
      expect(seen.last.$2, isEmpty);
      await mcp.close();
    });

    test('talks to a real stdio server and stops its process', () async {
      final scratch = await Directory.systemTemp.createTemp('agp-mcp-real-');
      addTearDown(() => scratch.delete(recursive: true));
      final pidFile = p.join(scratch.path, 'pid');
      final connection = await connectMcpServer(
        McpServerConfig(
          name: 'fake',
          command: 'python3',
          args: [p.absolute('test/fixtures/fake_mcp_server.py'), pidFile],
        ),
        const {},
        const {},
      );
      final tools = await connection.listTools();
      expect(tools.map((t) => t.name), ['echo', 'save']);
      expect(tools.first.readOnly, isTrue);
      expect(tools.last.readOnly, isFalse);
      expect(await connection.callTool('echo', {'text': 'hi'}), 'echo: hi');
      final pid = int.parse(File(pidFile).readAsStringSync());
      await connection.close();
      await _until(() => !Directory('/proc/$pid').existsSync());
    }, skip: Platform.isLinux ? false : 'Uses /proc and python3.');
  });

  testWidgets('the approval card approves and then shows a receipt', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('agp-card-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final actions = DesktopAgentActions(dir);
    addTearDown(actions.dispose);
    late Future<bool> decision;
    await tester.pumpWidget(
      MaterialApp(
        theme: UiPreferences.defaults.themeDataFor(Brightness.light),
        home: Scaffold(
          body: AgentActionsForTurn(
            actions: actions,
            runId: 'r1',
            meetingTitle: (_) => 'Weekly sync',
          ),
        ),
      ),
    );
    decision = actions.gateFor('r1')(
      const AgentAction(
        tool: 'slack_post_message',
        title: 'Post a Slack message',
        details: [('Message', 'Ship it')],
      ),
    );
    await tester.pump();
    expect(find.text('Post a Slack message'), findsOneWidget);
    expect(find.text('Ship it'), findsOneWidget);
    await tester.tap(find.byKey(AgentActionCard.approveKey));
    await tester.pump();
    var approved = false;
    unawaited(decision.then((value) => approved = value));
    await tester.pump();
    expect(approved, isTrue);
    actions.finishedFor('r1')(actions.forRun('r1').single.action, null);
    await tester.pump();
    expect(find.textContaining('Done: Post a Slack message'), findsOneWidget);
  });

  testWidgets('the approval card shows a long message in full', (tester) async {
    final dir = Directory.systemTemp.createTempSync('agp-card-long-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final actions = DesktopAgentActions(dir);
    addTearDown(actions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: UiPreferences.defaults.themeDataFor(Brightness.light),
        home: Scaffold(
          body: AgentActionsForTurn(actions: actions, runId: 'r1'),
        ),
      ),
    );
    final message = '${'a' * 3990}END';
    unawaited(
      actions.gateFor('r1')(
        AgentAction(
          tool: 'slack_post_message',
          title: 'Post a Slack message',
          details: [('Message', message)],
        ),
      ),
    );
    await tester.pump();
    expect(find.text(message), findsOneWidget);
  });
}
