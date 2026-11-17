import 'package:agp_memory/agp_memory.dart';

/// Synthetic scalar counter and vector fixture. No model/tokenizer download.
class SyntheticChunkEncoder implements ChunkEmbeddingEncoder {
  SyntheticChunkEncoder({int maxTokens = 6, String format = 'bracket-v1'})
    : profile = EmbeddingProfile(
        modelArtifact: 'synthetic-chunk-fixture',
        modelRevision: '1',
        runtime: 'dart-fixture',
        quantization: 'none',
        dimensions: 2,
        normalization: 'none',
        preprocessing: 'identity-v1',
        queryInstruction: '',
        documentInstruction: 'brackets',
        chunking: ChunkingProfile(
          tokenizer: 'unicode-scalar-fixture-v1',
          inputFormat: format,
          maxTokens: maxTokens,
          maxUtf16Units: 32,
        ),
      );
  @override
  final EmbeddingProfile profile;
  Future<void> Function(String text)? beforePrepare;
  Future<void> Function(PreparedEmbeddingInput input)? beforeEncode;
  bool truncatePreparation = false, truncateEncoding = false;
  int calls = 0, dispatchedTokens = 0;
  @override
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk) async {
    await beforePrepare?.call(originalChunk);
    return PreparedEmbeddingInput(
      text: '[$originalChunk]',
      tokenCount: originalChunk.runes.length + 2,
      tokenizer: profile.chunking!.tokenizer,
      inputFormat: profile.chunking!.inputFormat,
      truncated: truncatePreparation,
    );
  }

  @override
  Future<ChunkEncoding> encodePreparedDocument(
    PreparedEmbeddingInput input,
  ) async {
    calls++;
    dispatchedTokens += input.tokenCount;
    await beforeEncode?.call(input);
    return ChunkEncoding(
      vector: ProfileVector(
        profileId: profile.id,
        values: input.text.contains('!') ? [1, 0] : [0, 1],
      ),
      preparedHash: input.hash,
      tokenCount: input.tokenCount,
      truncated: truncateEncoding,
    );
  }

  @override
  Future<ProfileVector> encodeDocument(String text) =>
      throw UnsupportedError('Use prepared chunk encoding');
  @override
  Future<ProfileVector> encodeQuery(String text) async =>
      ProfileVector(profileId: profile.id, values: [1, 0]);
}
