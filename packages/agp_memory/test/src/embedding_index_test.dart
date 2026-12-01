import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import '../../example/hashing_encoder.dart';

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
  final delegate = HashingEncoder();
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
        (await buildEmbeddingBatch(store, 'g', HashingEncoder())).complete,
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
}
