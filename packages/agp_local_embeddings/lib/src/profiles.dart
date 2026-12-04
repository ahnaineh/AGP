import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'artifacts.dart';
import 'encoding.dart';

enum EmbeddingPooling { mean, cls }

/// Model files a profile needs. The bundle supplies the native libraries.
const modelFileRoles = {
  E5ArtifactRole.model,
  E5ArtifactRole.tokenizer,
  E5ArtifactRole.modelConfig,
  E5ArtifactRole.tokenizerConfig,
};

/// One XLM-R SentencePiece encoder that runs on the bundled ONNX Runtime and
/// tokenizer library. Every file is pinned to a Hugging Face commit and hash.
final class EmbeddingModelProfile {
  EmbeddingModelProfile({
    required this.id,
    required this.displayName,
    required this.repo,
    required this.revision,
    required Map<E5ArtifactRole, (String, E5ArtifactPin)> files,
    required this.architecture,
    required this.dimensions,
    required this.maxTokens,
    required this.vocabSize,
    required this.queryPrefix,
    required this.passagePrefix,
    required this.pooling,
    required this.quantization,
    this.normalize = true,
    this.padId = 1,
    this.bundled = false,
  }) : files = Map.unmodifiable(files) {
    validate();
  }

  final String id, displayName, repo, revision, architecture, quantization;
  final String queryPrefix, passagePrefix;

  /// Remote path inside [repo] at [revision], and the local pinned file.
  final Map<E5ArtifactRole, (String, E5ArtifactPin)> files;
  final int dimensions, maxTokens, vocabSize, padId;
  final EmbeddingPooling pooling;
  final bool normalize, bundled;

  static final huggingFace = Uri.parse('https://huggingface.co');

  /// Pinned download URL. [source] replaces the host for offline tests only.
  Uri url(E5ArtifactRole role, {Uri? source}) => (source ?? huggingFace)
      .resolve('$repo/resolve/$revision/${files[role]!.$1}');

  int get downloadBytes =>
      files.values.fold(0, (sum, file) => sum + file.$2.bytes);

  Map<E5ArtifactRole, E5ArtifactPin> get pins => {
    for (final entry in files.entries) entry.key: entry.value.$2,
  };

  /// Directory name for a download. It changes whenever any pin changes.
  String get installName {
    final pinned = jsonEncode([
      repo,
      revision,
      for (final role in modelFileRoles) files[role]!.$2.toJson(),
    ]);
    return '$id-${sha256.convert(utf8.encode(pinned)).toString().substring(0, 16)}';
  }

  /// Identifies tokens, pooling and normalisation for the embedding index.
  String get encoding =>
      '$id-${queryPrefix.isEmpty ? 'raw' : 'prefix'}-specials$maxTokens-'
      '${pooling.name}-${normalize ? 'l2' : 'raw'}-$dimensions-v1';

  String format(String text, E5Mode mode) =>
      '${mode == E5Mode.query ? queryPrefix : passagePrefix}$text';

  void validate() {
    final pinPaths = files.values.map((file) => file.$2.path).toSet();
    if (!RegExp(r'^[a-z0-9][a-z0-9.-]*$').hasMatch(id) ||
        displayName.trim().isEmpty ||
        !RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repo) ||
        !RegExp(r'^[0-9a-f]{40}$').hasMatch(revision) ||
        files.keys.toSet().length != modelFileRoles.length ||
        !files.keys.toSet().containsAll(modelFileRoles) ||
        pinPaths.length != files.length ||
        pinPaths.any((path) => path.contains('/')) ||
        files.values.any(
          (file) =>
              file.$1.isEmpty ||
              file.$1.startsWith('/') ||
              file.$1.split('/').any((part) => part == '..' || part.isEmpty),
        ) ||
        architecture.isEmpty ||
        quantization.isEmpty ||
        dimensions < 1 ||
        maxTokens < 3 ||
        vocabSize < 3 ||
        padId < 0 ||
        padId >= vocabSize ||
        queryPrefix != queryPrefix.trimLeft() ||
        passagePrefix != passagePrefix.trimLeft()) {
      throw ArgumentError('Invalid embedding model profile: $id');
    }
  }

  /// Verifies a downloaded model directory: exact bytes, hashes and metadata.
  Future<Map<E5ArtifactRole, String>> verifyInstalled(Directory directory) =>
      verifyPinnedFiles(directory, pins, this);
}

