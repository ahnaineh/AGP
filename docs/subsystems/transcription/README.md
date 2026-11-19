# Transcription and speaker attribution

Linux desktop supports local batch transcription from finalized capture WAVs with an explicitly selected Whisper.cpp installation. Model defaults and diarization remain open.

Turn recordings or live audio into timestamped, revisioned transcript segments. Preserve the distinction between interim ASR hypotheses, finalized text, user corrections and later speaker-mapping updates. The source service supplies stable IDs/revisions to memory, chat and insights; downstream synthesis must not mistake revised wording for a real change of meeting agreement.

Diarization identifies speaker tracks; naming a person requires separate evidence or user confirmation. Keep an unknown-speaker state. Online platform identity, a diarization label and a confirmed person are different concepts.

Provider policy applies to audio and derived text. Same-machine inference is a supported direction, with selected API processing optional. The desktop batch workflow uses the selected Whisper.cpp executable and multilingual weights. Alignment and diarization remain separate research questions. This stage need not use the same model or adapter protocol as chat or embeddings.

Research must resolve streaming versus batch operation, languages/code-switching, overlapping speech, diarization accuracy, timestamps, correction UX, resource use and model distribution. Evaluate transcription quality separately from memory retrieval so upstream errors are not misdiagnosed as memory failures.

Proposed future evidence includes timestamp accuracy, word/name errors, speaker attribution errors, revised-segment propagation and local/API policy enforcement. Thresholds and test sets remain open. See [source entities](../memory/data-model.md), [providers](../../platform/models-and-providers.md) and [evaluation](../../evaluation.md).

## Desktop workflow

1. Stop capture and open **Transcribe** next to the capture controls. Select a saved recording. The dialog shows finalized and unavailable WAVs and recorded discontinuities.
2. Browse to the installed Whisper.cpp executable and its multilingual weights. Choose **Detect per window**, **English**, or **Arabic**, then select **Transcribe locally**. Use files from an installation you trust.
3. Search the notebook for words from the transcript or select the resulting recording in the evidence browser. Each result has a stable source ID, an audio interval, and its own revision. **Import text** can correct a segment using the same meeting and source IDs, the next revision, and a correction reason. Text corrections retain the original interval.

The recording occupies one meeting in the memory archive per capture session. The capture catalog supplies the asset identity, sample rate, exact frame range, and discontinuities. Each finalized WAV is decoded independently in windows of at most 25 seconds. AGP downmixes and resamples PCM to mono 16 kHz. Windows split at recorded gaps inside a WAV. Missing audio is skipped, and later chunks retain their saved frame offsets. Times are relative to the named track and epoch in the source ID. Gap descriptions remain in the media catalog. Capture does not establish a common clock across tracks or the elapsed time of an unknown gap. Speaker attribution starts as unknown.

Each validated window publishes its final segments and checkpoint in one SQLite transaction. Empty results also checkpoint. Stop waits for the current window to finish. To resume after a stop, error or restart, explicitly select the same executable and weights contents and language again. The first completed window binds that decoder configuration to the capture. A changed binding is rejected. Resumed windows skip inference and preserve existing source corrections and exclusions. The desktop only calls the chosen local CLI for this action, and memory search can find its output without a chat provider.

The CLI transport cleans temporary audio and JSON on normal return and handled failure. An abrupt host termination can leave a private scratch directory under the system temporary directory. The archive checkpoint still protects published revisions.

## Verification and pending quality

The desktop controller tests use generated 48 kHz stereo PCM and injected Whisper JSON. They cover multiple rollover chunks, a missing WAV, an intra-WAV gap, independent track offsets, bounded mono input, a completed empty window, database reopen and retry after inference failure, rollback after a rejected write, mixed-script lexical lookup, correction replay, and rejection of English-only weights even in English mode.

```sh
cd apps/agp
flutter pub get --offline
flutter test test/desktop_transcription_test.dart
```

Real inference runs for this change total **zero**. An installed, verified multilingual Whisper.cpp executable and weights pair was unavailable. English and Arabic accuracy, Arabic–English code-switching, names, boundary accuracy across windows, overlapping speech, short or silent audio behavior, latency and memory use still need measurement. Use the separate [speech evaluation](../../../eval/speech/README.md) with labeled synthetic speech and an existing local installation. The CLI's reported multilingual flag and language metadata are checked before any text is published. [Whisper.cpp CLI implementation](https://github.com/ggml-org/whisper.cpp/blob/master/examples/cli/cli.cpp)
