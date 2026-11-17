import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> call(String name, Map<String, Object?> args, String id) =>
    {
      'type': 'function_call',
      'status': 'completed',
      'name': name,
      'call_id': id,
      'arguments': jsonEncode(args),
    };
Map<String, Object?> message(String text) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {'type': 'output_text', 'text': text},
  ],
};
const answer =
    '{"text":"The room booking is assigned to Jon; invitations are undecided.","evidence":[{"id":"synthetic-planning-transcript","revision":1}]}';

void main() {
  late Directory dir;
  late DesktopController c;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-desktop-test-');
    c = await DesktopController.open(dir);
  });
  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });

  for (final provider in LiveProvider.values) {
    test(
      'offline ${provider.name}: desktop → assistant → memory → exact citation → restart',
      () async {
        await c.seedSynthetic();
        c.configure(
          SessionProvider(provider, 'explicit-model-id', 'OFFLINE-ONLY-SECRET'),
        );
        var requests = 0;
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (provider == LiveProvider.openai) {
            expect(body['model'], 'explicit-model-id');
            expect(body.containsKey('reasoning'), false);
            expect(
              request.headers['authorization'],
              'Bearer OFFLINE-ONLY-SECRET',
            );
          } else {
            expect(
              request.url.path.endsWith('/explicit-model-id:generateContent'),
              true,
            );
            expect(request.headers['x-goog-api-key'], 'OFFLINE-ONLY-SECRET');
          }
          final n = requests++;
          final Object item = switch (n) {
            0 => call('memory_search', {
              'query': 'Read the original planning evidence.',
            }, 'delegate'),
            1 => call('agp_find_sources', {'query': 'observatory'}, 'find'),
            2 => call('agp_read_source', {
              'id': 'synthetic-planning-transcript',
              'revision': 1,
            }, 'read'),
            3 || 4 => message(answer),
            _ => throw StateError('Unexpected extra request'),
          };
          if (provider == LiveProvider.openai) {
            return http.Response(
              jsonEncode({
                'model': 'explicit-model-id',
                'status': 'completed',
                'output': [item],
              }),
              200,
            );
          }
          final value = item as Map<String, Object?>;
          final part = value['type'] == 'function_call'
              ? {
                  'functionCall': {
                    'name': value['name'],
                    'args': jsonDecode(value['arguments']! as String),
                  },
                }
              : {'text': answer};
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'role': 'model',
                    'parts': [part],
                  },
                  'finishReason': 'STOP',
                },
              ],
            }),
            200,
          );
        });
        await c.ask(
          'What was approved and what remains undecided?',
          client: client,
        );
        expect(
          c.turns.single.status,
          RunStatus.succeeded,
          reason: c.turns.single.reason,
        );
        expect(requests, 5);
        final saved = c.turns.single.answer!;
        expect(saved['text'], contains('Jon'));
        final ref = SourceRef.fromJson(
          (saved['evidence'] as List<dynamic>).single as Map<String, dynamic>,
        );
        await c.inspectCitation(ref);
        expect(c.selectedSource!.input.content, contains('SYNTHETIC'));
        final meeting = c.meetings.single;
        await c.importTranscript(
          meeting: meeting,
          sourceId: ref.sourceId,
          revision: 2,
          text: 'SYNTHETIC correction: invitations are now approved.',
          reason: 'User correction',
        );
        expect((await c.memory.readSource(ref.sourceId))!.input.revision, 2);
        await c.inspectCitation(ref);
        expect(
          c.selectedSource!.input.revision,
          1,
        ); // exact historic evidence retained
        await c.close();
        c = await DesktopController.open(dir);
        expect(c.configuration, isNull);
        expect(c.turns.single.status, RunStatus.succeeded);
        expect(c.turns.single.answer!['evidence'], saved['evidence']);
        expect(
          (await c.memory.findSources('invitations')).single.input.revision,
          2,
        );
        for (final file in dir.listSync().whereType<File>()) {
          expect(
            latin1
                .decode(file.readAsBytesSync())
                .contains('OFFLINE-ONLY-SECRET'),
            false,
            reason: 'Credential persisted in ${file.path}',
          );
        }
        client.close();
      },
    );
  }

  test(
    'import rejects identity/revision conflicts and keeps canonical metadata',
    () async {
      await c.seedSynthetic();
      final m = c.meetings.single;
      await expectLater(
        c.importTranscript(
          meeting: m,
          sourceId: 'synthetic-planning-transcript',
          revision: 3,
          text: 'bad revision',
          reason: 'test',
        ),
        throwsArgumentError,
      );
      await expectLater(
        c.importTranscript(
          meeting: Meeting(
            id: m.id,
            title: 'changed',
            startedAt: m.startedAt,
            timezone: m.timezone,
          ),
          sourceId: 'new',
          revision: 1,
          text: 'text',
        ),
        throwsA(isA<MemoryException>()),
      );
      expect((await c.memory.listSources(meetingId: m.id)).length, 1);
      expect((await c.memory.listMeetings()).single.title, m.title);
      await expectLater(
        c.importTranscript(
          meeting: m,
          sourceId: 'too-long',
          revision: 1,
          text: 'a' * 12001,
        ),
        throwsArgumentError,
      );
    },
  );

  test('cancellation retains terminal status and makes no retry', () async {
    c.configure(
      SessionProvider(
        LiveProvider.openai,
        'explicit-model-id',
        'OFFLINE-ONLY-SECRET',
      ),
    );
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    var requests = 0;
    final client = MockClient((request) {
      requests++;
      entered.complete();
      return response.future;
    });
    final pending = c.ask('A question', client: client);
    await entered.future;
    c.cancel();
    await pending;
    expect(c.turns.single.status, RunStatus.cancelled);
    expect(requests, 1);
    response.complete(http.Response('{}', 200));
    client.close();
  });

  test('provider failure is durable, redacted, and not retried', () async {
    c.configure(
      SessionProvider(
        LiveProvider.openai,
        'explicit-model-id',
        'OFFLINE-ONLY-SECRET',
      ),
    );
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response('OFFLINE-ONLY-SECRET', 401);
    });
    await c.ask('A question', client: client);
    expect(c.turns.single.status, RunStatus.failed);
    expect(c.turns.single.reason, isNot(contains('SECRET')));
    expect(requests, 1);
    client.close();
  });

  test(
    'startup recovers interrupted and cancels queued work without dispatch',
    () async {
      final chat = c.chat;
      final writer = await chat.acquireWriter('test-crash');
      await chat.submit(
        writer,
        branchId: DesktopController.branch,
        expectedVersion: (await chat.branchHead(DesktopController.branch))
            .version,
        submissionId: 'crash-submit',
        runId: 'crashed-run',
        text: 'crash question',
      );
      await chat.startRun(writer, 'crashed-run');
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.turns.single.status, RunStatus.interrupted);
      final writer2 = await c.chat.acquireWriter('test-queue');
      await c.chat.submit(
        writer2,
        branchId: DesktopController.branch,
        expectedVersion: (await c.chat.branchHead(DesktopController.branch))
            .version,
        submissionId: 'queued-submit',
        runId: 'queued-run',
        text: 'queued question',
      );
      await c.close();
      c = await DesktopController.open(dir);
      expect(c.turns.last.status, RunStatus.cancelled);
    },
  );

  test(
    'source mutation during generation suppresses stale answer release',
    () async {
      await c.seedSynthetic();
      c.configure(
        SessionProvider(
          LiveProvider.openai,
          'explicit-model-id',
          'OFFLINE-ONLY-SECRET',
        ),
      );
      final entered = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((_) {
        entered.complete();
        return response.future;
      });
      final pending = c.ask('Question about current evidence', client: client);
      await entered.future;
      await c.memory.ingestMeetingSource(
        c.meetings.single,
        SourceInput(
          eventId: 'external-correction',
          sourceId: 'synthetic-planning-transcript',
          revision: 2,
          kind: SourceKind.transcript,
          content: 'SYNTHETIC corrected evidence',
          recordedAt: c.meetings.single.startedAt,
          ingestedAt: DateTime.now().toUtc(),
          meetingId: c.meetings.single.id,
          finalized: true,
          reason: 'Concurrent correction',
        ),
      );
      response.complete(
        http.Response(
          jsonEncode({
            'model': 'explicit-model-id',
            'status': 'completed',
            'output': [message('{"text":"stale answer","evidence":[]}')],
          }),
          200,
        ),
      );
      await pending;
      expect(c.turns.single.status, RunStatus.failed);
      expect(c.turns.single.reason, 'stale_context_retry');
      expect(c.turns.single.encodedAnswer, isEmpty);
      client.close();
    },
  );

  test(
    'desktop enforces the shared eight-request budget across delegation',
    () async {
      c.configure(
        SessionProvider(
          LiveProvider.openai,
          'explicit-model-id',
          'OFFLINE-ONLY-SECRET',
        ),
      );
      var requests = 0;
      final client = MockClient((_) async {
        final n = requests++;
        expect(requests, lessThanOrEqualTo(8));
        return http.Response(
          jsonEncode({
            'model': 'explicit-model-id',
            'status': 'completed',
            'output': [
              n == 0
                  ? call('memory_search', {'query': 'Investigate'}, 'delegate')
                  : call('agp_find_sources', {'query': 'missing'}, 'find-$n'),
            ],
          }),
          200,
        );
      });
      await c.ask('Investigate', client: client);
      expect(requests, 8);
      expect(c.turns.single.status, RunStatus.failed);
      expect(c.turns.single.encodedAnswer, isEmpty);
      client.close();
    },
  );

  test('exit cancels in-flight generation before releasing stores', () async {
    c.configure(
      SessionProvider(
        LiveProvider.openai,
        'explicit-model-id',
        'OFFLINE-ONLY-SECRET',
      ),
    );
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((_) {
      entered.complete();
      return response.future;
    });
    final pending = c.ask('In flight', client: client);
    await entered.future;
    await c.close();
    await pending;
    response.complete(http.Response('{}', 200));
    client.close();
    c = await DesktopController.open(dir);
    expect(c.turns.single.status, RunStatus.cancelled);
  });

  testWidgets('transcript import dialog persists evidence and closes safely', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.tap(find.text('Import text'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Meeting title'),
      'UI synthetic import',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Transcript text'),
      'SYNTHETIC UI-import evidence. Launch remains undecided.',
    );
    // Await the form's actual async submit handler under real I/O scheduling.
    final submit = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Import'))
        .onPressed!;
    await tester.runAsync(() async {
      await (Function.apply(submit, const []) as Future<void>);
    });
    await tester.pumpAndSettle();
    expect(c.meetings.single.title, 'UI synthetic import');
    expect(c.selectedSource!.input.content, contains('SYNTHETIC UI-import'));
    expect(find.text('Import transcript text'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('provider UI connects and disconnects without any request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(AgpApp(controller: c));
    await tester.tap(find.text('Connect provider'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Exact model ID from your provider'),
      'offline-openai',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'API key (session only)'),
      'OFFLINE-ONLY-SECRET',
    );
    await tester.tap(find.text('Connect for this session'));
    await tester.pumpAndSettle();
    expect(c.configuration!.modelId, 'offline-openai');
    expect(c.turns, isEmpty);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(c.configuration, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'real shell displays durable synthetic evidence and independent-question boundary',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(c.seedSynthetic);
      await tester.pumpWidget(AgpApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.text('Meetings & evidence'), findsOneWidget);
      expect(
        find.textContaining('SYNTHETIC EXPLORATION FIXTURE'),
        findsNWidgets(2),
      );
      expect(
        find.textContaining('cross-turn context is not connected'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Send'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
