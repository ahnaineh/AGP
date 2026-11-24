import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp_transcription/agp_transcription.dart';

Future<void> main(List<String> args) async {
  if (args.first == '--driver') {
    final transport = WhisperCliTransport(
      executablePath: Platform.resolvedExecutable,
      modelPath: args[1],
      scratchRoot: Directory(args[2]),
    );
    stdout.write(
      await transport.transcribe(
        Uint8List.fromList([0]),
        SpeechLanguage.english,
      ),
    );
    return;
  }
  final outputIndex = args.indexOf('--output-file');
  if (outputIndex < 0 || outputIndex + 1 >= args.length) exit(41);
  await File('${args[outputIndex + 1]}.json').writeAsString(
    jsonEncode({
      'systemRootPresent':
          Platform.environment['SystemRoot']?.isNotEmpty == true,
      'privateMarkerPresent': Platform.environment.containsKey(
        'AGP_TRANSCRIPTION_TEST_SECRET',
      ),
    }),
  );
}
