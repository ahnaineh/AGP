import 'dart:convert';
import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

Map<String, dynamic> get config => {
  'model_type': 'bert',
  'hidden_size': 384,
  'max_position_embeddings': 512,
  'vocab_size': 250037,
  'pad_token_id': 0,
};
Map<String, dynamic> get tokenizerConfig => {
  'tokenizer_class': 'XLMRobertaTokenizer',
  'model_max_length': 512,
  'pad_token': '<pad>',
};
Map<String, dynamic> get tokenizer => {
  'model': {'type': 'Unigram'},
  'truncation': null,
  'padding': null,
  'added_tokens': [
    for (final (id, content) in [(0, '<s>'), (1, '<pad>'), (2, '</s>')])
      {'id': id, 'content': content, 'special': true},
  ],
  'post_processor': {
    'type': 'TemplateProcessing',
    'single': [
      {
        'SpecialToken': {'id': '<s>', 'type_id': 0},
      },
      {
        'Sequence': {'id': 'A', 'type_id': 0},
      },
      {
        'SpecialToken': {'id': '</s>', 'type_id': 0},
      },
    ],
    'special_tokens': {
      '<s>': {
        'ids': [0],
      },
      '</s>': {
        'ids': [2],
      },
    },
  },
};

void main() {
  late Directory root;
  late Map<E5ArtifactRole, E5ArtifactPin> pins;
  E5BundleManifest manifest({String runtime = 'synthetic-runtime-only'}) =>
      E5BundleManifest(
        modelRevision: '614241f622f53c4eeff9890bdc4f31cfecc418b3',
        runtimeIdentity: runtime,
        tokenizerIdentity: 'synthetic-tokenizer-only',
        quantization: 'none',
        artifacts: pins,
      );

  setUp(() async {
    // Resolve so Windows 8.3 short names (RUNNER~1) match reported paths.
    root = Directory(
      (await Directory.systemTemp.createTemp(
        'agp-e5-test-',
      )).resolveSymbolicLinksSync(),
    );
    pins = {};
    for (final role in E5ArtifactRole.values) {
      // These are inert synthetic bytes, not model weights or native libraries.
      final bytes = utf8.encode(switch (role) {
        E5ArtifactRole.modelConfig => jsonEncode(config),
        E5ArtifactRole.tokenizerConfig => jsonEncode(tokenizerConfig),
        E5ArtifactRole.tokenizer => jsonEncode(tokenizer),
        _ => 'synthetic fixture for ${role.name}',
      });
      await File.fromUri(root.uri.resolve(role.name)).writeAsBytes(bytes);
      pins[role] = E5ArtifactPin(
        path: role.name,
        sha256Hex: sha256.convert(bytes).toString(),
        bytes: bytes.length,
      );
    }
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'verifies all required files and stable identity without native loading',
    () async {
      final bundle = await manifest().verifyInstalled(root);
      expect(bundle.paths.length, 6);
      expect(bundle.manifest.id, manifest().id);
      expect(
        bundle.manifest.id,
        isNot(manifest(runtime: 'changed-runtime').id),
      );
      expect(() => bundle.paths.clear(), throwsUnsupportedError);
      pins.clear();
      expect(bundle.manifest.artifacts.length, 6);
    },
  );

  test(
    'rejects same-length tampering, missing files and symlink escape',
    () async {
      final model = File.fromUri(root.uri.resolve('model'));
      final original = await model.readAsBytes();
      final changed = [...original]..[0] ^= 1;
      await model.writeAsBytes(changed);
      await expectLater(
        manifest().verifyInstalled(root),
        throwsFormatException,
      );
      await model.delete();
      await expectLater(
        manifest().verifyInstalled(root),
        throwsA(
          isA<FileSystemException>().having(
            (error) => error.path,
            'missing artifact path',
            model.path,
          ),
        ),
      );
      final outside = await File('${root.path}-outside').writeAsBytes(original);
      try {
        await Link(model.path).create(outside.path);
        await expectLater(
          manifest().verifyInstalled(root),
          throwsFormatException,
        );
      } finally {
        await outside.delete();
      }
    },
  );

  test(
    'rejects traversal, incomplete pins, duplicate paths and invalid digests',
    () {
      for (final path in ['../x', '/tmp/x', 'a/../x', 'a\\x', 'a//x', './x']) {
        expect(
          () => E5ArtifactPin(path: path, sha256Hex: 'a' * 64, bytes: 1),
          throwsArgumentError,
        );
      }
      expect(
        () => E5ArtifactPin(path: 'x', sha256Hex: 'x' * 64, bytes: 1),
        throwsArgumentError,
      );
      final saved = pins[E5ArtifactRole.model]!;
      pins.remove(E5ArtifactRole.model);
      expect(manifest, throwsArgumentError);
      pins[E5ArtifactRole.model] = saved;
      pins[E5ArtifactRole.runtimeLibrary] = saved;
      expect(manifest, throwsArgumentError);
    },
  );

  test(
    'metadata uses Unigram tokenizer with pad 1 despite model config pad 0',
    () {
      final e5 = EmbeddingModels.e5Small;
      validateModelMetadata(e5, config, tokenizerConfig, tokenizer);
      for (final changed in [
        {...config, 'hidden_size': 768},
        {...config, 'model_type': 'xlm-roberta'},
        {...config, 'vocab_size': 250002},
        {...config, 'max_position_embeddings': 256},
      ]) {
        expect(
          () => validateModelMetadata(e5, changed, tokenizerConfig, tokenizer),
          throwsFormatException,
        );
      }
      for (final changed in [
        {
          ...tokenizer,
          'model': {'type': 'WordPiece'},
        },
        {
          ...tokenizer,
          'truncation': {'max_length': 512},
        },
        {
          ...tokenizer,
          'padding': {'pad_id': 0},
        },
        {...tokenizer, 'added_tokens': <Object>[]},
        {
          ...tokenizer,
          'post_processor': {'type': 'BertProcessing'},
        },
      ]) {
        expect(
          () => validateModelMetadata(e5, config, tokenizerConfig, changed),
          throwsFormatException,
        );
      }
    },
  );
}
