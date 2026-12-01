import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'artifacts.dart';

const _revision = '614241f622f53c4eeff9890bdc4f31cfecc418b3';
const _modelBase =
    'https://huggingface.co/intfloat/multilingual-e5-small/resolve/$_revision';

typedef _Download = (String url, E5ArtifactPin pin);

/// Explicit provisioning for the pinned desktop x64 CPU bundle. Installation
/// downloads public artifacts only. Opening an installation is local-only.
abstract final class DesktopX64E5Bundle {
  static const modelArtifact =
      'intfloat/multilingual-e5-small/onnx/model_qint8_avx512_vnni.onnx';

  static final _runtime = Platform.isWindows
      ? E5ArtifactPin(
          path: 'onnxruntime.dll',
          sha256Hex:
              'ef720fc44a4ea48626bfe1ebd29642de20222d7f104a509ea305d9f3cb3b7850',
          bytes: 16119840,
        )
      : E5ArtifactPin(
          path: 'libonnxruntime.so.1.24.4',
          sha256Hex:
              '2d518e11c7767f9fdc4413bdbeb45acf30db504ff76a82fc19d9238a3f9f6c24',
          bytes: 22159232,
        );

  // PyPI publishes a digest for the wheel. Its RECORD pins the extracted library.
  // The Python ABI in the wheel filename concerns its Python extension only.
  static final _wheel = Platform.isWindows
      ? (
          'https://files.pythonhosted.org/packages/dd/59/8febe015f391aa1757fa5ba82c759ea4b6c14ef970132efb5e316665ba61/onnxruntime-1.24.4-cp311-cp311-win_amd64.whl',
          E5ArtifactPin(
            path: 'onnxruntime.whl',
            sha256Hex:
                'b43b63eb24a2bc8fc77a09be67587a570967a412cccb837b6245ccb546691153',
            bytes: 12594863,
          ),
        )
      : (
          'https://files.pythonhosted.org/packages/d5/b6/7a4df417cdd01e8f067a509e123ac8b31af450a719fa7ed81787dd6057ec/onnxruntime-1.24.4-cp311-cp311-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl',
          E5ArtifactPin(
            path: 'onnxruntime.whl',
            sha256Hex:
                'e54ad52e61d2d4618dcff8fa1480ac66b24ee2eab73331322db1049f11ccf330',
            bytes: 17222993,
          ),
        );

  static final _downloads = <E5ArtifactRole, _Download>{
    E5ArtifactRole.model: (
      '$_modelBase/onnx/model_qint8_avx512_vnni.onnx?download=true',
      E5ArtifactPin(
        path: 'model.onnx',
        sha256Hex:
            'dd476dd0c2514e9b9be83aeb3853fac0763e0bdf4a71645407587d77c48a2d88',
        bytes: 118346824,
      ),
    ),
    E5ArtifactRole.tokenizer: (
      '$_modelBase/tokenizer.json?download=true',
      E5ArtifactPin(
        path: 'tokenizer.json',
        sha256Hex:
            '0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39',
        bytes: 17082730,
      ),
    ),
    E5ArtifactRole.modelConfig: (
      '$_modelBase/config.json',
      E5ArtifactPin(
        path: 'config.json',
        sha256Hex:
            '69137736cab8b8903a07fe8afaafdda25aac55415a12a55d1bffa9f581abf959',
        bytes: 655,
      ),
    ),
    E5ArtifactRole.tokenizerConfig: (
      '$_modelBase/tokenizer_config.json',
      E5ArtifactPin(
        path: 'tokenizer_config.json',
        sha256Hex:
            'a1d6bc8734a6f635dc158508bef000f8e2e5a759c7d92f984b2c86e5ff53425b',
        bytes: 443,
      ),
    ),
    E5ArtifactRole.tokenizerLibrary: Platform.isWindows
        ? (
            'https://github.com/Yusufihsangorgel/tokenizers/releases/download/v0.5.0/tokenizers_ffi-windows-x64.dll',
            E5ArtifactPin(
              path: 'tokenizers_ffi.dll',
              sha256Hex:
                  'bb3c5d7d5ab2e72f366759fabd4062f49b088b43ad7b35228ba38bd4b9355432',
              bytes: 3736576,
            ),
          )
        : (
            'https://github.com/Yusufihsangorgel/tokenizers/releases/download/v0.5.0/libtokenizers_ffi-linux-x64.so',
            E5ArtifactPin(
              path: 'libtokenizers_ffi.so',
              sha256Hex:
                  'f5704a92ea236eb14ddc37d5c9dbbf2caac1cf9eba074ea7b28e9a1afd49a1f8',
              bytes: 4457048,
            ),
          ),
  };

  static final manifest = E5BundleManifest(
    modelRevision: _revision,
    runtimeIdentity:
        'onnxruntime-1.24.4-api24-${Platform.operatingSystem}-x64-cpu-sequential-intra1-extended',
    tokenizerIdentity: 'hf-tokenizers-ffi-0.5.0-rust-0.20.4-$_revision',
    quantization: 'qint8-avx512-vnni-export',
    artifacts: {
      for (final entry in _downloads.entries) entry.key: entry.value.$2,
      E5ArtifactRole.runtimeLibrary: _runtime,
    },
  );

