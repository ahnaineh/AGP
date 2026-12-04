import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:test/test.dart';

import 'artifacts_test.dart' as fixtures;

void main() {
  test('shipped profiles are pinned to Hugging Face commits', () {
    final profiles = EmbeddingModels.all;
    expect(profiles.map((profile) => profile.id), [
      'multilingual-e5-small',
      'multilingual-e5-base',
      'bge-m3',
    ]);
    expect(profiles.where((profile) => profile.bundled), [
      EmbeddingModels.e5Small,
    ]);
    expect(
      profiles.map((profile) => profile.installName).toSet(),
      hasLength(3),
    );
    for (final profile in profiles) {
      profile.validate();
      for (final role in modelFileRoles) {
        final url = profile.url(role).toString();
        expect(
          url,
          startsWith(
            'https://huggingface.co/${profile.repo}/resolve/${profile.revision}/',
          ),
        );
        expect(url, isNot(contains('/main/')));
      }
      expect(profile.downloadBytes, inInclusiveRange(1e8, 7e8));
    }
    expect(EmbeddingModels.byId('unknown'), EmbeddingModels.e5Small);
  });

  test('profiles carry prefixes, pooling and dimensions per model', () {
    final e5 = EmbeddingModels.e5Base;
    expect(e5.format('x', E5Mode.query), 'query: x');
    expect(e5.format('x', E5Mode.passage), 'passage: x');
    expect((e5.dimensions, e5.pooling), (768, EmbeddingPooling.mean));
    final bge = EmbeddingModels.bgeM3;
    expect(bge.format('x', E5Mode.query), 'x');
    expect(bge.format('x', E5Mode.passage), 'x');
    expect((bge.dimensions, bge.pooling), (1024, EmbeddingPooling.cls));
    expect(bge.normalize, isTrue);
    expect(bge.padId, 1);
    expect(bge.encoding, isNot(e5.encoding));
  });

  test('profile validation rejects unpinned or incomplete profiles', () {
    EmbeddingModelProfile build({
      String id = 'tiny',
      String revision = '0123456789abcdef0123456789abcdef01234567',
      Set<E5ArtifactRole> roles = modelFileRoles,
      int dimensions = 4,
    }) => EmbeddingModelProfile(
      id: id,
      displayName: 'Tiny',
      repo: 'test/tiny',
      revision: revision,
      files: {
        for (final role in roles)
          role: (
            role.name,
            E5ArtifactPin(path: role.name, sha256Hex: 'a' * 64, bytes: 1),
          ),
      },
      architecture: 'bert',
      dimensions: dimensions,
      maxTokens: 8,
      vocabSize: 16,
      queryPrefix: '',
      passagePrefix: '',
      pooling: EmbeddingPooling.cls,
      quantization: 'none',
    );

    expect(build().id, 'tiny');
    for (final invalid in [
      () => build(revision: 'main'),
      () => build(revision: 'A' * 40),
      () => build(id: 'Bad Id'),
      () => build(roles: {E5ArtifactRole.model}),
      () => build(roles: E5ArtifactRole.values.toSet()),
      () => build(dimensions: 0),
    ]) {
      expect(invalid, throwsArgumentError);
    }
  });

  test('metadata validation follows the profile', () {
    validateModelMetadata(
      EmbeddingModels.e5Small,
      fixtures.config,
      fixtures.tokenizerConfig,
      fixtures.tokenizer,
    );
    // The same metadata cannot pass as a different architecture or width.
    for (final profile in [EmbeddingModels.e5Base, EmbeddingModels.bgeM3]) {
      expect(
        () => validateModelMetadata(
          profile,
          fixtures.config,
          fixtures.tokenizerConfig,
          fixtures.tokenizer,
        ),
        throwsFormatException,
      );
    }
    validateModelMetadata(
      EmbeddingModels.bgeM3,
      {
        'model_type': 'xlm-roberta',
        'hidden_size': 1024,
        'max_position_embeddings': 8194,
        'vocab_size': 250002,
      },
      {...fixtures.tokenizerConfig, 'model_max_length': 8192},
      fixtures.tokenizer,
    );
  });

  test('native output checks use the profile width', () {
    for (final width in [384, 768, 1024]) {
      checkHiddenTensor(E5TensorSpec('float32', [1, 5, width]), 5, width);
      expect(
        () => checkHiddenTensor(
          E5TensorSpec('float32', [1, 5, width]),
          5,
          384 + width,
        ),
        throwsFormatException,
      );
    }
    expect(
      () => checkHiddenTensor(E5TensorSpec('float32', [1, 4, 768]), 5, 768),
      throwsFormatException,
    );
  });

  test('CLS pooling uses the first token, then normalises', () {
    final bge = EmbeddingModels.bgeM3;
    final values = [
      ...List<double>.generate(1024, (i) => i == 0 ? 3 : (i == 1 ? 4 : 0)),
      ...List<double>.filled(1024, 9),
    ];
    final vector = e5Pool(E5HiddenState(shape: [1, 2, 1024], values: values), [
      1,
      1,
    ], bge);
    expect(vector.take(2), [closeTo(0.6, 1e-9), closeTo(0.8, 1e-9)]);
    expect(vector.skip(2).every((value) => value == 0), isTrue);
    expect(
      () => e5Pool(E5HiddenState(shape: [1, 2, 1024], values: values), [
        0,
        1,
      ], bge),
      throwsFormatException,
    );
    E5Signature(
      inputs: {
        'input_ids': E5TensorSpec('int64', [null, null]),
        'attention_mask': E5TensorSpec('int64', [null, null]),
      },
      outputs: {
        'last_hidden_state': E5TensorSpec('float32', [null, null, 1024]),
      },
    ).validate(bge.dimensions);
    expect(
      () => E5Input.fromTokens([0, ...List.filled(512, 5), 2]),
      throwsRangeError,
    );
    expect(
      E5Input.fromTokens([0, ...List.filled(512, 5), 2], bge).ids,
      hasLength(514),
    );
  });
}
