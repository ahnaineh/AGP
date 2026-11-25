# Windows validation checkpoint — 2026-11-26

Work is on `codex/local-speech-admission-and-timing` in
[draft PR #22](https://github.com/ahnaineh/AGP/pull/22). It is unmerged.
Windows is the current focus. Linux remains required and explicitly deferred.

## Completed evidence

| Check | Result and scope |
| --- | --- |
| Three complete public ICSI recordings, Small ASR | All passed admission; weighted diagnostic WER 26.68% ordered / 22.20% isolated |
| Historical Tiny comparison | 31.17% / 24.88%; separate unseeded cohort. Small has 102 more isolated-subset reference deletions |
| Fresh protected Tiny/Small pair, one 48.46-minute recording | 29.89% / 26.46% ordered WER; 9.12 / 36.92 min observed producer wall; zero standby events in the run window |
| Real 180-second Tiny + Community-1 archive path | Speech → SQLite → scripted answer/tool exchange → citation readable after restart passed |
| Tiny archived-label interval audit | 57.09% coverage over 44 isolated MRT utterances; conditional agreement is not overall accuracy |
| Windows local checks | 62 Python controls, clean Flutter analysis, 84 app files formatted, 235 headless tests passed / 16 optional skips |

These are pilot observations. They do not establish official ICSI scores,
full-meeting speaker accuracy, semantic recall or live-provider answer quality.
The measured desktop was not otherwise controlled. Earlier wall times included
idle standby and competing work; their original results and failed attempts
remain in the evidence.

The speech backend now supplies a disposable Windows profile and library caches,
uses bundled SQLite on Windows, and terminates interpreter descendants on timeout.
The benchmark requests temporary idle-sleep protection and restores the prior
thread state. This does not implement Windows application capture.

## Running at this checkpoint

The **Small + Community-1** version of the existing real-audio archive test is
running on the same preselected 180-second Bmr013 excerpt, original time 100–280 s.
It started only after the paired ASR jobs finished. Its result and speaker-label
audit are **pending**; no partial output has a completed-case quality score.

After it finishes, verify the test exit and saved application report, run the
existing speaker interval scorer on the same reference/bounds, and compare
coverage, conditional agreement and agreement including unassigned time against
the Tiny baseline. This is an independent combined pipeline run, not an isolated
ablation of Whisper. Publish metrics and fingerprints without speech text.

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
- [Protocol and reproduction](../eval/speech/ICSI.md)
- [Existing opt-in real-model test](../apps/agp/test/real_saved_audio_test.dart)
- [Windows speech dependency pins](../eval/speech/requirements-local-speech-windows.txt)
- [Model-change limitation](subsystems/transcription/desktop-providers.md#existing-transcripts-and-model-changes)
- [Windows capture research and acceptance plan](subsystems/capture/windows-plan.md)
- [Linux follow-up and full validation status](validation-status.md)
