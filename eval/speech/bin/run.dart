import 'dart:io';

import 'package:agp_speech_eval/evaluation.dart';

Future<void> main(List<String> args) async {
  exitCode = await runEvaluation(args);
}
