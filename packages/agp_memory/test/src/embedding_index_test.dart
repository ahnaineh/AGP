import 'dart:convert';
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import '../../example/synthetic_encoder.dart';

SourceInput source(
  String id, {
  int revision = 1,
  String content = 'launch Friday',
  int day = 1,
}) => SourceInput(
  eventId: '$id-$revision',
  sourceId: id,
  revision: revision,
  kind: SourceKind.userMessage,
  content: content,
  recordedAt: DateTime.utc(2026, 11, day),
  ingestedAt: DateTime.utc(2026, 11, 10),
  finalized: true,
  reason: revision > 1 ? 'correction' : null,
);
Matcher fails(String code) =>
    throwsA(isA<MemoryException>().having((e) => e.code, 'code', code));
EmbeddingProfile profile({
  String revision = '1',
  String query = '',
  String norm = 'none',
}) => EmbeddingProfile(
  modelArtifact: 'test',
  modelRevision: revision,
  runtime: 'dart',
  quantization: 'none',
  dimensions: 2,
  normalization: norm,
  preprocessing: 'v1',
  queryInstruction: query,
  documentInstruction: '',
);
Future<void> put(
  MemoryStore store,
  String generation,
  SourceInput s,
  EmbeddingProfile p, {
  List<double> values = const [1, 0],
}) => store.putEmbedding(
  generation,
  sourceId: s.sourceId,
  revision: s.revision,
  inputHash: EmbeddingIndexStore.inputHash(s.content),
  vector: ProfileVector(profileId: p.id, values: values),
);

class InterruptingEncoder implements EmbeddingEncoder {
  InterruptingEncoder(this.beforeDocument);
  final Future<void> Function(int) beforeDocument;
  final delegate = SyntheticEncoder();
  int calls = 0;
  @override
  EmbeddingProfile get profile => delegate.profile;
  @override
  Future<ProfileVector> encodeDocument(String text) async {
    await beforeDocument(++calls);
    return delegate.encodeDocument(text);
  }

