import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';

/// Local E5 implementation of the memory store's prepared-document contract.
final class OnnxE5EmbeddingEncoder implements ChunkEmbeddingEncoder {
  OnnxE5EmbeddingEncoder._(this._queue, this.profile) : _profileId = profile.id;

  /// Opens a versioned installation. The caller owns the encoder and must
  /// dispose it after draining indexing and search operations.
  static Future<OnnxE5EmbeddingEncoder> open(
    Directory appModelDirectory, {
    int maxPending = 32,
  }) async {
    final manifest = DesktopX64E5Bundle.manifest;
    final profile = EmbeddingProfile(
      modelArtifact: DesktopX64E5Bundle.modelArtifact,
      modelRevision: manifest.modelRevision,
      runtime: '${manifest.runtimeIdentity}; bundle=${manifest.id}',
      quantization: manifest.quantization,
      dimensions: 384,
      normalization: 'unit',
      preprocessing: 'e5-prefix-specials512-maskmean-l2-384-v1',
      queryInstruction: e5Text('', E5Mode.query),
      documentInstruction: e5Text('', E5Mode.passage),
      chunking: ChunkingProfile(
        tokenizer: manifest.tokenizerIdentity,
        inputFormat: 'e5-prefixed-utf8-specials-v1',
        maxTokens: 512,
      ),
    );
    return OnnxE5EmbeddingEncoder._(
      await openNativeE5(appModelDirectory, maxPending: maxPending),
      profile,
    );
  }

  final E5EncodingQueue _queue;
  final String _profileId;

  @override
  final EmbeddingProfile profile;

  @override
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk) async {
    final formatted = e5Text(originalChunk, E5Mode.passage);
    final chunking = profile.chunking!;
    return PreparedEmbeddingInput(
      text: formatted,
      tokenCount: await _queue.countPrepared(formatted),
      tokenizer: chunking.tokenizer,
      inputFormat: chunking.inputFormat,
    );
  }

  @override
  Future<ChunkEncoding> encodePreparedDocument(
    PreparedEmbeddingInput input,
  ) async {
    final snapshot = PreparedEmbeddingInput(
      text: input.text,
      tokenCount: input.tokenCount,
      tokenizer: input.tokenizer,
      inputFormat: input.inputFormat,
      truncated: input.truncated,
    );
    final chunking = profile.chunking!;
    snapshot.validate(chunking);
    if (!snapshot.text.startsWith(profile.documentInstruction)) {
      throw MemoryException(
        code: 'profile_mismatch',
        message: 'Expected the E5 passage prefix on prepared input',
      );
    }
    if (snapshot.tokenCount > chunking.maxTokens) {
      throw MemoryException(
        code: 'input_too_large',
        message: 'Prepared E5 input exceeds model capacity',
      );
    }
    final values = await _queue.encodePrepared(
      snapshot.text,
      expectedTokenCount: snapshot.tokenCount,
    );
    return ChunkEncoding(
      vector: ProfileVector(profileId: _profileId, values: values),
      preparedHash: snapshot.hash,
      tokenCount: snapshot.tokenCount,
      truncated: false,
    );
  }

  @override
  Future<ProfileVector> encodeDocument(String text) async =>
      (await encodePreparedDocument(await prepareDocument(text))).vector;

  @override
  Future<ProfileVector> encodeQuery(String text) async => ProfileVector(
    profileId: _profileId,
    values: await _queue.encode(text, E5Mode.query),
  );

  Future<void> dispose() => _queue.dispose();
}
