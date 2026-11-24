# Transcription and speaker attribution

Linux desktop supports local batch transcription from finalized capture WAVs. The registered Whisper.cpp option uses an executable and multilingual weights the user already has. AGP does not install either or set model weights by default.

Turn recordings or live audio into timestamped, revisioned transcript segments. Preserve the distinction between interim ASR hypotheses, finalized text, user corrections and later speaker-mapping updates. The source service supplies stable IDs/revisions to memory, chat and insights; downstream synthesis must not mistake revised wording for a real change of meeting agreement.

Transcription produces words and timestamps. Diarization estimates which stretches of audio belong to the same anonymous speaker and records the label scope and model provenance. The product design keeps the transcription engine and diarization engine independently selectable, with a transcript-only workflow when diarization is disabled or unavailable. A later diarization pass can use the saved audio without replacing the finalized words. Naming a person requires separate evidence or user confirmation. The desktop batch path currently stores unknown attribution. A capture track, a platform participant and a diarization label are distinct from a confirmed person.

Provider policy applies to audio and derived text. Desktop batch transcription only prepares same-machine engines and sends each window to the selected binding. An unavailable engine or failed attempt returns an error. WhisperX remains a research candidate for transcription or alignment. Diarization integration and engine selection for that stage remain design work.

Research must resolve streaming versus batch operation, languages/code-switching, overlapping speech, diarization accuracy, timestamps, correction UX, resource use and model distribution. Evaluate transcription quality separately from memory retrieval so upstream errors are not misdiagnosed as memory failures.

Proposed future evidence includes timestamp accuracy, word/name errors, speaker attribution errors, revised-segment propagation and local/API policy enforcement. Thresholds and test sets remain open. See [source entities](../memory/data-model.md), [providers](../../platform/models-and-providers.md) and [evaluation](../../evaluation.md).

## Desktop workflow

1. Stop capture and open **Transcribe** next to the capture controls. Select a saved recording. The dialog shows finalized and unavailable WAVs and recorded discontinuities.
2. Under **Speech engine**, use the registered **Whisper.cpp** option and browse to its installed executable and multilingual weights. Choose **Detect per window**, **English**, or **Arabic**, then select **Transcribe locally**. Use files from an installation you trust.
3. Search the notebook for words from the transcript or select the resulting recording in the evidence browser. Each result has a stable source ID, an audio interval, and its own revision. **Import text** can correct a segment using the same meeting and source IDs, the next revision, and a correction reason. Text corrections retain the original interval.

The recording occupies one meeting in the memory archive per capture session. The capture catalog supplies the asset identity, sample rate, exact frame range, and discontinuities. Each finalized WAV is decoded independently in windows of at most 25 seconds. AGP downmixes and resamples PCM to mono 16 kHz. Windows split at recorded gaps inside a WAV. Missing audio is skipped, and later chunks retain their saved frame offsets. Times are relative to the named track and epoch in the source ID. Gap descriptions remain in the media catalog. Capture does not establish a common clock across tracks or the elapsed time of an unknown gap. Speaker attribution starts as unknown.

Each validated window publishes its final segments and checkpoint in one SQLite transaction. Empty results also checkpoint. Stop waits for the current window to finish. To resume after a stop, error or restart, select the same engine, model revision, provider settings and language with unchanged saved audio. The first completed window binds that configuration to the capture. Resumed windows skip inference and preserve existing source corrections and exclusions. Existing Whisper.cpp checkpoints still accept matching executable and weights contents and language. Memory search can find the saved transcript without a chat provider.

## Registering a desktop engine

Add an entry to the registry at desktop composition. Declare the engine's locality, selectable models and supported language modes. Its settings descriptor defines the required local file or text fields shown in the dialog. The entry's factory validates its settings and binds an exact adapter with a model revision and a stable fingerprint of the options and asset contents that affect decoding. The common job supplies finite 16 kHz mono PCM16 WAV windows. Each adapter emits window-relative millisecond timestamps and signals completion by closing its stream successfully.

The desktop validates the binding against the selection. New engine checkpoints include engine, model, revision, locality, language, provider configuration and windowing version. The Whisper.cpp factory preserves the original checkpoint format for the installed option. The common controller owns audio verification, windowing, stop and resume, and transcript storage. A new registration uses this same path without changing the controller.

The CLI transport cleans temporary audio and JSON on normal return and handled failure. An abrupt host termination can leave a private scratch directory under the system temporary directory. The archive checkpoint still protects published revisions.

## Verification and pending quality

The desktop controller tests use generated 48 kHz stereo PCM. Injected Whisper JSON covers rollover windows, missing WAVs, gaps, offsets, empty results, correction replay, the legacy checkpoint key and rejection of English-only weights. A second adapter defined in the tests emits timestamped segments directly and exercises the same audio, failure, database reopen, checkpoint and search path. Changing the engine, model, revision, settings or language rejects resume before inference. Remote registrations are rejected before their factory can prepare an adapter.

```sh
cd apps/agp
flutter pub get --offline
flutter test test/desktop_transcription_test.dart
```

Verification used synthetic adapters and audio. Real inference, installation compatibility and speech quality were outside this check. The separate [speech evaluation](../../../eval/speech/README.md) describes how to measure quality with synthetic speech and an existing local installation. The Whisper.cpp adapter validates reported language and multilingual metadata before publishing text.

A separate [Windows adapter development check](../../../eval/speech/results/README.md) has now run two real multilingual Whisper models against one permitted recording, without exercising the Flutter capture or memory pipeline. It motivated a Windows child-process environment fix and explicit silence controls in the evaluator. Some real-model batches still exceeded their audio bounds, and silence produced unsupported words. Strict timestamp validation remains in place. Human-reviewed accuracy, speaker quality, Arabic/code-switch coverage and Linux hardware capture remain unmeasured.
