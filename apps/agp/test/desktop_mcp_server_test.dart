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

Map<String, dynamic> _json(String text) =>
    jsonDecode(text) as Map<String, dynamic>;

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

    test('transcript and keyword search show current names only for visible meetings', () async {
      final started = DateTime.utc(2026, 11, 6);
      const id = 'mcp-renamed';
      await c.memory.ingestMeetingSource(
        Meeting(
          id: id,
          title: 'Budget sync',
          startedAt: started,
          timezone: 'UTC',
        ),
        SourceInput(
          eventId: 'mcp-name-source',
          sourceId: 'mcp-name-source',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'We reviewed the procurement budget.',
          meetingId: id,
          finalized: true,
          speakerLabel: 'Speaker 2',
          recordedAt: started,
          ingestedAt: started,
        ),
      );
      await c.renameSpeaker(id, importedTranscriptTrack, 'Speaker 2', 'Sara');
      expect((await c.meetingTools.transcript(id))['turns'], [
        {
          'speaker': 'Sara (Speaker 2)',
          'text': 'We reviewed the procurement budget.',
        },
      ]);
      final renamed = await c.meetingTools.search('Sara', meetingId: id);
      expect(
        (renamed['passages'] as List).single['speaker'],
        'Sara (Speaker 2)',
      );
      await c.renameSpeaker(id, importedTranscriptTrack, 'Speaker 2', null);
      expect(
        (await c.meetingTools.search('Sara', meetingId: id))['passages'],
        isEmpty,
      );
      await c.renameSpeaker(id, importedTranscriptTrack, 'Speaker 2', 'Sara');
      await c.memory.excludeSource('mcp-name-source', operationId: 'excluded');
      expect((await c.meetingTools.search('Sara'))['passages'], isEmpty);
      expect(
        (await c.meetingTools.listMeetings(query: 'Sara'))['meetings'],
        isEmpty,
      );
      await expectLater(
        c.meetingTools.transcript(id),
        throwsA(isA<McpToolFailure>()),
      );
    });

    test(
      'meeting catalog search finds a renamed one-off imported speaker',
      () async {
        final started = DateTime.utc(2026, 11, 6);
        final meeting = Meeting(
          id: 'one-off-import',
          title: 'Imported budget sync',
          startedAt: started,
          timezone: 'UTC',
        );
        await c.memory.ingestMeetingSource(
          meeting,
          SourceInput(
            eventId: 'one-off',
            sourceId: 'one-off',
            revision: 1,
            kind: SourceKind.transcript,
            content: 'Rania: The procurement budget was approved.',
            meetingId: meeting.id,
            finalized: true,
            recordedAt: started,
            ingestedAt: started,
            startMs: 1000,
            endMs: 2000,
          ),
        );
        final before = await c.memory.meetingSummaries(meetingId: meeting.id);
        expect(before.single.speakers, isEmpty);
        await c.renameSpeaker(
          meeting.id,
          importedTranscriptTrack,
          'Rania',
          'Sara',
        );
        final result = await c.meetingTools.listMeetings(query: 'Sara');
        final listed = (result['meetings'] as List).single as Map;
        expect(listed['speakers'], ['Sara (Rania)']);
      },
    );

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

    for (final clipsFirstTurn in [true, false]) {
      test(
        clipsFirstTurn
            ? 'a clipped transcript turn counts the omitted turns and resumes its text'
            : 'a transcript page resumes at the first omitted turn',
        () async {
          const meetingId = 'paged';
          final startedAt = DateTime.utc(2026, 11, 3);
          await c.memory.putMeeting(
            Meeting(
              id: meetingId,
              title: 'Paged transcript',
              startedAt: startedAt,
              timezone: 'UTC',
            ),
          );
          final prefix = 'word ' * 60;
          const remaining = 'The rest of the first turn.';
          final later = [for (var i = 1; i <= 10; i++) 'Turn $i.'];
          final turns = ['$prefix$remaining', ...later];
          for (final (i, turn) in turns.indexed) {
            await c.memory.ingest(
              SourceInput(
                eventId: 'paged-event-$i',
                sourceId: 'paged-turn-$i',
                revision: 1,
                kind: SourceKind.transcript,
                content: turn,
                recordedAt: startedAt.add(Duration(seconds: i)),
                ingestedAt: startedAt,
                meetingId: meetingId,
                finalized: true,
                startMs: i * 1000,
                endMs: (i + 1) * 1000,
              ),
            );
          }
          await c.refresh();
          await c.mcpServer.setEnabled(true);
          final client = await _client(c.mcpServer, await c.mcpServer.token());
          addTearDown(client.close);

          final first = jsonDecode(
            await client.callTool('get_transcript', {
              'meeting_id': meetingId,
              'max_chars': clipsFirstTurn ? prefix.length : turns.first.length,
            }),
          ) as Map<String, dynamic>;
          expect(
            (first['turns'] as List).single['text'],
            clipsFirstTurn ? prefix : turns.first,
          );
          expect(first['omitted_count'], 10);
          expect(first['next_cursor'], clipsFirstTurn ? '0:300' : '1:0');

          final follow = jsonDecode(
            await client.callTool('get_transcript', {
              'meeting_id': meetingId,
              'cursor': first['next_cursor'],
            }),
          ) as Map<String, dynamic>;
          expect((follow['turns'] as List).map((turn) => turn['text']), [
            if (clipsFirstTurn) remaining,
            ...later,
          ]);
          expect(follow, isNot(contains('next_cursor')));
          expect(follow, isNot(contains('omitted_count')));
        },
      );
    }

    test(
      'a structured MCP reply with 100 CJK rows fits the provider input budget',
      () async {
        final payload = {'rows': List.filled(100, '界' * 190)};
        final mirror = const JsonEncoder.withIndent('  ').convert(payload);
        final server = mcp.StreamableMcpServer(
          host: '127.0.0.1',
          port: 0,
          path: '/mcp',
          serverFactory: (_) =>
              mcp.McpServer(
                const mcp.Implementation(name: 'review', version: '1'),
              )..registerTool(
                'read_detail',
                description: 'Read detail.',
                inputSchema: mcp.JsonSchema.object(),
                annotations: const mcp.ToolAnnotations(readOnlyHint: true),
                callback: (_, _) async => mcp.CallToolResult(
                  content: [mcp.TextContent(text: mirror)],
                  structuredContent: payload,
                ),
              ),
        );
        await server.start();
        addTearDown(server.stop);
        await c.mcp.addFromJson(
          jsonEncode({
            'mcpServers': {
              'review': {'url': 'http://127.0.0.1:${server.boundPort}/mcp'},
            },
          }),
        );
        await c.mcp.reconnect('review');
        expect(c.mcp.servers.single.status, McpStatus.connected);

        c.configure(offlineProvider());
        var requests = 0;
        Object? delivered;
        await c.ask(
          'Read the plugin details.',
          client: MockClient((request) async {
            if (requests++ == 0) {
              return openAiResponse(
                call('mcp__review__read_detail', {}, 'detail'),
              );
            }
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final input = body['input'] as List;
            final reply = input.singleWhere(
              (item) => item['type'] == 'function_call_output',
            );
            delivered = jsonDecode(reply['output'] as String);
            return openAiResponse(
              message('{"answer":"Finished.","citations":[]}'),
            );
          }),
        );
        final turn = c.turns.single;
        expect(turn.status.name, 'succeeded', reason: turn.reason);
        expect(requests, 2);
        expect(delivered, {'result': '${mirror.substring(0, 6000)}…'});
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
