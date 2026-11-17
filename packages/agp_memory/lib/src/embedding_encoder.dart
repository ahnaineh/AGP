import 'models.dart';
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
  int chunkLimit = 128,
  int tokenLimit = 32768,
}) async {
  if (limit < 1 ||
      limit > 100 ||
      chunkLimit < 1 ||
      chunkLimit > 10000 ||
      tokenLimit < 1 ||
      tokenLimit > 10000000) {
    throw ArgumentError('Invalid build budgets');
  }
  await store.createEmbeddingGeneration(generationId, encoder.profile);
  if (encoder.profile.chunking != null) {
    if (encoder is! ChunkEmbeddingEncoder) {
      throw ArgumentError(
        'Chunk profile requires tokenizer/prepared encoder capability',
      );
    }
    return _buildChunkBatch(
      store,
      generationId,
      encoder,
      sourceLimit: limit,
      chunkLimit: chunkLimit,
      tokenLimit: tokenLimit,
    );
  }
  final policy = await store.policyVersion;
  for (final source in await store.pendingEmbeddings(
    generationId,
    limit: limit,
  )) {
    // Batch snapshots are only candidates: earlier inference may have yielded
    // while the next source was corrected, excluded or deleted.
    final current = await store.readSource(source.input.sourceId);
    if (await store.policyVersion != policy) {
      throw MemoryException(
        code: 'policy_denied',
        message: 'Embedding processing policy changed',
      );
    }
    if (current == null ||
        current.input.revision != source.input.revision ||
        current.input.content != source.input.content) {
      continue;
    }
    final vector = await encoder.encodeDocument(current.input.content);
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

/// Injected tokenizer/formatter and encoder. Preparation must be deterministic,
/// include all instructions/special tokens, and must never silently truncate.
abstract interface class ChunkEmbeddingEncoder implements EmbeddingEncoder {
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk);
  Future<ChunkEncoding> encodePreparedDocument(PreparedEmbeddingInput input);
}

class ChunkEncoding {
  const ChunkEncoding({
    required this.vector,
    required this.preparedHash,
    required this.tokenCount,
    required this.truncated,
  });
  final ProfileVector vector;
  final String preparedHash;
  final int tokenCount;
  final bool truncated;
}

/// Greedily extends by Unicode scalar while the *entire prepared input* fits.
/// Stops at first overflow (does not assume tokenizer count monotonicity).
/// Bounds span size separately to bound each preparation call's input size.
Future<List<EmbeddingChunk>> planEmbeddingChunks(
  String text,
  ChunkEmbeddingEncoder encoder, {
  Future<void> Function()? revalidate,
}) async {
  final config = encoder.profile.chunking;
  if (config == null) throw ArgumentError('Chunk profile required');
  final chunks = <EmbeddingChunk>[];
  var start = 0;
  do {
    var end = start;
    PreparedEmbeddingInput? accepted;
    var acceptedEnd = start;
    do {
      if (end < text.length) {
        final unit = text.codeUnitAt(end);
        end +=
            unit >= 0xd800 &&
                unit <= 0xdbff &&
                end + 1 < text.length &&
                text.codeUnitAt(end + 1) >= 0xdc00 &&
                text.codeUnitAt(end + 1) <= 0xdfff
            ? 2
            : 1;
      }
      if (end - start > config.maxUtf16Units) break;
      await revalidate?.call();
      final input = await encoder.prepareDocument(text.substring(start, end));
      input.validate(config);
      if (input.tokenCount > config.maxTokens) break;
      accepted = input;
      acceptedEnd = end;
    } while (end < text.length);
    if (accepted == null) {
      throw MemoryException(
        code: 'input_too_large',
        message: 'One scalar plus document formatting exceeds token capacity',
      );
    }
    chunks.add(
      EmbeddingChunk(
        ordinal: chunks.length,
        start: start,
        end: acceptedEnd,
        textHash: EmbeddingIndexStore.inputHash(
          text.substring(start, acceptedEnd),
        ),
        preparedHash: accepted.hash,
        tokenCount: accepted.tokenCount,
      ),
    );
    start = acceptedEnd;
  } while (start < text.length);
  return List.unmodifiable(chunks);
}

Future<IndexCoverage> _buildChunkBatch(
  MemoryStore store,
  String generationId,
  ChunkEmbeddingEncoder encoder, {
  required int sourceLimit,
  required int chunkLimit,
  required int tokenLimit,
}) async {
  final policy = await store.policyVersion;
  var remainingChunks = chunkLimit, remainingTokens = tokenLimit;
  for (final source in await store.pendingEmbeddings(
    generationId,
    limit: sourceLimit,
  )) {
    if (remainingChunks == 0 || remainingTokens == 0) {
      return store.embeddingCoverage(generationId);
    }
    Future<void> validate() =>
        store.validateEmbeddingSource(generationId, source, policy);
    // Plan the entire source atomically before any chunk can count as indexed.
    final plan = await planEmbeddingChunks(
      source.input.content,
      encoder,
      revalidate: validate,
    );
    await store.planEmbeddingSource(
      generationId,
      source,
      plan,
      expectedPolicy: policy,
    );
    for (final chunk in await store.pendingEmbeddingChunks(
      generationId,
      source.input.sourceId,
    )) {
      if (remainingChunks == 0 || chunk.tokenCount > remainingTokens) {
        return store.embeddingCoverage(generationId);
      }
      await validate();
      final prepared = await encoder.prepareDocument(
        source.input.content.substring(chunk.start, chunk.end),
      );
      prepared.validate(encoder.profile.chunking!);
      if (prepared.hash != chunk.preparedHash ||
          prepared.tokenCount != chunk.tokenCount) {
        throw MemoryException(
          code: 'profile_mismatch',
          message: 'Prepared input changed since planning',
        );
      }
      // Preparation can yield; check again immediately before model dispatch.
      await validate();
      final result = await encoder.encodePreparedDocument(prepared);
      await store.putEmbeddingChunk(
        generationId,
        source,
        chunk,
        result.vector,
        preparedHash: result.preparedHash,
        tokenCount: result.tokenCount,
        truncated: result.truncated,
        expectedPolicy: policy,
      );
      remainingChunks--;
      remainingTokens -= chunk.tokenCount;
    }
  }
  return store.embeddingCoverage(generationId);
}