/// Checks each pinned file in [directory], then its metadata against [profile].
Future<Map<E5ArtifactRole, String>> verifyPinnedFiles(
  Directory directory,
  Map<E5ArtifactRole, E5ArtifactPin> pins,
  EmbeddingModelProfile profile,
) async {
  final root = await directory.resolveSymbolicLinks();
  final paths = <E5ArtifactRole, String>{};
  for (final MapEntry(key: role, value: pin) in pins.entries) {
    final path = p.joinAll([root, ...pin.path.split('/')]);
    final file = File(path);
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      throw FileSystemException('Missing pinned model file', path);
    }
    if (type != FileSystemEntityType.file ||
        await file.resolveSymbolicLinks() != path ||
        !p.isWithin(root, path)) {
      throw FormatException('Expected a regular model file: ${pin.path}');
    }
    if (await file.length() != pin.bytes ||
        (await sha256.bind(file.openRead()).first).toString() !=
            pin.sha256Hex) {
      throw FormatException('Model file failed verification: ${pin.path}');
    }
    paths[role] = path;
  }
  // Read the metadata as a second snapshot and check its hash again.
  Future<Map<String, dynamic>> metadata(E5ArtifactRole role) async {
    final bytes = await File(paths[role]!).readAsBytes();
    if (sha256.convert(bytes).toString() != pins[role]!.sha256Hex) {
      throw FormatException('Model metadata changed during verification');
    }
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }

  validateModelMetadata(
    profile,
    await metadata(E5ArtifactRole.modelConfig),
    await metadata(E5ArtifactRole.tokenizerConfig),
    await metadata(E5ArtifactRole.tokenizer),
  );
  return Map.unmodifiable(paths);
}

/// The config names the encoder, not its tokenizer. Every shipped profile uses
/// the XLM-R SentencePiece tokenizer: `<s>`=0, `<pad>`=[padId], `</s>`=2.
void validateModelMetadata(
  EmbeddingModelProfile profile,
  Map<String, dynamic> config,
  Map<String, dynamic> tokenizerConfig,
  Map<String, dynamic> tokenizer,
) {
  final positions = config['max_position_embeddings'];
  final tokenizerMax = tokenizerConfig['model_max_length'];
  if (config['model_type'] != profile.architecture ||
      config['hidden_size'] != profile.dimensions ||
      positions is! int ||
      positions < profile.maxTokens ||
      config['vocab_size'] != profile.vocabSize ||
      tokenizerConfig['tokenizer_class'] != 'XLMRobertaTokenizer' ||
      tokenizerMax is! int ||
      tokenizerMax < profile.maxTokens ||
      tokenizerConfig['pad_token'] != '<pad>' ||
      (tokenizer['model'] as Map<String, dynamic>?)?['type'] != 'Unigram' ||
      tokenizer['truncation'] != null ||
      tokenizer['padding'] != null) {
    throw FormatException(
      'Unsupported ${profile.displayName} model/tokenizer metadata',
    );
  }
  final added = tokenizer['added_tokens'] as List<dynamic>?;
  for (final (id, token) in [
    (0, '<s>'),
    (profile.padId, '<pad>'),
    (2, '</s>'),
  ]) {
    if (added == null ||
        !added.any(
          (dynamic item) =>
              item is Map<String, dynamic> &&
              item['id'] == id &&
              item['content'] == token &&
              item['special'] == true,
        )) {
      throw FormatException('Incorrect ${profile.displayName} special tokens');
    }
  }
  final processor = tokenizer['post_processor'] as Map<String, dynamic>?;
  final validSingle = switch (processor?['single']) {
    [
      {'SpecialToken': {'id': '<s>', 'type_id': 0}},
      {'Sequence': {'id': 'A', 'type_id': 0}},
      {'SpecialToken': {'id': '</s>', 'type_id': 0}},
    ] =>
      true,
    _ => false,
  };
  final validSpecials = switch (processor?['special_tokens']) {
    {'<s>': {'ids': [0]}, '</s>': {'ids': [2]}} => true,
    _ => false,
  };
  if (processor?['type'] != 'TemplateProcessing' ||
      !validSingle ||
      !validSpecials) {
    throw FormatException(
      'Unsupported ${profile.displayName} single-sequence token template',
    );
  }
}

E5ArtifactPin _pin(String path, String sha256Hex, int bytes) =>
    E5ArtifactPin(path: path, sha256Hex: sha256Hex, bytes: bytes);

