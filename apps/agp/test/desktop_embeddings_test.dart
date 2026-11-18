import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _sourceId = 'synthetic-planning-transcript';

void main() {
  final cache = Platform.environment['AGP_E5_TEST_CACHE'];

  testWidgets('desktop exposes the offline opt-in with a fresh workspace', (
    tester,
  ) async {
    final controller = (await tester.runAsync(() async {
      final workspace = await Directory.systemTemp.createTemp(
        'agp-embedding-ui',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final controller = await DesktopController.open(workspace);
      addTearDown(controller.close);
      return controller;
    }))!;
    await tester.pumpWidget(AgpApp(controller: controller));
    expect(find.textContaining('Local embeddings off'), findsOneWidget);
    await tester.tap(find.byTooltip('Local embeddings'));
    await tester.pumpAndSettle();
    expect(find.text('Local semantic retrieval'), findsOneWidget);
    expect(find.text('Import offline cache'), findsOneWidget);
    expect(find.text('Build E5 index'), findsNothing);
    expect(controller.embeddings.models.existsSync(), isFalse);
  }, skip: Abi.current() != Abi.linuxX64);

  test(
    'cached native E5 resumes, switches, and serves the desktop mixed agent',
    () async {
      final workspace = await Directory.systemTemp.createTemp('agp-embedding');
      var c = await DesktopController.open(workspace);
      addTearDown(() async {
        await c.close();
        await workspace.delete(recursive: true);
      });
      await c.seedSynthetic();
      expect(await c.embeddings.capability(), isNull);
      expect(await c.embeddings.models.exists(), isFalse);

      final oldProfile = EmbeddingProfile(
        modelArtifact: 'Synthetic prior encoder',
        modelRevision: '1',
        runtime: 'test',
        quantization: 'none',
        dimensions: 2,
        normalization: 'unit',
        preprocessing: 'test',
        queryInstruction: '',
        documentInstruction: '',
      );
      await c.memory.createEmbeddingGeneration('old-index', oldProfile);
      final first = (await c.memory.readSource(_sourceId))!;
      await c.memory.putEmbedding(
        'old-index',
        sourceId: _sourceId,
        revision: 1,
        inputHash: EmbeddingIndexStore.inputHash(first.input.content),
        vector: ProfileVector(profileId: oldProfile.id, values: [1, 0]),
      );
      await c.memory.activateEmbeddingGeneration('old-index');
      await c.importTranscript(
        meeting: c.meetings.single,
        sourceId: 'synthetic-catering',
        revision: 1,
        text: 'Leila will arrange the dinner menu and the vegetarian meals.',
      );

      await c.enableEmbeddings(cache: Directory(cache!));
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.enabled, isTrue);
      expect(c.embeddings.activeModel, oldProfile.modelArtifact);
      expect(await c.embeddings.capability(), isNull);
      void pauseAfterOneSource() {
        if (c.embeddings.target?.indexed == 1) c.cancel();
      }

      c.addListener(pauseAfterOneSource);
      await c.buildEmbeddings();
      c.removeListener(pauseAfterOneSource);
      expect(c.embeddings.message, contains('paused'));
      final stage = c.embeddings.target!;
      expect(stage.state, 'staging');
      expect(stage.indexed, 1);
      expect(stage.eligible, 2);
      expect(await c.embeddings.capability(), isNull);

      await c.close();
      c = await DesktopController.open(workspace);
      expect(c.embeddings.target?.generationId, stage.generationId);
      expect(c.embeddings.target?.indexed, 1);
      await c.buildEmbeddings();
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.canActivate, isTrue);
      expect(c.embeddings.active?.generationId, 'old-index');
      await c.activateEmbeddings();
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.serving, isTrue);
      expect(c.embeddings.active?.generationId, stage.generationId);
      expect((await c.memory.embeddingCoverage('old-index')).state, 'retired');
      await _investigate(c, hybrid: true);

      final meeting = c.meetings.single;
      await c.importTranscript(
        meeting: meeting,
        sourceId: _sourceId,
        revision: 2,
        text: first.input.content,
        reason: 'Confirm current revision coverage',
      );
      expect(c.embeddings.active?.indexed, 1);
      expect(c.embeddings.active?.eligible, 2);
      expect(c.embeddings.canBuild, isTrue);
      expect(c.embeddings.canActivate, isFalse);
      await c.buildEmbeddings();
      expect(c.embeddings.active?.complete, isTrue);
      expect(c.embeddings.active?.generationId, stage.generationId);

      await c.close();
      c = await DesktopController.open(workspace);
      expect(c.embeddings.serving, isTrue);
      await c.disableEmbeddings();
      expect(c.embeddings.active?.generationId, stage.generationId);
      expect(await c.embeddings.capability(), isNull);
      await c.close();
      c = await DesktopController.open(workspace);
      expect(c.embeddings.installed, isTrue);
      expect(c.embeddings.optedIn, isFalse);
      expect(c.embeddings.enabled, isFalse);
      await _investigate(c, hybrid: false, revision: 2);
    },
    skip: cache == null
        ? 'Set AGP_E5_TEST_CACHE to a pinned local cache'
        : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> _investigate(
  DesktopController controller, {
  required bool hybrid,
  int revision = 1,
}) async {
  Map<String, Object?> call(String name, Map<String, Object?> args) => {
    'type': 'function_call',
    'status': 'completed',
    'name': name,
    'call_id': name,
    'arguments': jsonEncode(args),
  };
  final answer = jsonEncode({
    'text': 'Jon will book the telescope room.',
    'evidence': [
      {'id': _sourceId, 'revision': revision},
    ],
  });
  final message = {
    'type': 'message',
    'role': 'assistant',
    'status': 'completed',
    'content': [
      {'type': 'output_text', 'text': answer},
    ],
  };

  controller.configure(
    SessionProvider(LiveProvider.openai, 'offline-fixture', 'unused'),
  );
  var requests = 0;
  final client = MockClient((request) async {
    final body = jsonDecode(request.body) as Map;
    final names = (body['tools'] as List).map((tool) => (tool as Map)['name']);
    final step = requests++;
    final Map<String, Object?> item;
    if (step == 0) {
      item = call('memory_search', {
        'query': 'Find the room reservation owner',
      });
    } else if (step == 1) {
      expect(names, contains('agp_search_passages'));
      expect(names.contains('agp_retrieve_sources'), hybrid);
      item = hybrid
          ? call('agp_retrieve_sources', {
              'query': 'astronomy venue reservation',
            })
          : call('agp_search_passages', {'query': 'telescope room'});
    } else if (hybrid && step == 2) {
      final output = jsonDecode(
        ((body['input'] as List).last as Map)['output'] as String,
      ) as Map;
      expect(output['mode'], 'hybrid');
      expect((output['coverage'] as Map)['indexed'], 2);
      final hits = output['hits'] as List;
      expect((hits.first as Map)['source'], {
        'type': 'source',
        'id': _sourceId,
        'revision': revision,
      });
      item = call('agp_search_passages', {'query': 'telescope room'});
    } else {
      item = message;
    }
    return http.Response(
      jsonEncode({
        'model': 'offline-fixture',
        'status': 'completed',
        'output': [item],
      }),
      200,
    );
  });
  try {
    await controller.ask('Who will book the telescope room?', client: client);
  } finally {
    client.close();
  }
  expect(
    controller.turns.last.status,
    RunStatus.succeeded,
    reason: controller.turns.last.reason,
  );
  expect(requests, hybrid ? 5 : 4);
}
