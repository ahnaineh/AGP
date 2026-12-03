import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_embeddings.dart';
import 'package:agp/main.dart';
import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Gives each model profile its own index identity, as real models do.
final class _ModelFixture {
  final opened = <String>[];
  final documents = <String, List<String>>{};
  Completer<void>? closeStarted;
  Completer<void>? holdClose;

  Future<DesktopEmbeddingWorker> open(
    Directory _,
    EmbeddingModelProfile model,
  ) async {
    opened.add(model.id);
    final encoder = _Encoder(
      model.id,
      documents.putIfAbsent(model.id, () => []),
    );
    return (
      encoder: encoder,
      close: () async {
        // Like the native queue: new work is refused once closing starts.
        encoder.closed = true;
        closeStarted?.complete();
        await holdClose?.future;
      },
    );
  }
}

final class _Encoder implements ChunkEmbeddingEncoder {
  _Encoder(String model, this.documents)
    : profile = EmbeddingProfile(
        modelArtifact: model,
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

  @override
  final EmbeddingProfile profile;
  final List<String> documents;
  bool closed = false;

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
  Future<ProfileVector> encodeQuery(String text) async {
    if (closed) throw StateError('E5 queue is closing');
    return ProfileVector(profileId: profile.id, values: [1, 0]);
  }
}

Future<void> _fakeDownload(DesktopEmbeddings embeddings) async {
  // Presence only; the fixture opener never reads model files.
  await embeddings.modelStore
      .directoryFor(EmbeddingModels.e5Base)
      .create(recursive: true);
  await embeddings.refreshDownloads();
}

Future<DesktopController> _openIndexed(
  Directory workspace,
  _ModelFixture fixture,
) async {
  final c = await DesktopController.open(
    workspace,
    openEmbeddingWorker: fixture.open,
  );
  await c.seedSynthetic();
  await c.enableEmbeddings();
  await c.embeddings.waitForMaintenance();
  expect(c.embeddings.active?.complete, isTrue);
  await _fakeDownload(c.embeddings);
  return c;
}

void main() {
  test('an answer started before a switch falls back to keywords', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-model-ask');
    addTearDown(() => workspace.delete(recursive: true));
    final c = await _openIndexed(workspace, _ModelFixture());
    addTearDown(c.close);
    // The answer captures its scorer before the switch.
    final scores = (await c.embeddings.semanticScores())!;
    expect(await scores('observatory'), isNotNull);
    await c.embeddings.selectModel(EmbeddingModels.e5Base);
    expect(await scores('observatory'), isNull);
    await c.embeddings.waitForMaintenance();
    expect(await scores('observatory'), isNull);
    expect(
      await (await c.embeddings.semanticScores())!('observatory'),
      isNotNull,
    );
  }, skip: !DesktopX64E5Bundle.supported);

