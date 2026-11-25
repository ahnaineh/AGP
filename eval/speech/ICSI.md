# Complete-meeting audio pilot

This pilot uses actual audio from three naturally occurring ICSI meetings:
`Bmr013`, `Bmr018` and `Bro021`. They were fixed before examining model output.
They last 48.46, 57.03 and 60.48 minutes, respectively: 165.97 minutes total.
The input is the distributor's mono headset interaction mix, not a transcript,
single-speaker excerpt, room microphone or Zoom capture. All source audio is
submitted to the decoder. This is a three-meeting pilot, not the full ICSI test
protocol or a claim about unseen training data.

The [official distributor](https://groups.inf.ed.ac.uk/ami/icsi/download/) provides
audio and human MRT reference annotations under CC BY 4.0. Credit Janin et al.,
*The ICSI Meeting Corpus*, ICASSP 2003, and the ICSI/Edinburgh distribution.
`icsi_pilot.json` pins the source URLs, audio hashes, frame counts and annotation
archive hash. It contains no meeting transcripts. Audio and prepared reference
text remain outside the repository.

## Reproduce

Use an isolated Python 3.12 environment. Install the benchmark dependencies:

```sh
python -m pip install -r eval/speech/requirements-meeting-benchmark.txt
python -B eval/speech/prepare_icsi_pilot.py --data-dir /absolute/data/icsi --download
python -B eval/speech/provision_meeting_baseline.py --directory /absolute/models/tiny --download
```

The downloads are about 304 MiB of meeting audio plus annotation files and the
75.5 MB Tiny weights. Existing artifacts are verified against frozen hashes;
they are not silently replaced. The Tiny baseline is multilingual, CPU int8,
four ASR threads, default VAD and automatic language selection. It is a smoke
baseline and does not change AGP's saved model or establish production quality.
No reference words, speaker labels or answers are supplied to the model.

Run this command once per meeting, using a fresh output directory each time:

Run one model process at a time on memory-limited machines. The development
machine had 8 GB of RAM; concurrent runs caused observed memory pressure.
The recorded development wall times are not isolated production latency tests.

```sh
python -B eval/speech/run_meeting_asr.py \
  --wav /absolute/data/icsi/Bmr013.interaction.wav \
  --model /absolute/models/tiny \
  --output /absolute/runs/Bmr013
```

Repeat for `Bmr018` and `Bro021`, then score the completed runs:

```sh
python -B eval/speech/score_icsi_pilot.py \
  --data-dir /absolute/data/icsi \
  --runs-dir /absolute/runs \
  --model-provision /absolute/models/tiny/provision.json \
  --output /absolute/reports/new-report.json
```

The decode tool writes raw diagnostic segments locally and reports completion
only after exhausting the decoder iterator. Partial, interrupted and failed
runs do not receive transcript error scores. Candidate admission is replayed
on the same raw output; that replay makes zero neural calls. Source/model hashes,
versions, decoded counts and rejected cases are retained in the report.

For a controlled comparison against the original PR #22 rule, save
`apps/agp/assets/transcribe_local.py` from commit `6208a117` as an absolute local
file and supply `--runner-source /absolute/original-runner.py` during decoding.
The scoring command then replays the current candidate guard on the cached
output. Do not replace failed attempts with later successful attempts.

## Scoring conventions and limitations

MRT is parsed as structured annotations, not stripped with a regular expression.
Emphasis, pronunciation and transcribed foreign/uncertain words retain their
spoken text. Comments, pauses and sound descriptions do not become words.
MRT times are utterance bounds, not exact human word boundaries. Its three-decimal
rounding is preserved, with at most half a millisecond allowed beyond the exact
audio duration for reference preparation only. Producer output is still bounded
against the decoded source without that reference tolerance.

The Bmr013 preamble says transcription starts at 1:38. That prefix is excluded
from scoring, but is still decoded. Read-digit tasks, unknown `@@` speech and
speech lacking a participant are excluded. An entire connected component of
overlapping utterances is excluded if it contains such material, so reference
words are not cut using invented word times. Masks and retained coverage are
reported. Candidate uncertain words with actual transcribed text remain in the
reference; their count is also reported.

Two separate diagnostics use exact token Levenshtein alignment through pinned
RapidFuzz:

- **Ordered transcript diagnostic:** retained reference utterances in onset
  order versus decoder words within the scoring regions. Silence between
  retained utterances remains eligible for insertion errors. Overlap makes a
  single reference order imperfect.
- **Isolated utterance diagnostic:** only reference utterances without an
  overlapping utterance. Decoder word midpoints select the corresponding
  regions. Coverage is reported and errors in word timing can affect selection.

Both use the existing Python `speech-v1` normalization: lowercase NFC text with
Unicode letter/mark/number tokens, punctuation and underscores as separators,
and the existing Arabic diacritic handling. Numbers, contractions, acronyms and
filled-pause spelling can therefore contribute errors. These are diagnostic
SISO WERs under this declared policy, not official ICSI, overlap-aware ORC-WER,
speaker-attributed cpWER, DER or timestamp-accuracy scores. A compatible MeetEval
wheel was unavailable on this Windows host; no substitute is described as its
metric. Do not compare these numbers directly with published leaderboards.

Invalid/unlocated hypothesis timestamps make time-filtered scoring unavailable;
they are not silently dropped to improve a score. Zero-duration raw alignment
points may be located for diagnostics but are not given manufactured durations.
The raw diagnostic score and the current guard's acceptance are separate.

## Alignment fallback

Faster Whisper's [word-alignment implementation](https://github.com/SYSTRAN/faster-whisper/blob/v1.2.1/faster_whisper/transcribe.py)
can emit collapsed alignment points. The original PR #22 guard rejected the
whole meeting on any such word. The candidate retains all of the affected
segment's words in one text unit, using its existing positive segment interval.
This avoids both fabricated per-word durations and the host passage builder
silently discarding isolated points. The unit is marked `timing: segment` and
has unknown speaker attribution. Other units retain `timing: word`.

Every original word must still be finite, ordered and inside the decoded source.
Fallback bounds must contain every word and cannot cross a packed capture
discontinuity supplied by the host. Out-of-source words, missing safe segment
bounds, unlocated speech and invalid diarization turns still reject publication.
The fallback trades word-level precision and attribution for retained text; it
does not improve recognition accuracy or certify the text as true.

## Remaining validation

These tools do not invoke Community-1 or the Flutter app and do not test physical
capture, Zoom connection, archive ingestion or cited answers. Speaker accuracy
is ungraded. English headset audio does not establish Arabic, code-switching,
far-field, video or live-call performance. Linux model validation and full
Flutter checks must be recorded separately. Published results must name the
model and distinguish incomplete Small runs from complete Tiny runs.

No worksheet is required for this public pilot. A private meeting still needs
its own checked reference before making accuracy claims about that recording.
