# Windows speech development check

On 24 November 2026, a caller of `WhisperTranscriptionAdapter` and `TranscriptionService.finalizeWindow` ran two real local Whisper models on one permitted recording. This was an adapter experiment, not a Flutter, live-capture or memory-publication test. The [numeric record](windows-development-check.json) contains aggregate outcomes without recording contents, private paths or private audio hashes.

## Conditions

- Windows 11 x64, Dart 3.13.5 and the official whisper.cpp v1.9.2 CPU build.
- Multilingual `small-q5_1` and `large-v3-turbo-q5_0`, from model repository revision `5359861c739e955e79d9a303bcbc70fb988958b1`.
- A 182.293-second mono 16 kHz PCM16 working copy, split into eight contiguous windows of at most 25 seconds, plus one separate 25-second zero-PCM control per model.
- Automatic language detection, translation off and CLI default decoding settings. The model did not receive reference text. The reported speech language was English; other language cohorts were not tested.
- No human-verified transcript, speaker reference or held-out corpus. A provider-generated transcript is not accuracy ground truth.

## Observed behavior

| Model / code | Accepted meeting windows | Process-start failures | Invalid-result batches |
| --- | ---: | ---: | ---: |
| Small Q5_1 / baseline | 2/8 | 3/8 | 3/8 |
| Turbo Q5_0 / baseline | 5/8 | 3/8 | 0/8 |
| Small Q5_1 / Windows OS-environment fix | 5/8 | 0/8 | 3/8 |
| Turbo Q5_0 / Windows OS-environment fix | 6/8 | 0/8 | 2/8 |

These counts measure successful output acceptance, not word accuracy. The baseline used an AOT measurement caller; the fixed replay used the normal Dart development runner after Windows Application Control blocked a newly compiled helper. OS security settings were not changed. Caller overhead differs, so the replay does not establish causal speed or memory improvements. All 18 fixed requests, including silence controls, launched; some outputs still failed validation.

A separate alternating process-start control called `whisper-cli --version` eight times with an empty environment and eight times with the OS-variable allowlist. Empty-environment starts failed twice with Windows error 87; all allowlist starts succeeded. No models or audio were used in that control. This is a reproducible mitigation on this host, not a universal diagnosis of every Windows start failure. The native package regression test verifies required OS context, private-value exclusion, paths with spaces and scratch cleanup.

Small generated the word `you` on the zero-PCM control, with valid bounds, and AGP finalized it. Turbo generated `Thank you.` on that control with an end offset of 29,980 ms, beyond the 25,000 ms input; AGP rejected the batch. The evaluator now admits an explicit silence cohort and reports inserted words when the reference is empty. That evaluation change does not implement production hallucination suppression.

For one real Small-model window, the engine reported an end offset of 34,800 ms for 25,000 ms of supplied audio. Strict batch validation correctly rejected the result. No timestamps were clamped and no valid prefix was published to manufacture completion. Accepted segments carried unknown speaker attribution.

## Verification

On the Windows development host, with cached lockfile-enforced dependencies:

- `packages/agp_transcription`: `dart analyze --fatal-infos` passed; 10 tests passed and 3 Linux-only substitute-process tests were skipped.
- `eval/speech`: `dart analyze --fatal-infos` passed; 7 tests passed. The injected replay contains three speech fixtures, clean silence and hallucinated silence, with zero trained-model inference.
- The new CI workflow runs both packages and the injected replay on Windows and Linux. CI results are separate from these local observations.

## Next gates

1. Obtain timestamp-valid complete output without weakening evidence validation. Compare boundary-aware segmentation and alignment on reviewed audio.
2. Measure unsupported speech on silence, music and noise alongside quiet-speech controls. Distinguish digital-zero/capture-loss diagnostics from acoustic silence before adding suppression.
3. Verify failed-window state, retries and incomplete-coverage disclosure through the Flutter UI and source store.
4. Add reviewed Arabic, dialect, code-switch and multi-speaker recordings, a held-out corpus, speaker continuity and the paired transcript-to-memory experiment.
5. Run physical Linux capture/recovery and Windows capture parity on target hardware.

No production model was selected by this experiment. Direct Zoom account access, automatic capture, participant/host behavior, recurring meetings and other meeting platforms remain outside this check.

## Primary references

- [Dart process environment contract](https://api.dart.dev/dart-io/Process/start.html)
- [Dart 3.13.5 Windows process implementation](https://github.com/dart-lang/sdk/blob/3.13.5/runtime/bin/process_win.cc)
- [Windows process creation contract](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw)
- [Pinned whisper.cpp CPU release](https://github.com/ggml-org/whisper.cpp/releases/tag/v1.9.2)
- [Pinned converted model repository](https://huggingface.co/ggerganov/whisper.cpp/tree/5359861c739e955e79d9a303bcbc70fb988958b1)
