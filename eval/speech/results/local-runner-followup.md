# Local speech admission and timing follow-up

Historical results for the first proposal at `6208a117` on 2026-11-24. The
[2026-11-25 ICSI follow-up](icsi-pilot-2026-11-25.md) replaces the overly strict rejection of collapsed
word alignment with explicitly coarse segment timing. The measurements below
remain the original attempts; they have not been relabeled as successful runs.

Measured on Windows on 2026-11-24, against main `70b88fd`.
Normal desktop local transcription now uses Faster Whisper plus Community-1;
the older Whisper.cpp adapter is a separate legacy-resume path.

## What changes

| Input or failure | Previous Python runner | Proposed runner |
| --- | --- | --- |
| Complete, exactly zero PCM | Loads and invokes both models | Writes an empty result without model calls |
| Truncated or partial PCM frame | Could pass the format check | Rejects before inference |
| Invalid word/diarization interval | Serialized without source-duration validation | Rejects the complete batch; never clamps timing |
| Speech segment with no word timing | Silently omitted | Rejects the complete batch |
| JSON serialization failure | Directly overwrites output | Preserves the previous complete result; removes temporary file |
| Faster Whisper 1.2.1 with PyAV 19.0.2 | Decode fails after model initialization | Small decoder compatibility probe fails before model loading |
| Restricted Windows Python environment | Missing Windows runtime variables | Retains `SystemRoot`, `WINDIR`, `PATH` and private temporary paths |

These are runner admission rules, not an acoustic accuracy improvement. The host
already validates some word properties and capture bounds; this change checks
the Python output against the decoded source before it reaches those checks.
Strict positive word duration is a new rule and can reject a previously usable
batch. This is a draft hardening proposal, not a completed decoder-quality fix.
Existing saved transcripts and human corrections are not rewritten.

## Real local ASR measurement

One permitted, ungraded recording was decoded to mono PCM16 at 16 kHz. It is
182.2933125 seconds long. Its eight contiguous windows are seven 25-second clips
and a 7.2933125-second tail. These are correlated views of one recording, not
nine independent meetings. No media or transcript text is committed here.

Runtime: Python 3.12.14, Faster Whisper 1.2.1, CTranslate2 4.9.1,
PyAV 16.0.1, ONNX Runtime 1.32.0; CPU int8, four ASR threads, multilingual Small,
automatic language selection, word timestamps, default VAD, no reference prompt
and no translation. Weights are from `Systran/faster-whisper-small` revision
`536b0662742c02347bc0e980a01041f333bce120`; `model.bin` SHA-256 is
`3e305921506d8872816023e4c273e75d2419fb89b24da97b4fe7bce14170d671`.

| Case | Result with proposed admission rules |
| --- | --- |
| Whole recording | Rejected for unusable word timing |
| Eight windows | 7 accepted, 1 rejected |
| 25 seconds of digital zero | Accepted, 0 words, no model calls |
| Synthetic English voice, normal level | Accepted, 0/15 word errors |
| Same synthetic voice, amplitude reduced by 20 dB | Accepted, 0/15 word errors |
| Same synthetic voice, amplitude reduced by 40 dB | Accepted, 0/15 word errors |

Per-case counts and durations are in the accompanying JSON.
An accepted empty transcript is not proof that the source contained no speech.
The synthetic cases repeat one 6.23-second offline voice and one script; their
negation phrase was preserved in all three. They do not establish real quiet
speech, Arabic, code-switching, names, numbers or multi-speaker performance.

## Unresolved work

Do not treat this as a production quality sign-off. The whole recording remains
blocked by a model timing failure. Strict rejection protects the output contract
but does not make the meeting process successfully. A human must listen to the
original recording, correct reference text, mark meaningful timing and speakers,
and assess omitted speech. The Zoom transcript is only an automatic draft.

Community-1 inference, speaker accuracy, overlapping real speech, Flutter runtime
behavior, capture-to-memory integration, Linux execution and full dependency
provisioning have not been measured in this follow-up. Community-1 access
conditions must be accepted during provisioning. No gated weights or torch were
installed for this ASR-only experiment.

## Reproduction and controls

`python -B eval/speech/test_local_runner.py -v` passes 20 deterministic tests
without model dependencies. They exercise real WAV parsing and file replacement,
with injected speech results for timing and speaker logic. They are not neural
accuracy tests. The changed Dart file passes Dart 3.13 formatting; a Flutter SDK
was unavailable locally. CI runs these Python controls on Windows and Ubuntu
alongside the existing Dart package checks.

The optional `check_local_asr.py` tool uses the production parser/word validator
and requires preinstalled local weights. Its reports retain rejected cases.
The accompanying aggregate JSON contains no transcript prose, recording hashes,
personal identifiers or local media paths. ASR runs never invoked Community-1,
so diarization and full application behavior remain ungraded.

## Decoder heuristic experiment

The rejected 25-second window has a zero-duration word interval at
2.56–2.56 seconds. An additional local run with Faster Whisper's
`hallucination_silence_threshold=2.0` produced 13 admissible words for that window,
but took 250.82 seconds versus 91.53 seconds for the default diagnostic run.
This is one sequential pair, not a general performance benchmark. The words
removed by that heuristic have not been checked by a human listener.
**The heuristic is not enabled in the proposed production runner.**

The additional whole-recording heuristic run was stopped after more than five
minutes without a completed result. It is an incomplete experiment, not an
accuracy score or an accepted transcript. AGP's production timeout is unchanged.

Faster Whisper documents this as a silence-skipping heuristic associated with
potential hallucinations, not a correctness guarantee. See the
[pinned implementation](https://github.com/SYSTRAN/faster-whisper/blob/v1.2.1/faster_whisper/transcribe.py).

## Remaining release checks

- Build human-reviewed reference text, timing, speaker spans and overlap labels
  by listening to the complete recording, including gaps. A private 20-row Zoom
  draft worksheet is prepared; every verified field remains blank.
- Resolve the full-recording timing failure before calling this local model
  suitable for this meeting. Acceptance alone is insufficient: the empty-output
  window also needs listening review.
- Exercise the complete Faster Whisper + Community-1 pipeline, then capture →
  transcript → memory → cited answer, in the Flutter app.
- Run that validation on Linux and Windows, and broaden the real corpus to
  Arabic, English, mixed speech, multiple voices, overlap and quiet backgrounds.
- Check GitHub Actions execution separately from these local results. A runner
  or account-startup failure is not a passing Linux/Windows test.

At commit `1f56594`, [CI run 45460619286](https://github.com/ahnaineh/AGP/actions/runs/45460619286)
failed both jobs with runner ID 0 and no recorded steps. Neither operating
system's CI checks executed; the API response did not expose the cause.
