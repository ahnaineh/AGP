import 'dart:convert';
import 'chunking.dart';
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
/// Chunk profiles admit at most [maxSourceBytes] UTF-8 content bytes per source
/// before decoding payloads. Planning shares [planningPreparationLimit] host
/// calls and [planningChunkLimit] chunks across the batch. Exhaustion throws
/// without publishing a partial plan; completed earlier sources remain durable.
/// Dispatch has separate chunk/token limits. Host call duration is not bounded.
Future<IndexCoverage> buildEmbeddingBatch(
  MemoryStore store,
  String generationId,
  EmbeddingEncoder encoder, {
  int limit = 32,
  int chunkLimit = 128,
  int tokenLimit = 32768,
  int maxSourceBytes = 65536,
  int planningPreparationLimit = 32768,
  int planningChunkLimit = 8192,
}) async {
  if (maxSourceBytes < 1 ||
      maxSourceBytes > 1048576 ||
      planningPreparationLimit < 1 ||
      planningPreparationLimit > 2000000 ||
      planningChunkLimit < 1 ||
      planningChunkLimit > 262144 ||
      limit < 1 ||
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
      maxSourceBytes: maxSourceBytes,
      planningBudget: _PlanningBudget(
        planningPreparationLimit,
        planningChunkLimit,
      ),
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

class _PlanningBudget {
  _PlanningBudget(this.preparations, this.chunks) {
    if (preparations < 1 || chunks < 1) {
      throw ArgumentError('Invalid planning budgets');
    }
  }
  int preparations, chunks;
  void prepare() {
    if (preparations-- <= 0) {
      throw MemoryException(
        code: 'planning_budget_exceeded',
        message: 'Preparation budget exhausted; no partial manifest published',
      );
    }
  }

  void chunk() {
    if (chunks-- <= 0) {
      throw MemoryException(
        code: 'planning_budget_exceeded',
        message:
            'Chunk planning budget exhausted; no partial manifest published',
      );
    }
  }
}

/// Prepares embedding chunk plans directly from the unified retrieval [chunks]
/// of [text], keeping exact chunk ids and UTF-16 offsets identical to BM25.
/// Each chunk is prepared once by [encoder] and validated against the profile's
/// token limit without truncation.
/// Admission/preparation/chunk bounds fail explicitly; no partial plan escapes.
Future<List<EmbeddingChunk>> planEmbeddingChunks(
  String text,
  List<SourceChunk> chunks,
  ChunkEmbeddingEncoder encoder, {
  Future<void> Function()? revalidate,
  int maxSourceBytes = 65536,
  int preparationLimit = 32768,
  int chunkLimit = 8192,
}) => _planEmbeddingChunks(
  text,
  chunks,
  encoder,
  revalidate: revalidate,
  maxSourceBytes: maxSourceBytes,
  budget: _PlanningBudget(preparationLimit, chunkLimit),
);

Future<List<EmbeddingChunk>> _planEmbeddingChunks(
  String text,
  List<SourceChunk> sourceChunks,
  ChunkEmbeddingEncoder encoder, {
  Future<void> Function()? revalidate,
  required int maxSourceBytes,
  required _PlanningBudget budget,
}) async {
  if (maxSourceBytes < 1) {
    throw ArgumentError('Invalid planning budgets');
  }
  if (text.length > maxSourceBytes ||
      utf8.encode(text).length > maxSourceBytes) {
    throw MemoryException(
      code: 'input_admission_exceeded',
      message: 'Source exceeds maxSourceBytes',
    );
  }
  final config = encoder.profile.chunking;
  if (config == null) throw ArgumentError('Chunk profile required');
  if (sourceChunks.isEmpty) {
    throw MemoryException(
      code: 'invalid_chunk_plan',
      message: 'Source has no retrieval chunks',
    );
  }
  final planned = <EmbeddingChunk>[];
  for (var i = 0; i < sourceChunks.length; i++) {
    final chunk = sourceChunks[i];
    if (chunk.index != i ||
        chunk.startChar < 0 ||
        chunk.endChar > text.length ||
        chunk.endChar <= chunk.startChar ||
        !isScalarBoundary(text, chunk.startChar) ||
        !isScalarBoundary(text, chunk.endChar)) {
      throw MemoryException(
        code: 'invalid_chunk_plan',
        message: 'Invalid retrieval chunk span or id',
      );
    }
    budget.chunk();
    budget.prepare();
    await revalidate?.call();
    final slice = text.substring(chunk.startChar, chunk.endChar);
    final prepared = await encoder.prepareDocument(slice);
    prepared.validate(config);
    if (prepared.tokenCount > config.maxTokens) {
      throw MemoryException(
        code: 'input_too_large',
        message: 'Retrieval chunk exceeds encoder token capacity',
      );
    }
    planned.add(
      EmbeddingChunk(
        ordinal: chunk.index,
        start: chunk.startChar,
        end: chunk.endChar,
        textHash: EmbeddingIndexStore.inputHash(slice),
        preparedHash: prepared.hash,
        tokenCount: prepared.tokenCount,
      ),
    );
  }
  return List.unmodifiable(planned);
}

Future<IndexCoverage> _buildChunkBatch(
  MemoryStore store,
  String generationId,
  ChunkEmbeddingEncoder encoder, {
  required int sourceLimit,
  required int chunkLimit,
  required int tokenLimit,
  required int maxSourceBytes,
  required _PlanningBudget planningBudget,
}) async {
  final policy = await store.policyVersion;
  var remainingChunks = chunkLimit, remainingTokens = tokenLimit;
  for (final source in await store.pendingEmbeddings(
    generationId,
    limit: sourceLimit,
    maxSourceBytes: maxSourceBytes,
  )) {
    if (remainingChunks == 0 || remainingTokens == 0) {
      return store.embeddingCoverage(generationId);
    }
    Future<void> validate() =>
        store.validateEmbeddingSource(generationId, source, policy);
    await validate();
    // Reuse the atomic persisted plan after restart. Reprepare only dispatched
    // chunks and verify their exact input identity before inference.
    if (!await store.hasEmbeddingManifest(generationId, source)) {
      final chunks = await store.sourceChunks(
        source.input.sourceId,
        revision: source.input.revision,
      );
      final plan = await _planEmbeddingChunks(
        source.input.content,
        chunks,
        encoder,
        revalidate: validate,
        maxSourceBytes: maxSourceBytes,
        budget: planningBudget,
      );
      await store.planEmbeddingSource(
        generationId,
        source,
        plan,
        expectedPolicy: policy,
      );
    }
    for (final chunk in await store.pendingEmbeddingChunks(
      generationId,
      source.input.sourceId,
      limit: remainingChunks,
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