/// Shipped profiles. Hashes come from the pinned Hugging Face commits: LFS
/// SHA-256 for large files, and a local download for small JSON files.
abstract final class EmbeddingModels {
  static final e5Small = EmbeddingModelProfile(
    id: 'multilingual-e5-small',
    displayName: 'Multilingual E5 small',
    repo: 'intfloat/multilingual-e5-small',
    revision: '614241f622f53c4eeff9890bdc4f31cfecc418b3',
    bundled: true,
    files: {
      E5ArtifactRole.model: (
        'onnx/model_qint8_avx512_vnni.onnx',
        _pin(
          'model.onnx',
          'dd476dd0c2514e9b9be83aeb3853fac0763e0bdf4a71645407587d77c48a2d88',
          118346824,
        ),
      ),
      E5ArtifactRole.tokenizer: (
        'tokenizer.json',
        _pin(
          'tokenizer.json',
          '0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39',
          17082730,
        ),
      ),
      E5ArtifactRole.modelConfig: (
        'config.json',
        _pin(
          'config.json',
          '69137736cab8b8903a07fe8afaafdda25aac55415a12a55d1bffa9f581abf959',
          655,
        ),
      ),
      E5ArtifactRole.tokenizerConfig: (
        'tokenizer_config.json',
        _pin(
          'tokenizer_config.json',
          'a1d6bc8734a6f635dc158508bef000f8e2e5a759c7d92f984b2c86e5ff53425b',
          443,
        ),
      ),
    },
    architecture: 'bert',
    dimensions: 384,
    maxTokens: 512,
    vocabSize: 250037,
    queryPrefix: 'query: ',
    passagePrefix: 'passage: ',
    pooling: EmbeddingPooling.mean,
    quantization: 'qint8-avx512-vnni-export',
  );

  static final e5Base = EmbeddingModelProfile(
    id: 'multilingual-e5-base',
    displayName: 'Multilingual E5 base',
    repo: 'intfloat/multilingual-e5-base',
    revision: 'd128750597153bb5987e10b1c3493a34e5a4502a',
    files: {
      E5ArtifactRole.model: (
        'onnx/model_qint8_avx512_vnni.onnx',
        _pin(
          'model.onnx',
          '2523551878658b305550d8759443822dbfda9ed9c8012ef2c354ba2c5b9de503',
          278686411,
        ),
      ),
      E5ArtifactRole.tokenizer: (
        'tokenizer.json',
        _pin(
          'tokenizer.json',
          '62c24cdc13d4c9952d63718d6c9fa4c287974249e16b7ade6d5a85e7bbb75626',
          17082660,
        ),
      ),
      E5ArtifactRole.modelConfig: (
        'config.json',
        _pin(
          'config.json',
          '9dab198f24c8c0879e481cf7822005d5ecbceedbacb390ffafa594e28d31bac4',
          694,
        ),
      ),
      E5ArtifactRole.tokenizerConfig: (
        'tokenizer_config.json',
        _pin(
          'tokenizer_config.json',
          'efb5c0d09722e5fe59a462cd2a9976ee216d55b037597d997cd3fe833216da15',
          418,
        ),
      ),
    },
    architecture: 'xlm-roberta',
    dimensions: 768,
    maxTokens: 512,
    vocabSize: 250002,
    queryPrefix: 'query: ',
    passagePrefix: 'passage: ',
    pooling: EmbeddingPooling.mean,
    quantization: 'qint8-avx512-vnni-export',
  );

  /// BAAI's own ONNX export needs a 2.3 GB external-data file. Xenova's int8
  /// export of the same model is one file with a `last_hidden_state` output.
  static final bgeM3 = EmbeddingModelProfile(
    id: 'bge-m3',
    displayName: 'BGE-M3',
    repo: 'Xenova/bge-m3',
    revision: '4de13258303883538bd53b696b452bf8099f0858',
    files: {
      E5ArtifactRole.model: (
        'onnx/model_int8.onnx',
        _pin(
          'model.onnx',
          'a206e10e995aa2a833924bcd725ba5dd6c3425cd34bac3cf2b5677cd2a1c51d6',
          568456694,
        ),
      ),
      E5ArtifactRole.tokenizer: (
        'tokenizer.json',
        _pin(
          'tokenizer.json',
          '6710678b12670bc442b99edc952c4d996ae309a7020c1fa0096dd245c2faf790',
          17082821,
        ),
      ),
      E5ArtifactRole.modelConfig: (
        'config.json',
        _pin(
          'config.json',
          '734a79bf12d388c1467a4e3ab625f45de7f6906cffcfb93a1eca1787504bed95',
          770,
        ),
      ),
      E5ArtifactRole.tokenizerConfig: (
        'tokenizer_config.json',
        _pin(
          'tokenizer_config.json',
          '7e4c1cc848840aeccdd763458c18dd525eb0f795c992e00ebe9c28554e7db2d4',
          1173,
        ),
      ),
    },
    architecture: 'xlm-roberta',
    dimensions: 1024,
    maxTokens: 8192,
    vocabSize: 250002,
    queryPrefix: '',
    passagePrefix: '',
    pooling: EmbeddingPooling.cls,
    quantization: 'int8-dynamic-export',
  );

  static final all = List<EmbeddingModelProfile>.unmodifiable([
    e5Small,
    e5Base,
    bgeM3,
  ]);

  static EmbeddingModelProfile byId(String? id) =>
      all.firstWhere((profile) => profile.id == id, orElse: () => e5Small);
}
