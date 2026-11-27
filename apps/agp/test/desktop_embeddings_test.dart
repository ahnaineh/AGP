import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_embeddings.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

const _sourceId = 'synthetic-planning-transcript';

void main() {
  final installed = Platform.environment['AGP_E5_TEST_INSTALLATION'];
  final cache = Platform.environment['AGP_E5_TEST_CACHE'];

  test('bundled E5 migrates a saved off setting after relocation', () async {
    final directory = await Directory.systemTemp.createTemp('agp-e5-bundle');
    addTearDown(() => directory.delete(recursive: true));
    final workspace = await Directory(p.join(directory.path, 'workspace'))
        .create();
    final store = MemoryStore.open(
      File(p.join(workspace.path, 'memory.sqlite')),
    );
    addTearDown(store.close);
    final fixture = _FixtureEncoder();
    final disposalStarted = Completer<void>();
    final finishDisposal = Completer<void>();
    var delayDisposal = false;
    final bundle = Directory(p.join(directory.path, 'embedding-models'));
    final modelId = LinuxX64E5Bundle.manifest.id;
    await Directory(p.join(bundle.path, modelId)).create(recursive: true);
    final settings = File(p.join(workspace.path, 'embeddings.json'));

    DesktopEmbeddings open(Directory root) => DesktopEmbeddings(
      workspace,
      store,
      () => 'auto-generation',
      () => true,
      () {},
      bundledModels: root,
      openWorker: (selected) async {
        expect(selected.path, root.path);
        final worker = await fixture.open(selected);
        return (
          encoder: worker.encoder,
          close: () async {
            if (delayDisposal && !disposalStarted.isCompleted) {
              disposalStarted.complete();
              await finishDisposal.future;
            }
            await worker.close();
          },
        );
      },
    );

    expect(await settings.exists(), isFalse);
    var embeddings = open(bundle);
    addTearDown(() => embeddings.close());
    await embeddings.restore();
    await embeddings.waitForMaintenance();
    expect(embeddings.active?.complete, isTrue);
    expect(embeddings.installedPath, p.join(bundle.path, modelId));
    expect(fixture.opens, 1);
    expect(await embeddings.models.exists(), isFalse);
    expect(
      jsonDecode(await settings.readAsString()),
      isNot(contains('modelRoot')),
    );

    delayDisposal = true;
    final disposing = embeddings.disable();
    var closed = false;
    final Future<void> closing;
    try {
      await disposalStarted.future.timeout(const Duration(seconds: 5));
      closing = embeddings.close().then((_) {
        closed = true;
      });
      // Close must wait for a worker that Disable has detached but is
      // still disposing, before the workspace's database can close.
      await Future<void>.delayed(Duration.zero);
      expect(closed, isFalse);
    } finally {
      finishDisposal.complete();
      await disposing;
    }
    await closing;
    final moved = await bundle.rename(
      p.join(directory.path, 'relocated-models'),
    );
    embeddings = open(moved);
    await embeddings.restore();
    await embeddings.waitForMaintenance();
    expect(embeddings.optedIn, isTrue);
    expect(
      jsonDecode(await settings.readAsString()),
      containsPair('enabled', true),
    );
    expect(fixture.opens, 2);
    expect(embeddings.installedPath, p.join(moved.path, modelId));
    expect(embeddings.active?.generationId, 'desktop-e5-auto-generation');
  }, skip: Abi.current() != Abi.linuxX64);

  testWidgets(
    'Settings retries a failed local index without an archive change',
    (tester) async {
      late DesktopController c;
      final fixture = _FixtureEncoder()..fail = true;
      final sequence = (await tester.runAsync(() async {
        final workspace = await Directory.systemTemp.createTemp(
          'agp-index-retry-',
        );
        addTearDown(() => workspace.delete(recursive: true));
        c = await DesktopController.open(
          workspace,
          openEmbeddingWorker: fixture.open,
        );
        addTearDown(c.close);
        await c.seedSynthetic();
        await c.enableEmbeddings();
        await c.embeddings.waitForMaintenance();
        expect(c.embeddings.message, isNotNull);
        return c.memory.sequence;
      }))!;
      await tester.pumpWidget(AgpApp(controller: c));
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      final retry = find.text('Retry local indexing');
      await tester.ensureVisible(retry);
      fixture.fail = false;
      await tester.runAsync(() async {
        expect(await c.memory.sequence, sequence);
        await tester.tap(retry);
        await c.embeddings.waitForMaintenance();
      });
      await tester.pumpAndSettle();
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.active?.complete, isTrue);
      expect(retry, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    skip: Abi.current() != Abi.linuxX64,
  );

  testWidgets('automatic indexing has no manual settings', (tester) async {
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
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    for (final label in [
      'Local embeddings',
      'Enable local embeddings',
      'Test local model',
      'Advanced index controls',
      'Import offline cache',
    ]) {
      expect(find.text(label), findsNothing);
    }
  });

  test(
    'staging keeps the prior index until automatic activation after reopen',
    () async {
      final workspace = await Directory.systemTemp.createTemp('agp-e5-stage');
      final fixture = _FixtureEncoder();
      var c = await DesktopController.open(
        workspace,
        openEmbeddingWorker: fixture.open,
      );
      addTearDown(() async {
        fixture.release();
        await c.close();
      });
      await c.seedSynthetic();
      final first = (await c.memory.readSource(_sourceId))!;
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
      await c.memory.putEmbedding(
        'old-index',
        sourceId: _sourceId,
        revision: 1,
        inputHash: EmbeddingIndexStore.inputHash(first.input.content),
        vector: ProfileVector(profileId: oldProfile.id, values: [1, 0]),
      );
      await c.memory.activateEmbeddingGeneration('old-index');
      await _importCatering(c);
      expect(fixture.opens, 0);
      expect(fixture.documents, isEmpty);
      expect(await c.embeddings.capability(), isNull);

      fixture.holdNext('dinner menu');
      await c.enableEmbeddings();
      await fixture.entered;
      final stage = c.embeddings.target!;
      expect(stage.state, 'staging');
      expect(stage.indexed, 1);
      expect(stage.eligible, 2);
      expect(c.embeddings.active?.generationId, 'old-index');
      expect(c.busy, isFalse);
      final ask = _investigate(c, hybrid: false);
      fixture.release();
      await ask;

      // Interrupt a still-incomplete staging generation on close.
      fixture.holdNext('dinner menu');
      await fixture.entered;
      final closing = c.close();
      fixture.release();
      await closing;
      expect(fixture.closes, 1);

      c = await DesktopController.open(
        workspace,
        openEmbeddingWorker: fixture.open,
      );
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.active?.generationId, stage.generationId);
      expect(c.embeddings.active?.complete, isTrue);
      expect((await c.memory.embeddingCoverage('old-index')).state, 'retired');
      expect(
        fixture.documents.where((text) => text.contains('observatory')).length,
        1,
      );
    },
    skip: Abi.current() != Abi.linuxX64,
  );

  test('Ask uses stale active coverage, updates catch up, and exclusions are fenced', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-e5-update');
    final fixture = _FixtureEncoder();
    final c = await DesktopController.open(
      workspace,
      openEmbeddingWorker: fixture.open,
    );
    addTearDown(() async {
      fixture.release();
      await c.close();
    });
    await c.seedSynthetic();
    await c.enableEmbeddings();
    await c.embeddings.waitForMaintenance();
    final id = c.embeddings.active!.generationId;
    expect(c.embeddings.active?.complete, isTrue);

    fixture.holdNext('dinner menu');
    await _importCatering(c);
    await fixture.entered;
    expect(c.embeddings.building, isTrue);
    expect(c.embeddings.active?.indexed, 1);
    expect(c.embeddings.active?.eligible, 2);
    final ask = _investigate(
      c,
      hybrid: true,
      indexed: 1,
      readPendingSource: true,
    );
    fixture.release();
    await ask;
    await c.embeddings.waitForMaintenance();
    expect(c.embeddings.active?.generationId, id);
    expect(c.embeddings.active?.indexed, 2);
    expect(c.embeddings.active?.complete, isTrue);

    fixture.holdNext('obsolete correction');
    await c.importTranscript(
      meeting: c.meetings.single,
      sourceId: 'zz-catering',
      revision: 2,
      text: 'An obsolete correction about catering.',
      reason: 'Fixture correction',
    );
    await fixture.entered;
    await c.memory.excludeSource(
      'zz-catering',
      operationId: 'exclude-catering',
    );
    fixture.release();
    await c.embeddings.waitForMaintenance();
    expect(c.embeddings.message, isNull);
    expect(c.embeddings.active?.indexed, 1);
    expect(c.embeddings.active?.eligible, 1);
    await _investigate(c, hybrid: true, indexed: 1);

    // This lifecycle write bypasses the import hook and occurs when idle.
    final observed = Completer<void>();
    void onCoverage() {
      if (c.embeddings.active?.eligible == 0 && !observed.isCompleted) {
        observed.complete();
      }
    }

    c.addListener(onCoverage);
    await c.memory.excludeSource(_sourceId, operationId: 'exclude-planning');
    await observed.future.timeout(const Duration(seconds: 6));
    c.removeListener(onCoverage);
    expect(await c.embeddings.capability(), isNull);
    expect(c.embeddings.active?.complete, isTrue);
  }, skip: Abi.current() != Abi.linuxX64);

  test(
    'index error preserves coverage, and advanced controls pause and retry',
    () async {
      final workspace = await Directory.systemTemp.createTemp('agp-e5-error');
      final fixture = _FixtureEncoder();
      final c = await DesktopController.open(
        workspace,
        openEmbeddingWorker: fixture.open,
      );
      addTearDown(c.close);
      await c.seedSynthetic();
      await c.enableEmbeddings();
      await c.embeddings.waitForMaintenance();

      c.embeddings.pause();
      await _importCatering(c);
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.status, contains('paused'));
      expect(fixture.documents, hasLength(1));

      fixture.fail = true;
      c.embeddings.resume();
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.status, contains('needs attention'));
      expect(c.embeddings.building, isFalse);
      expect(c.embeddings.active?.indexed, 1);
      expect(await c.embeddings.capability(), isNotNull);

      fixture.fail = false;
      c.embeddings.resume();
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.active?.complete, isTrue);
    },
    skip: Abi.current() != Abi.linuxX64,
  );

  test(
    'installed native E5 indexes automatically across import and restart',
    () async {
      final workspace = await Directory.systemTemp.createTemp('agp-e5-native');
      var c = await DesktopController.open(workspace);
      addTearDown(() => c.close());
      await c.seedSynthetic();
      expect(await c.embeddings.capability(), isNull);
      expect(await c.embeddings.models.exists(), isFalse);

      await c.enableEmbeddings(
        cache: installed == null ? Directory(cache!) : null,
        installedModels: installed == null ? null : Directory(installed),
      );
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.message, isNull);
      expect(c.embeddings.active?.indexed, 1);
      final id = c.embeddings.active!.generationId;
      if (installed != null) {
        expect(await c.embeddings.models.exists(), isFalse);
      }

      final started = Completer<void>();
      void onBuild() {
        if (c.embeddings.building && !started.isCompleted) started.complete();
      }

      c.addListener(onBuild);
      await _importCatering(c);
      await started.future.timeout(const Duration(seconds: 20));
      c.removeListener(onBuild);
      await _investigate(c, hybrid: true, indexed: 1);
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.active?.indexed, 2);
      expect(c.embeddings.active?.generationId, id);

      final first = (await c.memory.readSource(_sourceId))!;
      await c.importTranscript(
        meeting: c.meetings.single,
        sourceId: _sourceId,
        revision: 2,
        text: '${first.input.content} Jon confirmed the room reservation.',
        reason: 'Confirm the reservation in the next revision',
      );
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.active?.complete, isTrue);
      expect(c.embeddings.active?.generationId, id);

      await c.close();
      c = await DesktopController.open(workspace);
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.active?.generationId, id);
      expect(c.embeddings.serving, isTrue);
      await _investigate(c, hybrid: true, revision: 2, indexed: 2);

      await c.disableEmbeddings();
      await c.close();
      c = await DesktopController.open(workspace);
      expect(c.embeddings.installed, isTrue);
      expect(c.embeddings.optedIn, isFalse);
      expect(c.embeddings.enabled, isFalse);
      expect(c.embeddings.active?.generationId, id);
      await _investigate(c, hybrid: false, revision: 2);
    },
    skip: installed == null && cache == null
        ? 'Set AGP_E5_TEST_INSTALLATION or AGP_E5_TEST_CACHE'
        : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> _importCatering(DesktopController c) => c.importTranscript(
  meeting: c.meetings.single,
  sourceId: 'zz-catering',
  revision: 1,
  text: 'Leila will arrange the dinner menu and the vegetarian meals.',
);

