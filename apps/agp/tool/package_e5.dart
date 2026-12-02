import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: dart tool/package_e5.dart <bundle-model-dir> <build-cache>',
    );
    exitCode = 64;
    return;
  }
  final destination = Directory(args[0]);
  final cache = Directory(args[1]);
  final manifest = DesktopX64E5Bundle.manifest;
  final sourcePath = Platform.environment['AGP_E5_PACKAGE_SOURCE'];
  final Directory source;
  if (sourcePath == null || sourcePath.isEmpty) {
    await DesktopX64E5Bundle.install(cache);
    source = cache;
  } else {
    final selected = p.normalize(p.absolute(sourcePath));
    source = Directory(
      p.basename(selected) == manifest.id ? p.dirname(selected) : selected,
    );
  }

  final verified = await DesktopX64E5Bundle.verifyInstalled(source);
  final version = await Directory(p.join(destination.path, manifest.id))
      .create(recursive: true);
  for (final entry in verified.paths.entries) {
    await File(entry.value)
        .copy(p.join(version.path, manifest.artifacts[entry.key]!.path));
  }
  await DesktopX64E5Bundle.verifyInstalled(destination);
  stdout.writeln('Packaged verified E5 bundle ${manifest.id}');
}