  @override
  Future<ProfileVector> encodeQuery(String text) => delegate.encodeQuery(text);
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'immutable profile identity rejects same-dimensional model/config mixing',
    () async {
      final a = profile(),
          b = profile(revision: '2'),
          c = profile(query: 'search:');
      expect({a.id, b.id, c.id}.length, 3);
      final s = source('s');
      await store.ingest(s);
      await store.createEmbeddingGeneration('g', a);
      await expectLater(
        store.createEmbeddingGeneration('g', b),
        fails('profile_mismatch'),
      );
      await expectLater(put(store, 'g', s, b), fails('profile_mismatch'));
      await put(store, 'g', s, a);
      final sequence = await store.sequence;
      await put(store, 'g', s, a);
      expect(await store.sequence, sequence);
      await expectLater(
        put(store, 'g', s, a, values: [0, 1]),
        fails('version_conflict'),
      );
      await expectLater(
        store.putEmbedding(
          'g',
          sourceId: s.sourceId,
          revision: s.revision,
          inputHash: 'wrong-input',
          vector: ProfileVector(profileId: a.id, values: [1, 0]),
        ),
        fails('source_unavailable'),
      );
      await store.activateEmbeddingGeneration('g');
      await expectLater(
        store.retrieve(
          'launch',
          queryVector: ProfileVector(profileId: b.id, values: [1, 0]),
        ),
        fails('profile_mismatch'),
      );
      expect((await store.findSources('launch')).length, 1);
      for (final values in <List<double>>[
        [0, 0],
        [1],
        [double.nan, 1],
        [double.infinity, 1],
      ]) {
        await expectLater(
          store.retrieve(
            'launch',
            queryVector: ProfileVector(profileId: a.id, values: values),
          ),
          fails('invalid_vector'),
        );
      }
      final unit = profile(norm: 'unit');
      await store.createEmbeddingGeneration('u', unit);
      await expectLater(
        put(store, 'u', s, unit, values: [2, 0]),
        fails('invalid_vector'),
      );
    },
  );

  test(
    'activation catches arrivals and corrections; old index serves during rebuild',
    () async {
      final a = profile(), b = profile(revision: '2'), s = source('s');
      await store.ingest(s);
      await store.createEmbeddingGeneration('old', a);
      await put(store, 'old', s, a);
      await store.activateEmbeddingGeneration('old');
      await store.createEmbeddingGeneration('next', b);
      await put(store, 'next', s, b);
      final newer = source('n');
      await store.ingest(newer);
      expect((await store.embeddingCoverage('next')).complete, isFalse);
      await expectLater(
        store.activateEmbeddingGeneration('next'),
        fails('index_incomplete'),
      );
      expect(
        (await store.retrieve(
          'launch',
          queryVector: ProfileVector(profileId: a.id, values: [1, 0]),
        )).coverage!.generationId,
        'old',
      );
      final corrected = source('s', revision: 2, content: 'launch Tuesday');
      await store.ingest(corrected);
      await expectLater(put(store, 'next', s, b), fails('source_unavailable'));
      expect(
        (await store.pendingEmbeddings('next')).map((s) => s.input.sourceId),
        ['n', 's'],
      );
      await put(store, 'next', corrected, b);
      await put(store, 'next', newer, b);
      final run = await MemoryRun.start(store, runId: 'before-activation');
      await run.retrieve('launch', mode: RetrievalMode.lexical);
      await store.activateEmbeddingGeneration('next');
      await expectLater(run.finish(), fails('context_conflict'));
      await expectLater(
        store.activateEmbeddingGeneration('old'),
        fails('index_unavailable'),
      );
      expect((await store.embeddingCoverage('old')).state, 'retired');
    },
  );

  test(
    'deletion/exclusion fence staged inference, remove all vectors and release',
    () async {
      final p = profile(), s = source('secret');
      await store.ingest(s);
      for (final id in ['active', 'stage']) {
        await store.createEmbeddingGeneration(id, p);
        await put(store, id, s, p);
      }
      await store.activateEmbeddingGeneration('active');
      final run = await MemoryRun.start(store, runId: 'read');
      final result = await run.retrieve(
        'launch',
        queryVector: ProfileVector(profileId: p.id, values: [1, 0]),
      );
      expect(result.hits.length, 1);
      expect(
        run.hasReadSource(SourceRef(sourceId: 'secret', revision: 1)),
        isTrue,
      );
      await store.excludeSource('secret', operationId: 'exclude');
      await expectLater(run.finish(), fails('context_conflict'));
      await expectLater(put(store, 'stage', s, p), fails('source_unavailable'));
      await store.deleteSource('secret', operationId: 'delete');
      expect(await store.findSources('launch'), isEmpty);
      expect((await store.embeddingCoverage('stage')).eligible, 0);
      expect(
        (await store.retrieve(
          'launch',
          queryVector: ProfileVector(profileId: p.id, values: [1, 0]),
        )).hits,
        isEmpty,
      );
      await store.cancelEmbeddingGeneration('stage');
      await expectLater(
        store.activateEmbeddingGeneration('stage'),
        fails('index_unavailable'),
      );
    },
  );

  test(
    'scope and event-time filters precede top-k; lexical rescues rare detail',
    () async {
      final p = profile();
      await store.createEmbeddingGeneration('g', p);
      final entries = [
        source('a', content: 'kiosk export', day: 1),
        source('b', content: 'ORCHID-17', day: 2),
      ];
      for (final s in entries) {
        await store.ingest(s);
        await put(store, 'g', s, p);
      }
      await store.activateEmbeddingGeneration('g');
      final v = ProfileVector(profileId: p.id, values: [1, 0]);
      expect(
        (await store.retrieve(
          'ORCHID-17',
          mode: RetrievalMode.vector,
          queryVector: v,
          limit: 1,
        )).hits.single.source.input.sourceId,
        'a',
      );
      expect(
        (await store.retrieve(
          'ORCHID-17',
          queryVector: v,
          limit: 1,
        )).hits.single.source.input.sourceId,
        'b',
      );
      expect(
        (await store.retrieve(
          'kiosk',
          mode: RetrievalMode.vector,
          queryVector: v,
          recordedFrom: DateTime.utc(2026, 11, 2),
          limit: 1,
        )).hits.single.source.input.sourceId,
        'b',
      );
      expect(
        (await store.retrieve('kiosk', queryVector: v, meetingIds: {})).hits,
        isEmpty,
      );
      expect(
        (await store.retrieve(
          'ORCHID-17',
          mode: RetrievalMode.lexical,
        )).hits.single.source.input.sourceId,
        'b',
      );
      await store.ingest(source('c', content: 'fresh detail'));
      expect(
        (await store.retrieve('fresh', queryVector: v)).coverage!.complete,
        isFalse,
      );
      expect(
        (await store.retrieve(
          'fresh',
          queryVector: v,
        )).hits.map((h) => h.source.input.sourceId),
        contains('c'),
      );
    },
  );

  test(
    'no index hybrid falls back honestly; gateway budget and cancellation apply',
    () async {
      await store.ingest(source('s'));
      final result = await store.retrieve('launch');
      expect(result.coverage, isNull);
      expect(result.hits.length, 1);
      await expectLater(
        store.retrieve('launch', mode: RetrievalMode.vector),
        fails('index_unavailable'),
      );
      final run = await MemoryRun.start(store, runId: 'budget', maxCalls: 1);
      await run.retrieve('launch');
      await expectLater(run.finish(), fails('budget_exhausted'));
      final cancelled = await MemoryRun.start(store, runId: 'cancel');
      cancelled.cancel();
      await expectLater(cancelled.retrieve('launch'), fails('cancelled'));
    },
  );

  test(
    'disk restart resumes batches and preserves active generation and purged vectors',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-index-');
      final file = File('${dir.path}/memory.sqlite');
      final encoder = SyntheticEncoder();
      var disk = MemoryStore.open(file);
      try {
        await disk.ingest(source('a'));
        await disk.ingest(source('b'));
        expect(
          (await buildEmbeddingBatch(disk, 'g', encoder, limit: 1)).indexed,
          1,
        );
        await disk.close();
        disk = MemoryStore.open(file);
        expect((await disk.pendingEmbeddings('g')).single.input.sourceId, 'b');
        expect(
          (await buildEmbeddingBatch(disk, 'g', encoder)).complete,
          isTrue,
        );
        await disk.activateEmbeddingGeneration('g');
        await disk.deleteSource('a', operationId: 'purge');
        await disk.close();
        disk = MemoryStore.open(file);
        expect(
          (await disk.retrieve(
            'launch',
            queryVector: await encoder.encodeQuery('launch'),
          )).hits.single.source.input.sourceId,
          'b',
        );
        final raw = sqlite3.open(file.path);
        try {
          expect(
            raw.select("SELECT * FROM embedding_vectors WHERE source_id='a'"),
            isEmpty,
          );
        } finally {
          raw.close();
        }
      } finally {
        await disk.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'interrupted batch resumes and fences changes during inference',
    () async {
      await store.ingest(source('a'));
      await store.ingest(source('b'));
      final interrupted = InterruptingEncoder((call) async {
        if (call == 2) throw StateError('simulated interruption');
      });
      await expectLater(
        buildEmbeddingBatch(store, 'g', interrupted),
        throwsStateError,
      );
      expect((await store.embeddingCoverage('g')).indexed, 1);
      final changing = InterruptingEncoder((_) async {
        await store.ingest(source('b', revision: 2, content: 'launch Tuesday'));
      });
      await expectLater(
        buildEmbeddingBatch(store, 'g', changing),
        fails('source_unavailable'),
      );
      expect(
        (await buildEmbeddingBatch(store, 'g', SyntheticEncoder())).complete,
        isTrue,
      );
      await store.activateEmbeddingGeneration('g');
      expect((await store.activeEmbeddingCoverage())!.generationId, 'g');
      expect(
        (await store.embeddingProfileForGeneration('g')).id,
        SyntheticEncoder().profile.id,
      );
      await store.ingest(source('c'));
      final read = await MemoryRun.start(store, runId: 'before-catchup');
      await read.retrieve(
        'launch',
        queryVector: await SyntheticEncoder().encodeQuery('launch'),
      );
      await buildEmbeddingBatch(store, 'g', SyntheticEncoder());
      await expectLater(read.finish(), fails('context_conflict'));
    },
  );

  for (final mutation in ['delete', 'exclude', 'correct']) {
    test('queued source is revalidated before encoding: $mutation', () async {
      await store.ingest(source('a'));
      await store.ingest(source('b'));
      final encoder = InterruptingEncoder((call) async {
        if (call != 1) return;
        switch (mutation) {
          case 'delete':
            await store.deleteSource('b', operationId: 'remove-b');
          case 'exclude':
            await store.excludeSource('b', operationId: 'exclude-b');
          case 'correct':
            await store.ingest(
              source('b', revision: 2, content: 'launch Tuesday'),
            );
        }
      });
      final coverage = await buildEmbeddingBatch(store, 'g', encoder);
      expect(encoder.calls, 1);
      expect(coverage.indexed, 1);
      expect(coverage.complete, mutation != 'correct');
      expect(
        (await buildEmbeddingBatch(store, 'g', SyntheticEncoder())).complete,
        isTrue,
      );
    });
  }

  test('policy change during encoding prevents publication', () async {
    await store.ingest(source('s'));
    final encoder = InterruptingEncoder((_) async {
      await store.setPolicyVersion(1, 2);
    });
    await expectLater(
      buildEmbeddingBatch(store, 'g', encoder),
      fails('policy_denied'),
    );
    expect((await store.embeddingCoverage('g')).indexed, 0);
    await expectLater(
      store.activateEmbeddingGeneration('g'),
      fails('index_incomplete'),
    );
  });

  test(
    'isolated lexical/vector/hybrid replay retains valid current evidence only',
    () async {
      final fixture = ReplayFixture.parse(
        File('../../eval/fixtures/hybrid-retrieval.json').readAsStringSync(),
      );
      final encoder = SyntheticEncoder();
      for (final mode in RetrievalMode.values) {
        final result = await ReplayRunner(
          adapterId: '${mode.name}-synthetic-v1',
          encoder: mode == RetrievalMode.lexical ? null : encoder,
          adapter: retrievalReplayAdapter(
            mode: mode,
            encoder: encoder,
            limit: 1,
          ),
        ).run(fixture);
        expect(result.json['failures'], isEmpty);
        final questions = (result.json['questions'] as List)
            .cast<Map<String, dynamic>>();
        expect(questions.length, 8);
        expect(
          questions.every(
            (q) => q['citation_count'] == 0 || q['citation_validity'] == 1,
          ),
          isTrue,
        );
        for (final q in questions.where((q) => q['checkpoint'] == 'deleted')) {
          expect(jsonEncode(q['citations']), isNot(contains('detail')));
        }
        expect(result.encode(), isNot(contains('blue folder')));
        expect(
          questions.every((q) => q['semantic_status'] == 'ungraded'),
          isTrue,
        );
      }
    },
  );
}