final class _FixtureEncoder implements ChunkEmbeddingEncoder {
  @override
  final profile = EmbeddingProfile(
    modelArtifact: 'Fixture encoder',
    modelRevision: '1',
    runtime: 'test',
    quantization: 'none',
    dimensions: 2,
    normalization: 'unit',
    preprocessing: 'test',
    queryInstruction: '',
    documentInstruction: '',
    chunking: ChunkingProfile(
      tokenizer: 'fixture',
      inputFormat: 'fixture',
      maxTokens: 8,
    ),
  );

  int opens = 0;
  int closes = 0;
  bool fail = false;
  final documents = <String>[];
  String? _holdText;
  Completer<void>? _entered;
  Completer<void>? _release;

  Future<DesktopEmbeddingWorker> open(Directory _) async {
    opens++;
    return (
      encoder: this,
      close: () async {
        closes++;
      },
    );
  }

  void holdNext(String substring) {
    _holdText = substring;
    _entered = Completer<void>();
    _release = Completer<void>();
  }

  Future<void> get entered =>
      _entered!.future.timeout(const Duration(seconds: 8));

  void release() {
    final gate = _release;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @override
  Future<PreparedEmbeddingInput> prepareDocument(String text) async =>
      PreparedEmbeddingInput(
        text: text,
        tokenCount: 2,
        tokenizer: 'fixture',
        inputFormat: 'fixture',
      );

  @override
  Future<ChunkEncoding> encodePreparedDocument(
    PreparedEmbeddingInput input,
  ) async {
    if (_holdText case final text? when input.text.contains(text)) {
      _holdText = null;
      _entered!.complete();
      await _release!.future;
    }
    if (fail) throw StateError('Synthetic encoding error');
    documents.add(input.text);
    return ChunkEncoding(
      vector: await encodeQuery(input.text),
      preparedHash: input.hash,
      tokenCount: input.tokenCount,
      truncated: false,
    );
  }

  @override
  Future<ProfileVector> encodeDocument(String text) async =>
      (await encodePreparedDocument(await prepareDocument(text))).vector;

  @override
  Future<ProfileVector> encodeQuery(String text) async =>
      ProfileVector(profileId: profile.id, values: [1, 0]);
}

Future<void> _investigate(
  DesktopController controller, {
  required bool hybrid,
  int revision = 1,
  int indexed = 2,
  bool readPendingSource = false,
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
    Map<String, dynamic> toolOutput() =>
        jsonDecode(((body['input'] as List).last as Map)['output'] as String)
            as Map<String, dynamic>;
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
      expect((output['coverage'] as Map)['indexed'], indexed);
      final hits = output['hits'] as List;
      expect((hits.first as Map)['source'], {
        'type': 'source',
        'id': _sourceId,
        'revision': revision,
      });
      item = call('agp_search_passages', {
        'query': readPendingSource ? 'vegetarian meals' : 'telescope room',
      });
    } else if (readPendingSource && step == 3) {
      final hits = toolOutput()['hits'] as List;
      expect(
        hits.map((hit) => (hit as Map)['source'] as Map),
        contains(containsPair('id', 'zz-catering')),
      );
      // The final answer still cites the planning source.
      item = {
        ...call('agp_search_passages', {'query': 'telescope room'}),
        'call_id': 'planning-passage',
      };
    } else {
      item = message;
    }
    return http.Response(
      jsonEncode({
        'model': 'offline-fixture',
        'status': 'completed',
        'usage': {'input_tokens': 3000, 'output_tokens': 140},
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
  expect(requests, readPendingSource ? 6 : (hybrid ? 5 : 4));
}
