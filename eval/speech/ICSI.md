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

## Sequential model comparison

Run one complete recording with both models before expanding a candidate. The
model root must contain the provisioned `faster-whisper-tiny` and
`faster-whisper-small` directories. Use the same pinned ASR/scorer environment
above and an output directory that does not already exist:

```sh
python -B eval/speech/run_serial_comparison.py \
  --data-dir /absolute/data/icsi \
  --models-root /absolute/models \
  --output-root /absolute/runs/first-pair
```

Only one inference child runs at a time. On Windows the report samples process
working set, peak committed virtual memory and available system memory each
second. Peak commit is not physical RAM. The timeout and sustained low-memory
guard stop and reap the owned child; stopped or failed attempts keep their raw
output and do not receive a completed-case diagnostic. A transient minimum of
available RAM does not establish sustained pressure. Linux sampling code still
requires a separate Linux run.

During active Windows inference, the controller requests `ES_SYSTEM_REQUIRED`
with `ES_CONTINUOUS` and restores the thread's prior state on exit, including
failure. It does not request that the display remain on or change the power
plan. Explicit user sleep remains possible. See
[Microsoft's execution-state API](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-setthreadexecutionstate).
The report records whether this request was acquired. This is a benchmark-harness
control, not an implementation of Windows application background capture.
An older Bro021 attempt entered standby and timed out; it remains incomplete
and ungraded. Its parent wall time is not a standalone model latency measurement.

Use a base Python executable for Windows memory comparisons. A Windows venv
launcher creates another interpreter process, so measuring only that launcher
would produce false memory numbers. The controller rejects that configuration.
It is possible to use the base executable with a provisioned venv's
`Lib/site-packages` on `PYTHONPATH`; the application itself uses the venv normally.

This is one unseeded run per case on a working desktop. Temperature fallback
and background activity can affect recognition and elapsed time. Report them as
pilot observations, without statistical confidence or a causal claim that a
model alone explains every difference from historical runs. Recognition,
admission, latency and memory are separate results. If a configuration is worth
expanding, run the remaining meetings sequentially:

```sh
python -B eval/speech/run_serial_comparison.py \
  --data-dir /absolute/data/icsi \
  --models-root /absolute/models \
  --models small --meetings Bmr018 Bro021 \
  --output-root /absolute/runs/small-expansion
```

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

The ASR-only preparation, decode and transcript-scoring tools above do not invoke
Community-1 or the Flutter app and do not test physical capture, Zoom connection,
archive ingestion or cited answers. Their speaker accuracy is ungraded. The
separate Windows application check below has a limited interval-label audit.
English headset audio does not establish Arabic, code-switching,
far-field, video or live-call performance. Linux model validation and full
Flutter checks must be recorded separately. Published results must name the
model and distinguish interrupted attempts from later complete cases.

No worksheet is required for this public pilot. A private meeting still needs
its own checked reference before making accuracy claims about that recording.

## Windows real-audio application check

The [recorded acceptance run](results/windows-audio-chain-2026-11-25.md) used
real offline speech models and a scripted final-answer transport. It tests
archive/citation mechanics, not live-provider answer quality or a native
Windows recording UI.

The [later Small comparison](results/windows-audio-chain-small-2026-11-26.md)
also passed on the same fixed excerpt with a fresh archive. It reports the same
isolated reference intervals and all unassigned categories alongside Tiny.
Both speech components ran anew, so it does not isolate a single model's effect.

Create an isolated Python 3.12 environment. Install the official CPU PyTorch
build before resolving the complete Windows pins:

```powershell
python -m venv .venv-speech
.\.venv-speech\Scripts\python.exe -m pip install --index-url https://download.pytorch.org/whl/cpu torch==2.8.0 torchaudio==2.8.0
.\.venv-speech\Scripts\python.exe -m pip install -r eval/speech/requirements-local-speech-windows.txt
.\.venv-speech\Scripts\python.exe -m pip check
```

Provision Tiny as above. The operator must accept the provider's
[Community-1 access conditions](https://huggingface.co/pyannote/speaker-diarization-community-1).
Acquire the official model snapshot at revision
`3533c8cf8e369892e6b79ff1bf80f7b0286a54ee` with an approved download method;
AGP does not accept account conditions. Its local directory needs:

```text
config.yaml
embedding/pytorch_model.bin
segmentation/pytorch_model.bin
plda/plda.npz
plda/xvec_transform.npz
```

The measured setup used authenticated browser downloads, checked the binary
SHA-256 values against the official file pages and verified the configuration's
Git blob. A CLI account-management grant is not necessary for offline execution.
The pinned Lightning 2.5.5 packages are intentional: an unconstrained 2.6.6
installation failed to load these pyannote 4.0.0 checkpoints. The in-memory PCM
path passed without working TorchCodec file-path decoding.

Create the fixed excerpt from the verified public Bmr013 WAV with Python's
standard `wave` module, which writes the canonical PCM header expected by this
test. This selects audio before inspecting model output:

```python
import wave
with wave.open('C:/data/icsi/Bmr013.interaction.wav', 'rb') as source:
    assert (source.getframerate(), source.getnchannels(), source.getsampwidth()) == (16000, 1, 2)
    source.setpos(100 * 16000)
    pcm = source.readframes(180 * 16000)
with wave.open('C:/data/icsi/excerpt.wav', 'wb') as target:
    target.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
    target.writeframes(pcm)
```

Save a local JSON configuration with existing absolute paths and an existing
parent directory for the report. `start_frame` preserves the original recording
clock when the excerpt is saved in the media catalog. No reference text or
speaker-count hint is included:

```json
{
  "wav": "C:/data/icsi/excerpt.wav",
  "python": "C:/AGP/.venv-speech/Scripts/python.exe",
  "whisper": "C:/models/faster-whisper-tiny",
  "diarizer": "C:/models/pyannote-community-1",
  "start_frame": 1600000,
  "report": "C:/reports/audio-chain.json"
}
```

With Flutter dependencies resolved, run the opt-in check from `apps/agp`:

```powershell
$env:AGP_REAL_SPEECH_CONFIG = 'C:/reports/audio-config.json'
flutter test --no-pub --concurrency 1 test/real_saved_audio_test.dart
```

The test uses nonzero real audio, loads both local models, checks anonymous
attribution and source bounds, verifies idempotent replay and reopens a saved
citation after SQLite restart. It runs no speech models unless explicitly
configured. The independent Windows descendant-termination regression uses
`AGP_TEST_PYTHON` and does not load any models.

After a passing run, audit the archived labels against complete isolated MRT
utterance intervals. From the repository root, with the scorer dependencies:

```powershell
.\.venv-speech\Scripts\python.exe -B eval/speech/score_icsi_speaker_pilot.py --reference C:/data/icsi/references/Bmr013.json --app-report C:/reports/audio-chain.json --start 100 --end 280 --output C:/reports/speaker-audit.json
```

The audit reports both attributed coverage and optimal anonymous-label agreement.
Unknown/overlapping application labels get no correct-label credit. MRT utterance
bounds can include pauses and application passages are coarse; this diagnostic
must never be presented as DER, identity recognition or Community-1's standalone
accuracy. Keep failed setup attempts and interrupted runs distinct from success.
Run substantial Flutter checks and speech inference sequentially on low-memory
machines. Linux remains a required, separately deferred validation target.
