# ICSI complete-meeting pilot — 2026-11-25

Three actual, naturally occurring meeting recordings completed local ASR:
**165.97 minutes of audio**, with no reference text supplied to the model.
The original PR #22 timing guard rejected all three cached outputs. The revised
guard accepts all three and preserves every decoded lexical token.
**This fixes rejection of usable timing output; it does not improve recognition.**

| Complete recording | Audio minutes | Original guard | Revised guard | Ordered diagnostic WER | Isolated-utterance diagnostic WER |
| --- | ---: | --- | --- | ---: | ---: |
| Bmr013 | 48.46 | Rejected | Accepted | 29.38% | 23.09% |
| Bmr018 | 57.03 | Rejected | Accepted | 30.63% | 21.62% |
| Bro021 | 60.48 | Rejected | Accepted | 33.87% | 29.65% |
| Combined, weighted by reference words | 165.97 | 0/3 accepted | 3/3 accepted | 31.17% | 24.88% |

These are custom-normalized diagnostic scores, not official ICSI, cpWER, DER
or timestamp-accuracy scores. The ordered diagnostic retains 31,208 reference
words, with 9,727 errors: 6,493 deletions, 2,893 substitutions and 341 insertions.
The isolated-utterance subset retains 13,412 reference words and has 3,337 errors.
Overlap ordering, word timing and transcription conventions affect these metrics.
See [the scoring policy and reproduction commands](../ICSI.md).

## What changed

Faster Whisper returned 1,140 zero-duration word alignment points across the
three decodes. Such points are supported by its alignment implementation; they
are not proof that the word was unspoken. Rejecting an entire meeting solely
for one such point was an overly strict rule in the first proposal.

For an affected segment, the revised runner uses the decoder's existing,
positive segment interval and retains all its words as one text unit marked
`timing: segment`. It does not fabricate word durations. Those units have
unknown speaker attribution. There are 908 coarse segment units across these
three replays. Original word bounds must still be finite, ordered, inside the
source and contained in the segment. Missing safe bounds still reject output.

The host passes discontinuities in the packed inference audio to the runner.
A coarse segment crossing such a discontinuity is rejected before publication,
so mapping it back to source audio cannot silently clip the text onto one side
of a gap. Normal word timing, atomic output replacement and exact-zero handling
remain covered by regression controls.

The comparison uses the same raw decoder artifacts for both guards. Candidate
replay makes **zero neural calls**, and lexical sequence preservation is checked
for each accepted case. The raw decoder was not rerun to manufacture a favorable
comparison. The earlier results at `6208a117` remain historical records.

## Model, source and execution conditions

- Model: multilingual `Systran/faster-whisper-tiny`, revision
  `d90ca5fe260221311c53c58e660288d3deb8d356`; artifact hashes are frozen in
  `icsi_tiny_model.json`. This is a smoke baseline, not a production model choice.
- Runtime: Python 3.12.14, Faster Whisper 1.2.1, CTranslate2 4.9.1,
  PyAV 16.0.1, ONNX Runtime 1.32.0; CPU int8, four ASR threads, automatic
  language detection, default VAD and word timestamps. All detected English.
- Audio: official mono 16 kHz PCM16 headset interaction mixes. All input frames
  were verified against source hashes; the complete files were decoded.
- References: existing human MRT transcripts, with explicit exclusion masks for
  untranscribed speech and read-digit tasks. Bmr013's unlabeled first 98 seconds
  are excluded from scoring but remain part of the decoder input.
- Source: [ICSI/Edinburgh distributor](https://groups.inf.ed.ac.uk/ami/icsi/download/),
  CC BY 4.0. Credit Janin et al., *The ICSI Meeting Corpus*, ICASSP 2003.

The Windows development machine has an Intel Core i5-13420H, 8 physical cores,
12 logical processors and approximately 8 GB RAM. Runs overlapped. Memory
pressure was observed during the third run, with about 463 MiB free physical
memory. Its extra private Small recheck was stopped to free resources. Recorded
wall times are not isolated latency benchmarks. Future runs on this machine
should use one model process at a time.

Two initial public Small-model attempts were interrupted before completion to
use the lighter baseline; they have no full-meeting accuracy scores. The extra
private recording recheck was also interrupted and remains ungraded. Neither
is counted as a completed case or replaced by a successful accuracy claim.

## Verification and limits

**49 deterministic controls pass:** 30 local-runner tests and 19 reference/scoring
tests. They make no neural calls. Both changed Dart files pass Dart 3.13
formatting. Corpus/model preparation verified all pinned artifacts. Full decode
and comparison evidence, masks, counts, hashes and failed/incomplete attempt
labels are in [the aggregate JSON](icsi-pilot-2026-11-25.json).

Tiny's recognition quality is insufficient for a production-quality claim:
deletions dominate the diagnostic errors. The next acoustic comparison should
use a stronger model under controlled hardware conditions and the same frozen
references. Better acceptance alone does not establish better answers.

Community-1 inference, speaker accuracy, Flutter runtime behavior, Linux model
execution, live Zoom capture, archive ingestion and cited answers are unmeasured
here. The coarse fallback deliberately trades word-level timing and attribution
for retained text. Arabic, code-switching and the user's private meeting remain
separate validation work. No user worksheet is required to reproduce this public
pilot, and no private media or transcript text is published with this evidence.