  test('closing during a switch waits for it and keeps the choice', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-model-close');
    addTearDown(() => workspace.delete(recursive: true));
    final fixture = _ModelFixture();
    final c = await _openIndexed(workspace, fixture);
    fixture.closeStarted = Completer<void>();
    final hold = fixture.holdClose = Completer<void>();
    final selecting = c.embeddings.selectModel(EmbeddingModels.e5Base);
    await fixture.closeStarted!.future;
    final closing = c.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    hold.complete();
    await selecting;
    await closing;
    final settings = File(p.join(workspace.path, 'embeddings.json'));
    expect(
      jsonDecode(await settings.readAsString()),
      containsPair('model', 'multilingual-e5-base'),
    );
    // A selection after close has started is refused.
    await c.embeddings.selectModel(EmbeddingModels.e5Small);
    expect(
      jsonDecode(await settings.readAsString()),
      containsPair('model', 'multilingual-e5-base'),
    );
  }, skip: !DesktopX64E5Bundle.supported);

  test('delete and select of one model run one at a time', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-model-race');
    addTearDown(() => workspace.delete(recursive: true));
    final c = await _openIndexed(workspace, _ModelFixture());
    addTearDown(c.close);
    final deleting = c.embeddings.deleteModel(EmbeddingModels.e5Base);
    final selecting = c.embeddings.selectModel(EmbeddingModels.e5Base);
    await deleting;
    await expectLater(selecting, throwsStateError);
    expect(c.embeddings.model, EmbeddingModels.e5Small);
    expect(c.embeddings.isDownloaded(EmbeddingModels.e5Base), isFalse);
    final settings = File(p.join(workspace.path, 'embeddings.json'));
    expect(
      jsonDecode(await settings.readAsString()),
      containsPair('model', 'multilingual-e5-small'),
    );
  }, skip: !DesktopX64E5Bundle.supported);

  test(
    'switching models rebuilds the index and persists across restart',
    () async {
      final workspace = await Directory.systemTemp.createTemp('agp-model-pick');
      addTearDown(() => workspace.delete(recursive: true));
      final fixture = _ModelFixture();
      var c = await DesktopController.open(
        workspace,
        openEmbeddingWorker: fixture.open,
      );
      await c.seedSynthetic();
      await c.enableEmbeddings();
      await c.embeddings.waitForMaintenance();
      final small = c.embeddings.active!;
      expect(small.complete, isTrue);
      expect(small.indexed, 1);
      expect(c.embeddings.model, EmbeddingModels.e5Small);
      expect(c.embeddings.activeModel, 'multilingual-e5-small');

      // A model that is not downloaded cannot be selected.
      await expectLater(
        c.embeddings.selectModel(EmbeddingModels.bgeM3),
        throwsStateError,
      );
      await _fakeDownload(c.embeddings);
      expect(c.embeddings.isDownloaded(EmbeddingModels.e5Base), isTrue);

      await c.embeddings.selectModel(EmbeddingModels.e5Base);
      expect(c.embeddings.model, EmbeddingModels.e5Base);
      // Until the new index is ready, the old vectors are not compared with
      // e5-base queries. The old index stays; keyword search covers retrieval.
      expect(c.embeddings.active?.generationId, small.generationId);
      expect(await c.embeddings.semanticScores(), isNull);
      await c.embeddings.waitForMaintenance();
      final base = c.embeddings.active!;
      expect(base.generationId, isNot(small.generationId));
      expect(base.complete, isTrue);
      expect(base.indexed, 1);
      expect(c.embeddings.activeModel, 'multilingual-e5-base');
      expect(fixture.opened, ['multilingual-e5-small', 'multilingual-e5-base']);
      expect(
        (await c.memory.embeddingCoverage(small.generationId)).state,
        'retired',
      );
      expect(await c.embeddings.semanticScores(), isNotNull);
      final settings = File(p.join(workspace.path, 'embeddings.json'));
      expect(
        jsonDecode(await settings.readAsString()),
        containsPair('model', 'multilingual-e5-base'),
      );
      await c.close();

      // The choice survives a restart and the matching index is kept.
      c = await DesktopController.open(
        workspace,
        openEmbeddingWorker: fixture.open,
      );
      addTearDown(c.close);
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.model, EmbeddingModels.e5Base);
      expect(c.embeddings.isDownloaded(EmbeddingModels.e5Base), isTrue);
      expect(c.embeddings.active?.generationId, base.generationId);
      expect(fixture.opened.last, 'multilingual-e5-base');
      expect(fixture.documents['multilingual-e5-base']!, hasLength(1));

      // The selected model cannot be deleted; the bundled one never can.
      await c.embeddings.deleteModel(EmbeddingModels.e5Base);
      expect(c.embeddings.isDownloaded(EmbeddingModels.e5Base), isTrue);
      await c.embeddings.selectModel(EmbeddingModels.e5Small);
      await c.embeddings.deleteModel(EmbeddingModels.e5Base);
      expect(c.embeddings.isDownloaded(EmbeddingModels.e5Base), isFalse);
      await c.embeddings.waitForMaintenance();
      expect(c.embeddings.activeModel, 'multilingual-e5-small');
    },
    skip: !DesktopX64E5Bundle.supported,
  );

  testWidgets('Settings lists models with size, state and actions', (
    tester,
  ) async {
    final controller = (await tester.runAsync(() async {
      final workspace = await Directory.systemTemp.createTemp('agp-model-ui');
      addTearDown(() => workspace.delete(recursive: true));
      final controller = await DesktopController.open(
        workspace,
        openEmbeddingWorker: _ModelFixture().open,
      );
      addTearDown(controller.close);
      await _fakeDownload(controller.embeddings);
      await Directory(
        '${controller.embeddings.modelStore.directoryFor(EmbeddingModels.bgeM3).path}.partial',
      ).create(recursive: true);
      await controller.embeddings.refreshDownloads();
      return controller;
    }))!;
    await tester.pumpWidget(AgpApp(controller: controller));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Embedding model'));
    await tester.tap(find.text('Embedding model'));
    await tester.pumpAndSettle();
    expect(find.text('135 MB · Built in · 384 dimensions'), findsOneWidget);
    expect(find.text('296 MB · Downloaded · 768 dimensions'), findsOneWidget);
    expect(
      find.text('586 MB · Partly downloaded · 1024 dimensions'),
      findsOneWidget,
    );
    expect(find.text('Resume'), findsOneWidget);
    final discard = find.byKey(const ValueKey('embedding-discard-bge-m3'));
    await tester.ensureVisible(discard);
    await tester.runAsync(() async {
      await tester.tap(discard);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(controller.embeddings.hasPartial(EmbeddingModels.bgeM3), isFalse);
    expect(
      find.text('586 MB · Not downloaded · 1024 dimensions'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('embedding-download-bge-m3')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('embedding-delete-multilingual-e5-base')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('embedding-download-multilingual-e5-small')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('embedding-delete-multilingual-e5-small')),
      findsNothing,
    );
    final row = find.byKey(
      const ValueKey('embedding-model-multilingual-e5-base'),
    );
    await tester.ensureVisible(row);
    await tester.runAsync(() async {
      await tester.tap(row);
      while (controller.embeddings.model != EmbeddingModels.e5Base ||
          controller.embeddings.switching) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(controller.embeddings.model, EmbeddingModels.e5Base);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, skip: !DesktopX64E5Bundle.supported);
}
