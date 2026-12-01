import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Every required runtime/model input must be independently pinned by the host.
enum E5ArtifactRole {
  model,
  tokenizer,
  modelConfig,
  tokenizerConfig,
  runtimeLibrary,
  tokenizerLibrary,
}

final class E5ArtifactPin {
  E5ArtifactPin({
    required this.path,
    required this.sha256Hex,
    required this.bytes,
  }) {
    if (path.isEmpty ||
        !path.codeUnits.every(_isArtifactPathCharacter) ||
        p.posix.isAbsolute(path) ||
        path
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        !_isLowerHex(sha256Hex, 64) ||
        bytes < 1) {
      throw ArgumentError(
        'Expected a relative path, SHA-256 and positive length',
      );
    }
  }
  final String path, sha256Hex;
  final int bytes;
  Map<String, Object> toJson() => {
    'path': path,
    'sha256': sha256Hex,
    'bytes': bytes,
  };
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isArtifactPathCharacter(int code) =>
    _isAsciiDigit(code) ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a) ||
    code == 0x5f || // _
    (code >= 0x2d && code <= 0x2f); // - . /

bool _isLowerHex(String value, int length) =>
    value.length == length &&
    value.codeUnits.every(
      (code) => _isAsciiDigit(code) || (code >= 0x61 && code <= 0x66),
    );

/// A trusted provisioning manifest, supplied separately from downloaded bytes.
/// The identity includes every artifact and encoding-affecting runtime setting.
/// This package neither downloads nor creates trusted hashes from an install.
final class E5BundleManifest {
  E5BundleManifest({
    required this.modelRevision,
    required this.runtimeIdentity,
    required this.tokenizerIdentity,
    required this.quantization,
    required Map<E5ArtifactRole, E5ArtifactPin> artifacts,
  }) : artifacts = Map.unmodifiable(artifacts) {
    if (!_isLowerHex(modelRevision, 40) ||
        [
          runtimeIdentity,
          tokenizerIdentity,
          quantization,
        ].any((v) => v.trim().isEmpty) ||
        artifacts.length != E5ArtifactRole.values.length ||
        !artifacts.keys.toSet().containsAll(E5ArtifactRole.values) ||
        artifacts.values.map((pin) => pin.path).toSet().length !=
            artifacts.length) {
      throw ArgumentError('Incomplete E5 bundle manifest');
    }
  }

  final String modelRevision, runtimeIdentity, tokenizerIdentity, quantization;
  final Map<E5ArtifactRole, E5ArtifactPin> artifacts;

  Map<String, Object> toJson() => {
    'version': 1,
    'model': 'intfloat/multilingual-e5-small',
    'modelRevision': modelRevision,
    'runtimeIdentity': runtimeIdentity,
    'tokenizerIdentity': tokenizerIdentity,
    'quantization': quantization,
    'encoding': 'e5-prefix-specials512-maskmean-l2-384-v1',
    'artifacts': {
      for (final role in E5ArtifactRole.values)
        role.name: artifacts[role]!.toJson(),
    },
  };

  String get id => sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();

  /// Point-in-time verification only. Future native provisioning must keep the
  /// installed directory immutable through session creation/use (TOCTOU).
  Future<VerifiedE5Bundle> verifyInstalled(Directory directory) async {
    final root = await directory.resolveSymbolicLinks();
    final paths = <E5ArtifactRole, String>{};
    for (final role in E5ArtifactRole.values) {
      final pin = artifacts[role]!;
      final path = p.joinAll([root, ...pin.path.split('/')]);
      final file = File(path);
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        throw FileSystemException('Missing pinned E5 artifact', path);
      }
      if (type != FileSystemEntityType.file ||
          await file.resolveSymbolicLinks() != path ||
          !p.isWithin(root, path)) {
        throw FormatException(
          'Expected a regular E5 artifact file: ${pin.path}',
        );
      }
      if (await file.length() != pin.bytes ||
          (await sha256.bind(file.openRead()).first).toString() !=
              pin.sha256Hex) {
        throw FormatException('E5 artifact failed verification: ${pin.path}');
      }
      paths[role] = path;
    }
    // Read the metadata as a second snapshot and check its hash again.
    Future<Map<String, dynamic>> metadata(E5ArtifactRole role) async {
      final bytes = await File(paths[role]!).readAsBytes();
      if (sha256.convert(bytes).toString() != artifacts[role]!.sha256Hex) {
        throw FormatException('E5 metadata changed during verification');
      }
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    }

    final config = await metadata(E5ArtifactRole.modelConfig);
    final tokenizerConfig = await metadata(E5ArtifactRole.tokenizerConfig);
    final tokenizer = await metadata(E5ArtifactRole.tokenizer);
    validateE5Metadata(config, tokenizerConfig, tokenizer);
    return VerifiedE5Bundle._(this, root, Map.unmodifiable(paths));
  }
}

final class VerifiedE5Bundle {
  VerifiedE5Bundle._(this.manifest, this.directory, this.paths);
  final E5BundleManifest manifest;
  final String directory;
  final Map<E5ArtifactRole, String> paths;
}

/// BertModel describes the encoder, not its tokenizer algorithm. Padding, if a
/// later batching adapter needs it, must use tokenizer id 1, never config id 0.
void validateE5Metadata(
  Map<String, dynamic> config,
  Map<String, dynamic> tokenizerConfig,
  Map<String, dynamic> tokenizer,
) {
  if (config['model_type'] != 'bert' ||
      config['hidden_size'] != 384 ||
      config['max_position_embeddings'] != 512 ||
      config['vocab_size'] != 250037 ||
      config['pad_token_id'] != 0 ||
      tokenizerConfig['tokenizer_class'] != 'XLMRobertaTokenizer' ||
      tokenizerConfig['model_max_length'] != 512 ||
      tokenizerConfig['pad_token'] != '<pad>' ||
      (tokenizer['model'] as Map<String, dynamic>?)?['type'] != 'Unigram' ||
      tokenizer['truncation'] != null ||
      tokenizer['padding'] != null) {
    throw FormatException('Unsupported E5 model/tokenizer metadata');
  }
  final added = tokenizer['added_tokens'] as List<dynamic>?;
  for (final (id, token) in [(0, '<s>'), (1, '<pad>'), (2, '</s>')]) {
    if (added == null ||
        !added.any(
          (dynamic item) =>
              item is Map<String, dynamic> &&
              item['id'] == id &&
              item['content'] == token &&
              item['special'] == true,
        )) {
      throw FormatException('Incorrect E5 special token ids');
    }
  }
  final processor = tokenizer['post_processor'] as Map<String, dynamic>?;
  final single = processor?['single'];
  final specials = processor?['special_tokens'] as Map<String, dynamic>?;
  final validSingle = switch (single) {
    [
      {'SpecialToken': {'id': '<s>', 'type_id': 0}},
      {'Sequence': {'id': 'A', 'type_id': 0}},
      {'SpecialToken': {'id': '</s>', 'type_id': 0}},
    ] =>
      true,
    _ => false,
  };
  final validSpecials = switch (specials) {
    {'<s>': {'ids': [0]}, '</s>': {'ids': [2]}} => true,
    _ => false,
  };
  if (processor?['type'] != 'TemplateProcessing' ||
      !validSingle ||
      !validSpecials) {
    throw FormatException(
      'Unsupported E5 single-sequence special token template',
    );
  }
}
