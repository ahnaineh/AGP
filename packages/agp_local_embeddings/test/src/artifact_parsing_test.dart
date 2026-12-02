import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:test/test.dart';

void main() {
  final hash = '1a' * 32;
  final revision = '0f' * 20;

  E5ArtifactPin pin(String path, String digest) =>
      E5ArtifactPin(path: path, sha256Hex: digest, bytes: 1);

  test(
    'artifact pins require safe ASCII paths and exactly 64 lowercase hex digits',
    () {
      expect(pin('aZ_9/b.-c.bin', hash).sha256Hex, hash);
      for (final path in [
        '',
        '/a',
        '../a',
        'a//b',
        'a/./b',
        'a\b',
        'é.bin',
        'a\n',
        r'a\b',
      ]) {
        expect(() => pin(path, hash), throwsArgumentError, reason: path);
      }
      for (final digest in [
        hash.toUpperCase(),
        hash.substring(1),
        '${hash}0',
        'g${hash.substring(1)}',
        '${hash.substring(1)}\n',
      ]) {
        expect(() => pin('file', digest), throwsArgumentError, reason: digest);
      }
    },
  );

  test('model revisions require exactly 40 lowercase hex digits', () {
    E5BundleManifest manifest(String modelRevision) => E5BundleManifest(
      modelRevision: modelRevision,
      runtimeIdentity: 'runtime',
      tokenizerIdentity: 'tokenizer',
      quantization: 'none',
      artifacts: {
        for (final role in E5ArtifactRole.values) role: pin(role.name, hash),
      },
    );

    expect(manifest(revision).modelRevision, revision);
    for (final invalid in [
      revision.toUpperCase(),
      revision.substring(1),
      '${revision}0',
      'g${revision.substring(1)}',
    ]) {
      expect(() => manifest(invalid), throwsArgumentError, reason: invalid);
    }
  });
}
