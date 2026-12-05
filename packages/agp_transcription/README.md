# agp_transcription

Runs transcription through an explicit model binding. `TranscriptionService` routes a `TranscriptionRequest`, checks authorization for remote audio, and collects finalized timestamped `TranscriptSegment` values. `WhisperTranscriptionAdapter` and `WhisperCliTransport` run a preinstalled whisper.cpp executable and model locally.

```dart
import 'dart:io';

import 'package:agp_transcription/agp_transcription.dart';

Future<void> main(List<String> args) async {
  final adapter = WhisperTranscriptionAdapter(
    modelId: 'whisper-base',
    modelRevision: 'local-weights-v1',
    transport: WhisperCliTransport(
      executablePath: args[0],
      modelPath: args[1],
    ),
  );
  final window = await TranscriptionService([adapter]).finalizeWindow(
    TranscriptionRequest.file(
      model: adapter.model,
      audioId: 'recording-1',
      windowId: 'window-1',
      language: SpeechLanguage.english,
      wav: File(args[2]),
    ),
  );
  print(window.segments.length);
}
```

Pass the absolute executable and weights paths, then a compatible PCM WAV file. From this directory, run `dart pub get --enforce-lockfile` and `dart test`. [Desktop transcription guide](../../docs/design/subsystems/transcription/README.md).
