import 'dart:convert';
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

/// Plans chunks whose *entire prepared input* fits the profile's token limit.
/// Each chunk's end is found by binary search over scalar boundaries (about
/// log2(maxUtf16Units) preparations instead of one per character), then moved
/// back to the last line break in the chunk's second half so speaker turns
/// stay whole. Every accepted chunk is verified, so tokenizer non-monotonicity
/// can only make a chunk shorter than optimal, never oversize.
/// Admission/preparation/chunk bounds fail explicitly; no partial plan escapes.
Future<List<EmbeddingChunk>> planEmbeddingChunks(
  String text,
  ChunkEmbeddingEncoder encoder, {
  Future<void> Function()? revalidate,
  int maxSourceBytes = 65536,
  int preparationLimit = 32768,
  int chunkLimit = 8192,
}) => _planEmbeddingChunks(
  text,
  encoder,
  revalidate: revalidate,
  maxSourceBytes: maxSourceBytes,
  budget: _PlanningBudget(preparationLimit, chunkLimit),
);

Future<List<EmbeddingChunk>> _planEmbeddingChunks(
  String text,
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
  final chunks = <EmbeddingChunk>[];
  var start = 0;
  Future<PreparedEmbeddingInput?> fits(int end) async {
    budget.prepare();
    await revalidate?.call();
    final input = await encoder.prepareDocument(text.substring(start, end));
    input.validate(config);
    return input.tokenCount > config.maxTokens ? null : input;
  }

  do {
    budget.chunk();
    var limit = start + config.maxUtf16Units;
    if (limit >= text.length) {
      limit = text.length;
    } else if (!_atScalar(text, limit)) {
      limit--;
    }
    PreparedEmbeddingInput? accepted;
    var acceptedEnd = start;
    if (limit == start) {
      // Empty source: one empty chunk, as before.
      accepted = await fits(start);
    } else {
      final whole = await fits(limit);
      if (whole != null) {
        accepted = whole;
        acceptedEnd = limit;
      } else {
        // Invariant: lo fits (or is start), hi does not.
        var lo = start, hi = limit;
        while (hi - lo > 1) {
          var mid = lo + (hi - lo) ~/ 2;
          if (!_atScalar(text, mid)) mid++;
          if (mid >= hi) break;
          final input = await fits(mid);
          if (input != null) {
            lo = mid;
            accepted = input;
          } else {
            hi = mid;
          }
        }
        acceptedEnd = lo;
      }
    }
    if (accepted == null || (acceptedEnd == start && text.isNotEmpty)) {
      throw MemoryException(
        code: 'input_too_large',
        message: 'One scalar plus document formatting exceeds token capacity',
      );
    }
    if (acceptedEnd < text.length) {
      // Prefer ending at a speaker-turn (line) boundary, then a sentence end,
      // then a word boundary, as long as the chunk keeps at least half its size.
      final cut = _naturalCut(
        text,
        start + (acceptedEnd - start) ~/ 2,
        acceptedEnd,
      );
      if (cut != null) {
        final input = await fits(cut);
        if (input != null) {
          accepted = input;
          acceptedEnd = cut;
        }
      }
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
      final plan = await _planEmbeddingChunks(
        source.input.content,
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

bool _atScalar(String text, int offset) =>
    offset <= 0 ||
    offset >= text.length ||
    !(text.codeUnitAt(offset - 1) >= 0xd800 &&
        text.codeUnitAt(offset - 1) <= 0xdbff &&
        text.codeUnitAt(offset) >= 0xdc00 &&
        text.codeUnitAt(offset) <= 0xdfff);

/// The latest natural break in (from, to]: after a newline, else after
/// sentence punctuation followed by a space, else after a space.
int? _naturalCut(String text, int from, int to) {
  int? sentence, word;
  for (var i = to - 1; i > from; i--) {
    final c = text.codeUnitAt(i - 1);
    if (c == 0x0A) return i;
    if (sentence == null &&
        text.codeUnitAt(i) == 0x20 &&
        (c == 0x2E || c == 0x3F || c == 0x21 || c == 0x061F)) {
      sentence = i + 1;
    }
    if (word == null && c == 0x20) word = i;
  }
  return sentence ?? word;
}
