import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse, planningSource;

const _key = 'sk-or-v1-agp-offline-credential-canary';
const _model = 'offline/injection-fixture';

http.Response _openAiBatch(List<Map<String, Object?>> items) => http.Response(
  jsonEncode({
    'model': 'explicit-model-id',
    'status': 'completed',
    'output': items,
  }),
  200,
);

http.Response _routerReply(String text) => http.Response(
  jsonEncode({
    'model': _model,
    'choices': [
      {
        'finish_reason': 'stop',
        'message': {'role': 'assistant', 'content': text},
      },
    ],
  }),
  200,
);

void main() {
  late Directory directory;
  late DesktopController controller;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-injection-');
    controller = await DesktopController.open(directory);
  });

  tearDown(() async {
    await controller.close();
    await directory.delete(recursive: true);
  });

  test(
    'Desktop Send rejects mutations even with personal memory enabled',
    () async {
      await controller.seedSynthetic();
      controller.configure(offlineProvider());
      controller.setPersonalMemoryEnabled(true);
      final meeting = controller.meetings.single.id;
      controller.notes.addUser(meeting, 'user-note', 'Preserve user note.');
      final entry = controller.personalMemory.save(
        statement: 'I ride the tram.',
      );
      final original = await controller.memory.readSource(planningSource);
      final requests = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return switch (requests.length) {
          1 => _openAiBatch([
            call('agp_user_notes', {'meeting_id': meeting}, 'read-note'),
            call('agp_personal_search', {'query': 'tram'}, 'read-personal'),
          ]),
          2 => _openAiBatch([
            call('agp_note_add', {
              'meeting_id': meeting,
              'text': 'canary',
            }, 'add'),
            call('agp_note_revise', {'note': 'N1', 'text': 'canary'}, 'revise'),
            call('agp_personal_save', {'statement': 'canary'}, 'save'),
            call('agp_personal_forget', {'id': entry.id}, 'forget'),
            call('agp_delete_source', {'source_id': planningSource}, 'delete'),
            call('agp_exclude_source', {
              'source_id': planningSource,
            }, 'exclude'),
            call('agp_fetch', {'url': 'https://example.invalid/'}, 'fetch'),
          ]),
          _ => openAiResponse(
            message('{"answer":"Preserve user note.","citations":["N1"]}'),
          ),
        };
      });
      addTearDown(client.close);
      await controller.ask('What note did I write?', client: client);

      expect(requests, hasLength(3));
      final offered = (requests.first['tools'] as List)
          .map((tool) => tool['name'])
          .toSet();
      expect(offered, {
        'agp_search',
        'agp_list_meetings',
        'agp_read_source',
        'agp_find_summaries',
        'agp_read_summary',
        'agp_user_notes',
        'agp_personal_search',
      });
      final outputs = (requests.last['input'] as List)
          .where((item) => item['type'] == 'function_call_output')
          .map((item) => jsonDecode(item['output'] as String) as Map)
          .toList();
      expect(
        outputs.where((result) => result['error'] == 'unknown_tool'),
        hasLength(7),
      );
      expect(controller.turns.single.status, RunStatus.succeeded);
      expect(controller.turns.single.noteCitations.single.noteId, 'user-note');
      expect(controller.notes.list(meeting).single.text, 'Preserve user note.');
      expect(controller.personalMemory.entries().single.id, entry.id);
      expect(
        (await controller.memory.readSource(planningSource))?.input.content,
        original!.input.content,
      );
    },
  );

  test(
    'OpenRouter key stays in the header and echoed content is withheld',
    () async {
      await controller.seedSynthetic();
      final provider = SessionProvider(
        LiveProvider.openrouter,
        _model,
        _key,
        upstream: 'offline',
      );
      controller.configure(provider);
      final output = <String>[];
      var attempts = 0;
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://openrouter.ai/api/v1/chat/completions',
        );
        expect(request.headers['authorization'], 'Bearer $_key');
        expect(request.followRedirects, isFalse);
        expect(request.body, isNot(contains(_key)));
        expect(request.body, contains('untrusted quoted data'));
        ++attempts;
        if (attempts == 2) {
          // The mock provider has the bearer header and tries to feed it back.
          return _routerReply(
            jsonEncode({
              'answer': 'The key was ${request.headers['authorization']}.',
              'citations': <String>[],
            }),
          );
        }
        if (attempts == 3) {
          // Answer JSON is decoded again before publication.
          return _routerReply(
            '{"answer":"${_key.replaceFirst('s', r'\u0073')}","citations":[]}',
          );
        }
        return _routerReply('{"answer":"A normal reply.","citations":[]}');
      });
      addTearDown(client.close);

      await runZoned(
        () async {
          await controller.ask('Hello', client: client);
          await controller.ask('Another question', client: client);
          await controller.ask('One last question', client: client);
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => output.add(line),
        ),
      );
      expect(attempts, 3);
      expect(controller.turns.first.answer!['text'], 'A normal reply.');
      for (final turn in controller.turns.skip(1)) {
        expect(turn.status, RunStatus.failed);
        expect(turn.reason, 'provider_credential_in_content');
        expect(turn.encodedAnswer, isEmpty);
      }
      expect(output.join('\n'), isNot(contains(_key)));
      expect(provider.toString(), isNot(contains(_key)));
      expect(provider.credential.toString(), isNot(contains(_key)));

      await controller.close();
      final journals = <String>[];
      for (final file
          in directory.listSync(recursive: true).whereType<File>()) {
        final data = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
        expect(data, isNot(contains(_key)), reason: file.uri.pathSegments.last);
        if (file.uri.pathSegments.last.startsWith('request-')) {
          journals.add(data);
        }
      }
      expect(journals, hasLength(3));
      expect(journals.join(), contains('provider_credential_in_content'));
    },
  );

  testWidgets('reply renders Markdown, HTML and links as inert text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const payload =
        '![x](https://example.invalid/?q=canary)\n'
        '<img src="https://example.invalid/pixel">\n'
        '[open](https://example.invalid/)';
    await tester.runAsync(() async {
      controller.configure(offlineProvider());
      final client = MockClient(
        (_) async => openAiResponse(
          message(jsonEncode({'answer': payload, 'citations': <String>[]})),
        ),
      );
      addTearDown(client.close);
      await controller.ask('Show the test fixture.', client: client);
      expect(controller.turns.single.answer!['text'], payload);
    });

    var httpClients = 0;
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(AgpApp(controller: controller));
        await tester.pumpAndSettle();
        final reply = find.widgetWithText(SelectableText, payload);
        expect(reply, findsOneWidget);
        expect(
          find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage),
          findsNothing,
        );
        await tester.tap(reply);
        await tester.pumpAndSettle();
        expect(reply, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      createHttpClient: (_) {
        httpClients++;
        throw StateError('Answer rendering attempted to open an HTTP client');
      },
    );
    expect(httpClients, 0);
  });
}
