import 'memory_store.dart';

/// Explicit host capability. Implementations own local inference and apply the
/// profile's encoding instructions; no download, credentials or fallback here.
abstract interface class EmbeddingEncoder {
  EmbeddingProfile get profile;
  Future<ProfileVector> encodeDocument(String text);
  Future<ProfileVector> encodeQuery(String text);
}

/// One bounded resumable batch, with inference outside database transactions.
/// Hosts schedule further batches and handle failures; no hidden retry loop.
Future<IndexCoverage> buildEmbeddingBatch(
  MemoryStore store,
  String generationId,
  EmbeddingEncoder encoder, {
  int limit = 32,
}) async {
  await store.createEmbeddingGeneration(generationId, encoder.profile);
  final policy = await store.policyVersion;
  for (final source in await store.pendingEmbeddings(
    generationId,
    limit: limit,
  )) {
    final vector = await encoder.encodeDocument(source.input.content);
    await store.putEmbedding(
      generationId,
      sourceId: source.input.sourceId,
      revision: source.input.revision,
      inputHash: EmbeddingIndexStore.inputHash(source.input.content),
      vector: vector,
      expectedPolicy: policy,
    );
  }
  return store.embeddingCoverage(generationId);
}
