import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_mcp.dart';
import 'package:agp/desktop_mcp_server.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/ui/settings/mcp_server_settings.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcp_dart/mcp_dart.dart' as mcp;
import 'package:path/path.dart' as p;

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;
import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

/// The slot rule of windows/runner/provider_keyring.cpp (ValidSlot) and
/// linux/runner/provider_keyring.cc: an optional `transcription-` prefix,
/// then exactly 32 lowercase hex characters. Others fail as "unavailable".
class _NativeRulesKeyring extends ControlledKeyring {
  void _check(String id) {
    final hex = id.startsWith('transcription-') ? id.substring(14) : id;
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(hex)) {
      throw ProviderKeyringException(KeyringProblem.unavailable);
    }
  }

  @override
  Future<String> read(String id) {
    _check(id);
    return super.read(id);
  }

  @override
  Future<void> write(String id, String key) {
    _check(id);
    return super.write(id, key);
  }

  @override
  Future<void> remove(String id) {
    _check(id);
    return super.remove(id);
  }
}

const _screensEnv = 'AGP_MCP_SERVER_SCREENS';

/// Saves the settings so the server starts on [port] (0: any free port).
void _seedSettings(Directory dir, {required bool enabled, int port = 0}) =>
    File(p.join(dir.path, DesktopMcpServer.fileName)).writeAsStringSync(
      jsonEncode({'version': 1, 'enabled': enabled, 'port': port}),
    );

Future<McpConnection> _client(DesktopMcpServer server, String token) =>
    connectMcpServer(McpServerConfig(name: 'test', url: server.url), const {}, {
      'Authorization': 'Bearer $token',
    });

Map<String, dynamic> _json(Object? value) =>
    Map<String, dynamic>.from(value as Map);

