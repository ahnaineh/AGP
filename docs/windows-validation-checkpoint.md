# Windows validation checkpoint — 2026-11-26

This is the historical Windows checkpoint for
[PR #22](https://github.com/ahnaineh/AGP/pull/22). The real-model observations
below retain their original scope. See the [combined integration acceptance](combined-pr-acceptance-2026-11-27.md)
for subsequent Linux analysis, tests, capture replay, build and platform limits.

## Completed evidence

| Check | Result and scope |
| --- | --- |
| Three complete public ICSI recordings, Small ASR | All passed admission; weighted diagnostic WER 26.68% ordered / 22.20% isolated |
| Historical Tiny comparison | 31.17% / 24.88%; separate unseeded cohort. Small has 102 more isolated-subset reference deletions |
| Fresh protected Tiny/Small pair, one 48.46-minute recording | 29.89% / 26.46% ordered WER; 9.12 / 36.92 min observed producer wall; zero standby events in the run window |
| Real 180-second Tiny + Community-1 archive path | Speech → SQLite → scripted answer/tool exchange → citation readable after restart passed |
| Tiny archived-label interval audit | 57.09% coverage over 44 isolated MRT utterances; conditional agreement is not overall accuracy |
| Same 180-second Small + Community-1 archive path | Passed, including citation after restart; 92.30% label coverage over the same isolated MRT intervals |
| Windows local checks | 63 Python controls, clean Flutter analysis, 84 app files formatted, 235 headless tests passed / 16 optional skips |

These are pilot observations. They do not establish official ICSI scores,
full-meeting speaker accuracy, semantic recall or live-provider answer quality.
The measured desktop was not otherwise controlled. Earlier wall times included
idle standby and competing work; their original results and failed attempts
remain in the evidence.

The speech backend now supplies a disposable Windows profile and library caches,
uses bundled SQLite on Windows, and terminates interpreter descendants on timeout.
The benchmark requests temporary idle-sleep protection and restores the prior
thread state. This does not implement Windows application capture.

## Final real-audio comparison

The **Small + Community-1** version of the existing real-audio archive test
passed on the same preselected 180-second Bmr013 excerpt, original time 100–280 s.
It started only after the paired ASR jobs finished. The full test took 561.22 s,
excluding its queue wait. All speech processing was real and offline; the five
final-answer requests were scripted.

Over the same 44 isolated MRT utterance intervals (87.403 s), archived-label
coverage rose from 57.09% to 92.30%; agreement including unassigned time rose
from 57.02% to 92.30%. Small still leaves 6.730 s unassigned. Its 100% conditional
agreement applies only to the assigned time and is not overall accuracy.
Both neural components ran anew, so this does not isolate Whisper's effect.
Exact application reports and model/audio fingerprints are published without
speech text. A scorer arithmetic correction prevents floating-point rounding
from producing agreement above 100%; the regression and all 63 controls pass.

## Required development follow-up

- Add and validate the native Windows runner, recording/import interface,
  capture backend and packaged runtime. The current shell still depends on the
  Linux capture host, and Windows E5 inference is not validated.
- Add model/language provenance and explicit versioned reprocessing. The current
  media-only batch fingerprint returns an existing saved transcript when a model
  or language changes. Preserve old citations and review speaker mappings.
- Investigate remaining attribution gaps using intermediate timing/abstention
  metadata; retain honest unknown labels.
- Validate real-provider answers and later execute the required Linux checklist.

Recent hosted CI runs failed before a runner or job step started. Local results
are the current executed evidence. Check the latest head's Actions and review
threads before merge; this checkpoint does not assert passing hosted CI.

## Evidence and reproduction

- [Complete Small corpus](../eval/speech/results/windows-small-corpus-2026-11-26.md)
- [Protected Tiny/Small pair](../eval/speech/results/windows-awake-pair-2026-11-26.md)
- [Tiny real-audio archive test and scoped speaker audit](../eval/speech/results/windows-audio-chain-2026-11-25.md)
- [Completed Small real-audio comparison](../eval/speech/results/windows-audio-chain-small-2026-11-26.md)
- [Protocol and reproduction](../eval/speech/ICSI.md)
- [Existing opt-in real-model test](../apps/agp/test/real_saved_audio_test.dart)
- [Windows speech dependency pins](../eval/speech/requirements-local-speech-windows.txt)
- [Model-change limitation](subsystems/transcription/desktop-providers.md#existing-transcripts-and-model-changes)
- [Windows capture research and acceptance plan](subsystems/capture/windows-plan.md)
- [Linux follow-up and full validation status](validation-status.md)
