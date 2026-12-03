import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';

/// Local ONNX (E5, BGE-M3) implementation of the memory store's prepared-document contract.
final class OnnxE5EmbeddingEncoder implements ChunkEmbeddingEncoder {
  OnnxE5EmbeddingEncoder._(this._queue, this.profile) : _profileId = profile.id;

  /// Opens a versioned installation. The caller owns the encoder and must
  /// dispose it after draining indexing and search operations. A downloaded
  /// [model] reads its files from [modelDirectory] and the runtime from
  /// [appModelDirectory].
  static Future<OnnxE5EmbeddingEncoder> open(
    Directory appModelDirectory, {
    int maxPending = 32,
    EmbeddingModelProfile? model,
    Directory? modelDirectory,
  }) async {
    final selected = model ?? EmbeddingModels.e5Small;
    return OnnxE5EmbeddingEncoder._(
      await openNativeE5(
        appModelDirectory,
        maxPending: maxPending,
        profile: selected,
        profileDirectory: modelDirectory,
      ),
      embeddingProfileFor(selected),
    );
  }

  /// Index identity. The bundled E5 small keeps its original identity, so
  /// existing indexes stay valid. Any other model builds a new index.
  static EmbeddingProfile embeddingProfileFor(EmbeddingModelProfile model) {
    final manifest = DesktopX64E5Bundle.manifest;
    final bundled = model.bundled;
    return EmbeddingProfile(
      modelArtifact: bundled
          ? DesktopX64E5Bundle.modelArtifact
          : '${model.repo}/${model.files[E5ArtifactRole.model]!.$1}',
      modelRevision: model.revision,
      runtime: '${manifest.runtimeIdentity}; bundle=${manifest.id}',
      quantization: model.quantization,
      dimensions: model.dimensions,
      normalization: model.normalize ? 'unit' : 'none',
      preprocessing: bundled
          ? 'e5-prefix-specials512-maskmean-l2-384-v1'
          : model.encoding,
      queryInstruction: model.queryPrefix,
      documentInstruction: model.passagePrefix,
      chunking: ChunkingProfile(
        tokenizer: bundled
            ? manifest.tokenizerIdentity
            : 'hf-tokenizers-ffi-0.5.0-rust-0.20.4-${model.revision}',
        inputFormat: bundled
            ? 'e5-prefixed-utf8-specials-v1'
            : '${model.queryPrefix.isEmpty ? 'raw' : 'prefixed'}-utf8-specials-v1',
        maxTokens: model.maxTokens,
      ),
    );
  }

  final E5EncodingQueue _queue;
  final String _profileId;

  @override
  final EmbeddingProfile profile;

  @override
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk) async {
    final formatted = _queue.profile.format(originalChunk, E5Mode.passage);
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
        message: 'Expected the passage prefix on prepared input',
      );
    }
    if (snapshot.tokenCount > chunking.maxTokens) {
      throw MemoryException(
        code: 'input_too_large',
        message: 'Prepared input exceeds model capacity',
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
