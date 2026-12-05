# Transcription and speaker attribution

The desktop transcribes finalized capture WAVs in one diarized batch per recording. It uses the speech provider assigned to the Transcription role in Connections (OpenRouter, Deepgram or Speechmatics). Without an assigned role, it can use the local Faster Whisper and Community-1 engine the user already has. AGP does not install local models or set model weights by default.

Turn recordings or live audio into timestamped, revisioned transcript segments. Preserve the distinction between interim ASR hypotheses, finalized text, user corrections and later speaker-mapping updates. The source service supplies stable IDs/revisions to memory, chat and insights; downstream synthesis must not mistake revised wording for a real change of meeting agreement.

Transcription produces words and timestamps. Diarization estimates which stretches of audio belong to the same anonymous speaker and records the label scope and model provenance. The product design keeps the transcription engine and diarization engine independently selectable, with a transcript-only workflow when diarization is disabled or unavailable. A later diarization pass can use the saved audio without replacing the finalized words. Naming a person requires separate evidence or user confirmation. The desktop batch path currently stores unknown attribution. A capture track, a platform participant and a diarization label are distinct from a confirmed person.

Provider policy applies to audio and derived text. Desktop batch transcription only prepares same-machine engines and sends each window to the selected binding. An unavailable engine or failed attempt returns an error. WhisperX remains a research candidate for transcription or alignment. Diarization integration and engine selection for that stage remain design work.

Research must resolve streaming versus batch operation, languages/code-switching, overlapping speech, diarization accuracy, timestamps, correction UX, resource use and model distribution. Evaluate transcription quality separately from memory retrieval so upstream errors are not misdiagnosed as memory failures.

Proposed future evidence includes timestamp accuracy, word/name errors, speaker attribution errors, revised-segment propagation and local/API policy enforcement. Thresholds and test sets remain open. See [source entities](../memory/data-model.md), [providers](../../platform/models-and-providers.md) and [evaluation](../../../evaluation/README.md).

## Desktop workflow

1. Stop capture and open **Transcribe** next to the capture controls. Select a saved recording. The dialog shows finalized and unavailable WAVs and recorded discontinuities.
2. Assign a speech model to the Transcription role in **Settings → Connections**, or set up the local engine under **Settings → Transcription**. For a cloud provider, confirm the send before any audio leaves the machine.
3. Search the notebook for words from the transcript or select the resulting recording in the evidence browser. Each result has a stable source ID, an audio interval, and its own revision. **Import text** can correct a segment using the same meeting and source IDs, the next revision, and a correction reason. Text corrections retain the original interval.

The recording occupies one meeting in the memory archive per capture session. The capture catalog supplies the asset identity, sample rate, exact frame range, and discontinuities. A recording is bound to the first provider and mode that saves a transcript for it. A later batch with a different provider is rejected. Memory search can find the saved transcript without a chat provider.

## Verification and pending quality

The desktop speech tests use generated PCM and loopback provider fixtures. They cover key validation, Speechmatics job polling, local and cloud batches, missing diarization, network gaps and automatic dispatch. The saved-recordings test covers the recording list and the single synthesis wake-up per saved batch.

```sh
cd apps/agp
flutter pub get --offline
flutter test test/desktop_speech_test.dart test/desktop_saved_recordings_test.dart
```

Verification used synthetic adapters and audio. Real inference, installation compatibility and speech quality were outside this check. The separate [speech evaluation](../../../../eval/speech/README.md) describes how to measure quality with synthetic speech and an existing local installation.

A separate [Windows adapter development check](../../../../eval/speech/results/README.md) has now run two real multilingual Whisper models against one permitted recording, without exercising the Flutter capture or memory pipeline. It motivated a Windows child-process environment fix and explicit silence controls in the evaluator. Some real-model batches still exceeded their audio bounds, and silence produced unsupported words. Strict timestamp validation remains in place. Human-reviewed accuracy, speaker quality, Arabic/code-switch coverage and Linux hardware capture remain unmeasured.
