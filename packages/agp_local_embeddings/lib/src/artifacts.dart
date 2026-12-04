import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'profiles.dart';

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
    final paths = await verifyPinnedFiles(
      directory,
      artifacts,
      EmbeddingModels.e5Small,
    );
    return VerifiedE5Bundle._(
      this,
      await directory.resolveSymbolicLinks(),
      paths,
    );
  }
}

final class VerifiedE5Bundle {
  VerifiedE5Bundle._(this.manifest, this.directory, this.paths);
  final E5BundleManifest manifest;
  final String directory;
  final Map<E5ArtifactRole, String> paths;
}
