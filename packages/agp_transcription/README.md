# AGP transcription

This independent Dart package implements the batch boundary from the [transcription design](../../docs/subsystems/transcription/README.md) and the stage-specific [data policy](../../docs/platform/data-policy.md). The included adapter runs a caller-selected, preinstalled `whisper.cpp` CLI with caller-selected weights. Model and revision IDs are required on the binding and every request. The adapter does not install a runtime or weights or choose a default model.

```dart
import 'dart:io';
import 'package:agp_transcription/agp_transcription.dart';

Future<FinalizedTranscriptionWindow> transcribeWindow(
  File wav,
  String assetId,
  String windowId,
  SpeechLanguage language,
  String executablePath,
  String weightsPath,
  String modelId,
  String modelRevision,
) async {
  final adapter = WhisperTranscriptionAdapter(
    modelId: modelId,
    modelRevision: modelRevision,
    transport: WhisperCliTransport(
      executablePath: executablePath,
      modelPath: weightsPath,
    ),
  );
  final service = TranscriptionService([adapter]);
  return service.finalizeWindow(TranscriptionRequest.file(
    model: adapter.model,
    audioId: assetId,
    windowId: windowId,
    language: language,
    wav: wav,
  ));
}
```

- **Dispatch.** Selection is exact across provider, model, revision, and locality. A missing binding or failed attempt surfaces to the caller. The service performs no retries or fallback. Injected remote adapters require affirmative host policy on each attempt before receiving audio. The package ships no remote transport. The host must supply a trusted local executable and weights. The service does not sandbox injected code or authenticate its declarations.
- **Input and timestamps.** Use a complete mono 16 kHz PCM16 WAV per window, opened from a file or supplied through a finite byte stream. The host prepares any resampled derivative and owns the map from window-relative segment offsets to original frames and meeting time. Preserve source tracks and gaps in that map. Arabic and automatic language detection require multilingual weights. The adapter validates the JSON language metadata before accepting any segments. Automatic selection provides one reported language for the window, with no per-word language attribution.
- **Finality and speakers.** The replaceable interface supports provisional updates and final segments. The batch adapter emits finals only, with anonymous speaker attribution unknown. A diarization label from a future adapter is scoped and carries its model provenance. Person identity belongs to the host's confirmed speaker mapping.
- **Checkpointing and revisions.** Assign stable audio and window IDs before dispatch. After a clean close, `finalizeWindow` returns an immutable batch, including an empty batch for successful no-speech output. Stage that batch durably before publishing. Within the stored batch, `(audioId, windowId, ordinal)` identifies a segment. Replay the stored payload on publish retry, then mark the window complete. A fresh inference can change segmentation or wording. Corrections and model reruns need an explicit source revision or replacement in the host. This package has no source database or durable job store.
- **Limits and lifecycle.** The adapter buffers at most 32 MiB of WAV bytes by default and gives up after 30 seconds of input inactivity. The CLI transport uses a unique scratch directory and a five-minute child-process deadline by default. It reaps the directly launched process on timeout and removes job files on normal return or error. Stream cancellation does not directly interrupt a running CLI. Crash recovery and scratch retention remain host concerns.
- **Child-process environment.** Parent environment inheritance stays disabled. On Windows the CLI receives only `SystemRoot`, `WINDIR`, `PATH`, `TEMP` and `TMP`, when present. This retains OS loading and temporary-file context without forwarding provider keys or unrelated parent values. A Windows native regression probe verifies that an OS variable is present and a private parent marker is absent. Linux retains its existing empty-environment behavior.

The CLI flags and JSON fields follow the [whisper.cpp CLI implementation](https://github.com/ggml-org/whisper.cpp/blob/master/examples/cli/cli.cpp). The [speech evaluation](../../eval/speech/README.md) records offline verification and the limits of that evidence.

A separate [Windows development experiment](../../eval/speech/results/README.md) ran two real multilingual models on one permitted recording. Process startup improved with the OS-variable allowlist, but timestamp rejection and hallucinated words on silence remain open. Passing package tests does not establish real-meeting accuracy or validate Linux physical capture.