  static int get downloadBytes =>
      _wheel.$2.bytes +
      _downloads.values.fold(0, (sum, file) => sum + file.$2.bytes);

  static bool get supported =>
      Abi.current() == Abi.linuxX64 || Abi.current() == Abi.windowsX64;

  static void requireSupportedPlatform() {
    if (!supported) {
      throw UnsupportedError(
        'Native E5 is provisioned for Linux and Windows x64',
      );
    }
  }

  /// Downloads at most [downloadBytes] bytes of artifact bodies per install.
  /// Call explicitly in response to opting into local embeddings.
  static Future<Directory> install(Directory appModelDirectory) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..autoUncompress = false;
    try {
      return await _install(appModelDirectory, (url, pin, target) async {
        final request = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 60));
        final response = await request.close().timeout(
          const Duration(seconds: 60),
        );
        if (response.statusCode != HttpStatus.ok ||
            (response.contentLength != -1 &&
                response.contentLength != pin.bytes)) {
          throw HttpException(
            'Unexpected response for E5 artifact ${pin.path}',
          );
        }
        return _copyVerified(
          response.timeout(const Duration(seconds: 60)),
          pin,
          target,
        );
      });
    } finally {
      client.close(force: true);
    }
  }

  /// Imports the same pinned artifacts from removable media or a download cache.
  /// The cache filenames are the manifest's paths, plus `onnxruntime.whl` in
  /// place of the extracted runtime library.
  static Future<Directory> installFromDirectory(
    Directory appModelDirectory,
    Directory source,
  ) => _install(
    appModelDirectory,
    (_, pin, target) => _copyVerified(
      File(p.join(source.path, pin.path)).openRead(),
      pin,
      target,
    ),
  );

  static Directory _versionDirectory(Directory root) =>
      Directory(p.join(root.absolute.path, manifest.id));

  static Future<VerifiedE5Bundle> verifyInstalled(Directory appModelDirectory) {
    requireSupportedPlatform();
    return _verify(_versionDirectory(appModelDirectory));
  }

  static Future<VerifiedE5Bundle> _verify(Directory version) async {
    if (await FileSystemEntity.type(version.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw FileSystemException(
        'Pinned E5 installation directory is missing or invalid',
        version.path,
      );
    }
    final expectedPaths = manifest.artifacts.values
        .map((pin) => pin.path)
        .toSet();
    await for (final child in version.list(followLinks: false)) {
      if (!expectedPaths.contains(p.basename(child.path))) {
        throw FileSystemException(
          'Unexpected entry in pinned E5 installation',
          child.path,
        );
      }
    }
    return manifest.verifyInstalled(version);
  }

  static Future<Directory> _install(
    Directory root,
    Future<void> Function(String, E5ArtifactPin, File) fetch,
  ) async {
    requireSupportedPlatform();
    final version = _versionDirectory(root);
    if (await FileSystemEntity.type(version.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      await _verify(version);
      return version;
    }
    await root.create(recursive: true);
    final stage = await root.createTemp('.e5-install-');
    try {
      for (final (url, pin) in [..._downloads.values, _wheel]) {
        await fetch(url, pin, File(p.join(stage.path, pin.path)));
      }
      final wheel = File(p.join(stage.path, _wheel.$2.path));
      final runtime = File(p.join(stage.path, _runtime.path));
      final wheelPath = wheel.path;
      final runtimePath = runtime.path;
      await Isolate.run(
        () => _extractRuntime(wheelPath, runtimePath, _runtime.bytes),
      );
      await wheel.delete();
      await _verify(stage);
      try {
        await stage.rename(version.path);
      } on FileSystemException {
        // A concurrent installer may have published the same complete version.
        if (!await version.exists()) rethrow;
        await _verify(version);
      }
      return version;
    } finally {
      if (await stage.exists()) await stage.delete(recursive: true);
    }
  }

  static Future<void> _copyVerified(
    Stream<List<int>> source,
    E5ArtifactPin pin,
    File destination,
  ) async {
    final out = await destination.open(mode: FileMode.write);
    var bytes = 0;
    try {
      await for (final chunk in source) {
        bytes += chunk.length;
        if (bytes > pin.bytes) {
          throw FormatException('Oversized E5 artifact: ${pin.path}');
        }
        await out.writeFrom(chunk);
      }
    } finally {
      await out.close();
    }
    if (bytes != pin.bytes ||
        (await sha256.bind(destination.openRead()).first).toString() !=
            pin.sha256Hex) {
      throw FormatException('E5 artifact verification failed: ${pin.path}');
    }
  }
}

void _extractRuntime(String wheelPath, String target, int expectedBytes) {
  final source = InputFileStream(wheelPath);
  try {
    final zip = ZipDecoder().decodeStream(source);
    final entry = zip.findFile('onnxruntime/capi/${p.basename(target)}');
    if (entry == null || !entry.isFile || entry.size != expectedBytes) {
      throw const FormatException(
        'Pinned runtime wheel has an invalid library entry',
      );
    }
    final output = OutputFileStream(target);
    try {
      entry.writeContent(output);
    } finally {
      output.closeSync();
    }
  } finally {
    source.closeSync();
  }
}
