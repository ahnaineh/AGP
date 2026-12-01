import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.length > 2) {
    stderr.writeln(
      'Usage: dart run tool/install.dart <app-model-dir> [download-cache]',
    );
    exitCode = 64;
    return;
  }
  final root = Directory(args.first);
  final installed = args.length == 1
      ? await DesktopX64E5Bundle.install(root)
      : await DesktopX64E5Bundle.installFromDirectory(
          root,
          Directory(args.last),
        );
  stdout.writeln(installed.path);
}
