import 'dart:io';

import 'package:agp_memory/src/cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runCli(arguments, output: stdout, error: stderr);
}