void main() {
  group('Duo MCP server', () {
    late Directory dir;
    late DesktopController c;
    late _NativeRulesKeyring keyring;

    setUp(() async {
      // The widget test binding answers every HTTP request with 400; these
      // tests talk to a real local server.
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('agp-mcp-server-');
      keyring = _NativeRulesKeyring();
      _seedSettings(dir, enabled: false);
      c = await DesktopController.open(dir, providerKeyring: keyring);
      await c.seedSynthetic();
      await c.importTranscript(
        meeting: Meeting(
          id: 'private-review',
          title: 'Private salary review',
          startedAt: DateTime.utc(2026, 11, 2, 9),
          timezone: 'UTC',
        ),
        sourceId: 'private-review-transcript',
        revision: 1,
        text: 'Ana: The zeppelin bonus stays confidential.',
      );
      await c.deleteMeeting('private-review');
    });
    tearDown(() async {
      await c.close();
      await dir.delete(recursive: true);
    });

    test('is off by default and listens only after it is turned on', () async {
      expect(c.mcpServer.enabled, isFalse);
      expect(c.mcpServer.status, McpServerStatus.off);
      expect(c.mcpServer.boundPort, isNull);
      await c.mcpServer.setEnabled(true);
      expect(c.mcpServer.status, McpServerStatus.running);
      expect(c.mcpServer.boundPort, greaterThan(0));
      // The token lives in the keyring, not in the settings file.
      final token = await c.mcpServer.token();
      expect(keyring.items.values, contains(token));
      final saved = File(p.join(dir.path, DesktopMcpServer.fileName))
          .readAsStringSync();
      expect(saved, isNot(contains(token)));
      expect(c.mcpServer.notice, isNull);
    });

    test('the token survives a restart under the native slot rule', () async {
      await c.mcpServer.setEnabled(true);
      final token = await c.mcpServer.token();
      expect(c.mcpServer.notice, isNull);
      final slot = keyring.items.entries
          .singleWhere((e) => e.value == token)
          .key;
      expect(isProviderKeySlot(slot), isTrue);
      expect(mcpServerSecretSlots(dir), {slot});
      await c.close();
      c = await DesktopController.open(dir, providerKeyring: keyring);
      expect(await c.mcpServer.token(), token);
      final client = await _client(c.mcpServer, token);
      await client.close();
    });

    Future<HostTool> transcriptTool() async {
      await c.mcpServer.setEnabled(true);
      final token = await c.mcpServer.token();
      final plugins = DesktopMcp(dir, keyring: keyring);
      addTearDown(plugins.close);
      await plugins.addFromJson(
        jsonEncode({
          'mcpServers': {
            'duo': {
              'url': c.mcpServer.url.toString(),
              'headers': {'Authorization': 'Bearer $token'},
            },
          },
        }),
      );
      final state = plugins.servers.single;
      await plugins.reconnect(state.config.name);
      expect(state.status, McpStatus.connected, reason: state.error);
      return plugins.agentTools().singleWhere(
        (tool) => tool.name == 'mcp__duo__get_transcript',
      );
    }

    for (final pretty in [false, true]) {
      test(
        'a compacted MCP reply preserves distinct text with a ${pretty ? 'formatted' : 'compact'} JSON mirror',
        () async {
          const advisory =
              'The delivery was cancelled; do not use the scheduled date.';
          const distinctJson = '{"status":"cancelled"}';
          final text = '$advisory\n$distinctJson\n${'Plugin text ' * 4000}';
          final metadata = {
            'status': 'scheduled',
            'cursor': 'next-page',
            'details': {
              'ids': ['q' * 512],
              'priority': 1,
            },
          };
          final mirror = pretty
              ? const JsonEncoder.withIndent('  ').convert({
                  'details': {
                    'priority': 1.0,
                    'ids': ['q' * 512],
                  },
                  'cursor': 'next-page',
                  'status': 'scheduled',
                })
              : jsonEncode(metadata);
          final server = mcp.StreamableMcpServer(
            host: '127.0.0.1',
            port: 0,
            path: '/mcp',
            serverFactory: (_) =>
                mcp.McpServer(
                  const mcp.Implementation(name: 'mixed-plugin', version: '1'),
                )..registerTool(
                  'read_detail',
                  description: 'Read details alongside status metadata.',
                  inputSchema: mcp.JsonSchema.object(),
                  annotations: const mcp.ToolAnnotations(readOnlyHint: true),
                  callback: (_, _) async => mcp.CallToolResult(
                    content: [
                      mcp.TextContent(text: mirror),
                      const mcp.TextContent(text: advisory),
                      const mcp.TextContent(text: distinctJson),
                      mcp.TextContent(text: 'Plugin text ' * 4000),
                    ],
                    structuredContent: metadata,
                  ),
                ),
          );
          await server.start();
          addTearDown(server.stop);
          await c.mcp.addFromJson(
            jsonEncode({
              'mcpServers': {
                'mixed': {'url': 'http://127.0.0.1:${server.boundPort}/mcp'},
              },
            }),
          );
          await c.mcp.reconnect('mixed');
          expect(c.mcp.servers.single.status, McpStatus.connected);

          c.configure(offlineProvider());
          Map<String, dynamic>? delivered;
          var step = 0;
          await c.ask(
            'Read the plugin details.',
            client: MockClient((request) async {
              if (step++ == 0) {
                return openAiResponse(
                  call('mcp__mixed__read_detail', {}, 'detail'),
                );
              }
              final input = _json(jsonDecode(request.body))['input'] as List;
              final output = input.singleWhere(
                (item) => item['type'] == 'function_call_output',
              );
              delivered = _json(jsonDecode(output['output'] as String));
              return openAiResponse(
                message('{"answer":"Details read.","citations":[]}'),
              );
            }),
          );
          expect(c.turns.single.status.name, 'succeeded');
          expect(delivered, contains('shortened'));
          expect(delivered!['result'], {
            'text': '${text.substring(0, 300)}…',
            'structuredContent': metadata,
          });
        },
      );
    }

    test('a compacted MCP transcript page resumes inside a shortened turn', () async {
      final firstText = 'word ' * 60;
      final remainingText = 'The next undelivered words. ${'other ' * 100}end.';
      await c.importTranscript(
        meeting: Meeting(
          id: 'paged',
          title: 'Paged transcript',
          startedAt: DateTime.utc(2026, 11, 3),
          timezone: 'UTC',
        ),
        sourceId: 'paged-transcript',
        revision: 1,
        text: '$firstText$remainingText',
      );
      final transcript = await transcriptTool();
      const args = {'meeting_id': 'paged', 'max_chars': 1000};
      final original = _json(_json(await transcript.call(args))['result']);
      expect(
        (original['turns'] as List).single['text'],
        '$firstText$remainingText',
      );
      expect(original, isNot(contains('next_cursor')));

      final ai = Genkit(isDevEnv: false, promptDir: null);
      Map<String, dynamic>? compactedReply, following;
      final model = ai.defineModel(
        name: 'paged-mcp',
        fn: (request, _) async {
          final replies = [
            for (final message in request.messages)
              if (message.role == Role.tool)
                for (final part in message.content)
                  if (part.toolResponse?.name == transcript.name)
                    _json(part.toolResponse!.output),
          ];
          final List<Part> content;
          if (replies.isEmpty) {
            content = [
              ToolRequestPart(
                toolRequest: ToolRequest(
                  name: transcript.name,
                  ref: 'page',
                  input: args,
                ),
              ),
              ToolRequestPart(
                toolRequest: ToolRequest(
                  name: 'read_detail',
                  ref: 'detail',
                  input: const {},
                ),
              ),
            ];
          } else if (replies.length == 1) {
            compactedReply = replies.single;
            final page = _json(replies.single['result']);
            content = [
              ToolRequestPart(
                toolRequest: ToolRequest(
                  name: transcript.name,
                  ref: 'following',
                  input: {...args, 'cursor': page['next_cursor']},
                ),
              ),
            ];
          } else {
            following = _json(replies.last['result']);
            content = [
              TextPart(text: '{"answer":"Read two pages.","citations":[]}'),
            ];
          }
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(role: Role.model, content: content),
          );
        },
      );
      final agent = AssistantAgent(
        ai: ai,
        model: model,
        capabilities: ModelCapabilities(
          modelName: model.name,
          locality: ModelLocality.synthetic,
          toolCalling: true,
          maxContextCharacters: 18000,
        ),
        hostTools: [
          transcript,
          HostTool(
            name: 'read_detail',
            description: 'Read the accompanying document.',
            inputSchema: const {'type': 'object'},
            call: (_) async => {'text': 'detail ' * 3000},
          ),
        ],
      );
      final outcome = await agent.answer(
        run: await AnswerRun.start(c.memory, runId: 'paged-mcp'),
        question: 'Read the transcript and the accompanying document.',
        budget: RequestBudget(maxModelCalls: 5),
        allowedLocalities: {ModelLocality.synthetic},
      );

      expect(
        outcome.failure,
        isNull,
        reason:
            '${outcome.modelCalls} model calls, ${outcome.toolCalls} tool calls, transcript reply $compactedReply',
      );
      expect(compactedReply, contains('shortened'));
      final compacted = _json(compactedReply!['result']);
      expect(compacted['next_cursor'], '0:300');
      expect((compacted['turns'] as List).single['text'], '$firstText…');
      final nextTurn = (following!['turns'] as List).single as Map;
      expect(nextTurn['continued'], isTrue);
      expect(nextTurn['text'], remainingText);
    });

    test(
      'a truncated MCP transcript page resumes at the first omitted turn',
      () async {
        final startedAt = DateTime.utc(2026, 11, 3);
        await c.memory.putMeeting(
          Meeting(
            id: 'timed',
            title: 'Timed transcript',
            startedAt: startedAt,
            timezone: 'UTC',
          ),
        );
        String turnText(int i) =>
            'Turn ${i.toString().padLeft(3, '0')}. ${'text ' * 17}words';
        for (var i = 0; i <= 200; i++) {
          await c.memory.ingest(
            SourceInput(
              eventId: 'timed-event-$i',
              sourceId: 'timed-source-$i',
              revision: 1,
              kind: SourceKind.transcript,
              content: turnText(i),
              recordedAt: startedAt.add(Duration(seconds: i)),
              ingestedAt: startedAt,
              finalized: true,
              meetingId: 'timed',
              speakerLabel: 'Rania',
              startMs: i * 1000,
              endMs: i * 1000 + 1000,
            ),
          );
        }
        await c.refresh();
        final transcript = await transcriptTool();
        const args = {'meeting_id': 'timed'};
        final original = _json(_json(await transcript.call(args))['result']);
        final turns = original['turns'] as List;
        expect(turns, hasLength(200));
        expect(jsonEncode(original).length, greaterThan(32000));
        expect(original['next_cursor'], '200:0');

        final ai = Genkit(isDevEnv: false, promptDir: null);
        Map<String, dynamic>? first, next;
        final model = ai.defineModel(
          name: 'default-mcp-page',
          fn: (request, _) async {
            final replies = [
              for (final m in request.messages)
                for (final part in m.content)
                  if (part.toolResponse?.name == transcript.name)
                    _json(part.toolResponse!.output),
            ];
            final Part part;
            if (replies.length < 2) {
              first ??= replies.firstOrNull;
              final cursor = first == null
                  ? null
                  : _json(first!['result'])['next_cursor'];
              part = ToolRequestPart(
                toolRequest: ToolRequest(
                  name: transcript.name,
                  ref: 'page-${replies.length}',
                  input: {...args, 'cursor': ?cursor},
                ),
              );
            } else {
              next = _json(replies.last['result']);
              part = TextPart(
                text: '{"answer":"Read both pages.","citations":[]}',
              );
            }
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(role: Role.model, content: [part]),
            );
          },
        );
        final outcome =
            await AssistantAgent(
              ai: ai,
              model: model,
              capabilities: ModelCapabilities(
                modelName: model.name,
                locality: ModelLocality.synthetic,
                toolCalling: true,
                maxContextCharacters: 32000,
              ),
              hostTools: [transcript],
            ).answer(
              run: await AnswerRun.start(c.memory, runId: 'default-mcp-page'),
              question: 'Read the timed transcript.',
              budget: RequestBudget(maxModelCalls: 5),
              allowedLocalities: {ModelLocality.synthetic},
            );
        expect(outcome.failure, isNull);
        expect(outcome.toolCalls, 3); // Meeting metadata and the two pages.
        expect(first, containsPair('truncated', true));
        final firstPage = _json(first!['result']);
        final retained = firstPage['turns'] as List;
        expect(jsonEncode(firstPage).length, greaterThanOrEqualTo(6000));
        expect(retained, turns.take(retained.length).toList());
        expect(first!['omitted_count'], 200 - retained.length);
        expect(firstPage['next_cursor'], '${retained.length}:0');
        expect((next!['turns'] as List).map((turn) => turn['text']), [
          for (var i = retained.length; i <= 200; i++) turnText(i),
        ]);
        expect(next, isNot(contains('next_cursor')));
        expect(outcome.peakContextCharacters, lessThanOrEqualTo(32000));
      },
    );

    test('every tool answers through the MCP client', () async {
      await c.mcpServer.setEnabled(true);
      final client = await _client(c.mcpServer, await c.mcpServer.token());
      addTearDown(client.close);
      final tools = await client.listTools();
      expect(tools.map((t) => t.name), {
        'list_meetings',
        'search_meetings',
        'get_transcript',
        'get_summary',
        'get_heads_up',
        'ask',
      });
      expect(tools.every((t) => t.readOnly), isTrue);

      final list = _json(await client.callTool('list_meetings', {}));
      final meetings = list['meetings'] as List;
      expect(meetings.single['id'], 'synthetic-planning');
      expect(meetings.single['speakers'], containsAll(['Mira', 'Jon']));

      final search = _json(
        await client.callTool('search_meetings', {
          'query': 'telescope room',
          'limit': 3,
        }),
      );
      final passage = (search['passages'] as List).first as Map;
      expect(passage['meeting_id'], 'synthetic-planning');
      expect(passage['text'], contains('telescope'));

      // Small pages, followed by cursor, return the whole transcript.
      final text = StringBuffer();
      String? cursor;
      var pages = 0;
      do {
        final page = _json(
          await client.callTool('get_transcript', {
            'meeting_id': 'synthetic-planning',
            'max_chars': 200,
            'cursor': ?cursor,
          }),
        );
        for (final turn in page['turns'] as List) {
          text.write(turn['text']);
        }
        cursor = page['next_cursor'] as String?;
        pages++;
      } while (cursor != null && pages < 10);
      expect(pages, greaterThan(1));
      expect(text.toString(), contains('300 dollars'));
      expect(text.toString(), contains('observatory open evening'));

      final summary = _json(
        await client.callTool('get_summary', {
          'meeting_id': 'synthetic-planning',
        }),
      );
      expect(summary['available'], isFalse);

      // Every Heads Up type reaches other apps, with its label and action.
      // Each quote must still be in an active transcript turn on its track.
      final planning = c.meetings.singleWhere(
        (m) => m.id == 'synthetic-planning',
      );
      await c.memory.ingestMeetingSource(
        planning,
        SourceInput(
          eventId: 'ingest-heads-up-turn',
          sourceId: 'asr/synthetic-planning/mic/initial/live/mono/t-0',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'Jon: I will book the telescope room by Tuesday.',
          recordedAt: planning.startedAt,
          ingestedAt: planning.startedAt,
          finalized: true,
          meetingId: planning.id,
          startMs: 61000,
          endMs: 64000,
          // Heads Up names the same speaker for the turn it quotes.
          speakerLabel: 'Jon',
          attribution: 'provider_attributed',
        ),
      );
      c.meetingTools.headsUpItems = (meeting) => [
        for (final kind in HeadsUpKind.values)
          (
            id: 'item-${kind.name}',
            meetingId: meeting,
            editedTitle: null,
            dismissed: false,
            history: [
              (
                kind: kind,
                title: 'About ${kind.name}',
                evidence: [
                  (
                    turn: (
                      meetingId: meeting,
                      track: 'mic',
                      epoch: 'initial',
                      connection: 1,
                      speaker: 'Jon',
                      startMs: 61000,
                      endMs: 64000,
                      text: 'I will book the telescope room by Tuesday.',
                    ),
                    quote: 'book the telescope room by Tuesday',
                  ),
                ],
                action: kind == HeadsUpKind.deadline
                    ? (
                        name: 'deadline',
                        args: <String, Object?>{
                          'owner': 'Jon',
                          'due': '2026-11-03',
                        },
                      )
                    : null,
              ),
            ],
          ),
      ];
      final headsUp = _json(
        await client.callTool('get_heads_up', {
          'meeting_id': 'synthetic-planning',
        }),
      );
      final items = (headsUp['items'] as List).cast<Map<String, dynamic>>();
      expect(items.map((i) => i['kind']), [
        'proposal',
        'agreed',
        'corrected',
        'conflict',
        'action',
        'past_conflict',
        'clash',
        'deadline',
        'question',
        'prep',
      ]);
      expect(
        items.map((i) => i['label']),
        containsAll([
          'Conflict with an earlier meeting',
          'Calendar clash',
          'Deadline',
          'Open question',
          'Before your meeting',
        ]),
      );
      final deadline = items.singleWhere((i) => i['kind'] == 'deadline');
      expect(deadline['action'], {
        'name': 'deadline',
        'details': {'owner': 'Jon', 'due': '2026-11-03'},
      });
      expect(deadline['quotes'].single['timestamp'], '00:01:01');

      // Each call is in the access log, newest first, with the client name.
      expect(c.mcpServer.log.first.tool, 'get_heads_up');
      expect(c.mcpServer.log.first.client, isNot('Unknown app'));
      expect(c.mcpServer.log.length, 4 + pages);
    });

    test('ask runs a read-only chat turn and counts its cost', () async {
      c.configure(offlineProvider());
      final seen = <http.Request>[];
      c.defaultAskClient = MockClient((request) async {
        seen.add(request);
        return openAiResponse(
          message('{"answer":"Jon books the room.","citations":[]}'),
        );
      });
      await c.mcpServer.setEnabled(true);
      final client = await _client(c.mcpServer, await c.mcpServer.token());
      addTearDown(client.close);
      final result = _json(
        await client.callTool('ask', {
          'question': 'Who books the room?',
          'meeting_id': 'synthetic-planning',
        }),
      );
      expect(result['answer'], contains('Jon books the room.'));
      // The question and answer stay out of the user's desktop chat.
      expect(c.turns, isEmpty);
      // Write tools are not offered to a turn another app started.
      final offered = [
        for (final t in (jsonDecode(seen.first.body) as Map)['tools'] as List)
          (t as Map)['name'] as String,
      ];
      expect(offered, isNot(contains('agp_note_add')));
      final usage = c.usage.report(
        from: DateTime.now().subtract(const Duration(days: 1)),
        through: DateTime.now().add(const Duration(days: 1)),
      );
      expect(usage.features[UsageFeature.chat]?.requests, greaterThan(0));

      // Another app's question never feeds personal memory learning; the
      // user's own question does.
      await c.ask('I prefer morning meetings.');
      final learned = [
        for (final turn in await c.learnerTurnsForTesting()) turn.user,
      ];
      expect(learned, ['I prefer morning meetings.']);
    });

    test('deleted meetings never come back', () async {
      await c.mcpServer.setEnabled(true);
      final client = await _client(c.mcpServer, await c.mcpServer.token());
      addTearDown(client.close);
      final list = _json(await client.callTool('list_meetings', {}));
      expect(
        (list['meetings'] as List).map((m) => m['id']),
        isNot(contains('private-review')),
      );
      final search = _json(
        await client.callTool('search_meetings', {'query': 'zeppelin bonus'}),
      );
      expect(search['passages'], isEmpty);
      for (final tool in ['get_transcript', 'get_summary', 'get_heads_up']) {
        await expectLater(
          client.callTool(tool, {'meeting_id': 'private-review'}),
          throwsA(
            isA<HostToolException>().having(
              (e) => e.message,
              'message',
              contains('No meeting'),
            ),
          ),
        );
      }
    });

    test('requests without the token are rejected and logged', () async {
      await c.mcpServer.setEnabled(true);
      final http.Response missing = await http.post(
        c.mcpServer.url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json, text/event-stream',
        },
        body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'}),
      );
      expect(missing.statusCode, anyOf(401, 403));
      await expectLater(_client(c.mcpServer, 'wrong-token'), throwsA(anything));
      expect(c.mcpServer.log.first.tool, 'rejected');
      expect(c.mcpServer.log.first.ok, isFalse);

      // A new token locks out the old one.
      final old = await c.mcpServer.token();
      await c.mcpServer.regenerateToken();
      expect(await c.mcpServer.token(), isNot(old));
      await expectLater(_client(c.mcpServer, old), throwsA(anything));
      final fresh = await _client(c.mcpServer, await c.mcpServer.token());
      await fresh.close();
    });

    test('binds to loopback only', () async {
      await c.mcpServer.setEnabled(true);
      final port = c.mcpServer.boundPort!;
      expect(c.mcpServer.url.host, '127.0.0.1');
      final outside = [
        for (final nic in await NetworkInterface.list())
          for (final address in nic.addresses)
            if (!address.isLoopback && address.type == InternetAddressType.IPv4)
              address,
      ];
      for (final address in outside) {
        await expectLater(
          Socket.connect(address, port, timeout: const Duration(seconds: 2)),
          throwsA(isA<SocketException>()),
          reason: 'Reachable on ${address.address}',
        );
      }
      // Loopback itself works.
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
      socket.destroy();
    });

    test('stops when turned off and when Duo closes', () async {
      await c.mcpServer.setEnabled(true);
      final port = c.mcpServer.boundPort!;
      await c.mcpServer.setEnabled(false);
      expect(c.mcpServer.status, McpServerStatus.off);
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, port),
        throwsA(isA<SocketException>()),
      );
      await c.mcpServer.setEnabled(true);
      final again = c.mcpServer.boundPort!;
      await c.close();
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, again),
        throwsA(isA<SocketException>()),
      );
      // Remembered as on: it starts again with the workspace.
      c = await DesktopController.open(dir, providerKeyring: keyring);
      expect(c.mcpServer.enabled, isTrue);
      expect(c.mcpServer.status, McpServerStatus.running);
    });
  });

  group('Settings', () {
    setUpAll(() async {
      if (Platform.environment[_screensEnv] == null) return;
      final lato = FontLoader('Lato');
      for (final style in ['Regular', 'Semibold', 'Bold']) {
        lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
      }
      await lato.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      // Screenshots only: a monospace face for the config and log.
      const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
      if (File(mono).existsSync()) {
        await (FontLoader(
          'monospace',
        )..addFont(File(mono).readAsBytes().then(ByteData.sublistView))).load();
      }
    });

    testWidgets('shows status, token actions, configs and the log', (
      tester,
    ) async {
      final screens = Platform.environment[_screensEnv];
      final dir = Directory.systemTemp.createTempSync('agp-mcp-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final now = DateTime.now();
      File(p.join(dir.path, DesktopMcpServer.fileName)).writeAsStringSync(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'port': screens == null ? 0 : DesktopMcpServer.defaultPort,
          'log': [
            for (final (i, (tool, client, ok)) in [
              ('list_meetings', 'claude-ai', true),
              ('search_meetings', 'claude-ai', true),
              ('rejected', 'No valid token', false),
              ('get_transcript', 'cursor-vscode', true),
              ('ask', 'claude-code', true),
            ].indexed)
              McpAccess(
                tool: tool,
                at: now.subtract(Duration(minutes: 40 - i * 9)),
                client: client,
                ok: ok,
              ).toJson(),
          ],
        }),
      );
      // Built and started on the real clock: its futures and sockets
      // never wait on the fake one.
      final server = (await tester.runAsync(() async {
        final server = DesktopMcpServer(
          dir,
          data: _NoData(),
          keyring: ControlledKeyring(),
        );
        await server.load();
        return server;
      }))!;
      addTearDown(() => tester.runAsync(server.close));
      tester.view.physicalSize = const Size(760, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const surface = ValueKey('mcp-settings-surface');
      await tester.pumpWidget(
        RepaintBoundary(
          key: surface,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAgpThemeData(
              tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: McpServerSettings(server: server),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Running on port'), findsOneWidget);
      expect(find.text('Copy config'), findsOneWidget);
      expect(find.text('ask'), findsOneWidget);
      expect(find.textContaining('Bearer ••••'), findsOneWidget);

      await tester.tap(find.text('Cursor'));
      await tester.pump();
      expect(find.textContaining('.cursor/mcp.json'), findsOneWidget);
      await tester.tap(find.text('Claude Desktop'));
      await tester.pump();

      if (screens != null) {
        await tester.runAsync(() async {
          final boundary =
              tester.renderObject(find.byKey(surface)) as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1.5);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          File('$screens/mcp-server-settings.png')
              .writeAsBytesSync(bytes.buffer.asUint8List());
          image.dispose();
        });
      }

      // Sockets close outside the fake clock.
      expect(find.byKey(McpServerSettings.switchKey), findsOneWidget);
      await tester.runAsync(() => server.setEnabled(false));
      await tester.pump();
      expect(find.textContaining('Off'), findsOneWidget);
      expect(find.text('Copy config'), findsNothing);
    });
  });
}

class _NoData implements McpMeetingData {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
