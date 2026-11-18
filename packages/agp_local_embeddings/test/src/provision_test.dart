import 'dart:ffi';
import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:test/test.dart';

void main() {
  test('pinned provisioning stays within the download budget', () {
    expect(LinuxX64E5Bundle.downloadBytes, lessThanOrEqualTo(800000000));
    expect(LinuxX64E5Bundle.manifest.artifacts.keys.toSet(), {
      ...E5ArtifactRole.values,
    });
  });

  test(
    'a corrupt import never publishes a usable or partial installation',
    () async {
      final root = await Directory.systemTemp.createTemp('e5-invalid-');
      addTearDown(() => root.delete(recursive: true));
      final cache = await root.createTemp('cache-');
      final install = Directory('${root.path}/models');
      await File('${cache.path}/model.onnx').writeAsString('corrupt');
      await expectLater(
        LinuxX64E5Bundle.installFromDirectory(install, cache),
        throwsFormatException,
      );
      expect(await install.list().toList(), isEmpty);
      await expectLater(
        LinuxX64E5Bundle.verifyInstalled(install),
        throwsA(isA<FileSystemException>()),
      );
    },
    skip: !Platform.isLinux || Abi.current() != Abi.linuxX64,
  );
}
