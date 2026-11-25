# Windows real-audio archive acceptance — 2026-11-25

A fixed 180-second excerpt of public ICSI Bmr013, from 100–280 seconds in the
original recording, passed the headless Windows application path:

`saved PCM WAV → real Tiny ASR + Community-1 → archived passages → SQLite search
→ scripted provider/tool exchange → saved citation → reopen and read citation`

The excerpt was selected after the excluded preamble, before inspecting model
output. Neither reference text, reference labels nor a reference speaker count
was supplied to either speech model. Four human participant IDs occur in the
44 complete isolated reference utterances inside this excerpt.

| Observed result | Value |
| --- | ---: |
| Real input audio | 180 seconds |
| Archived passages | 43 |
| Anonymous labels in archived passages | 3 |
| Scripted model requests | 5 |
| Citation readable after SQLite close/reopen | Passed |
| Measured path wall time | 682.46 seconds |

The Flutter test completed in 11 minutes 24 seconds. The measured path includes
model validation/loading, saved-audio preparation, real speech inference,
archiving and citation checks; it is not an isolated neural-inference latency.
Later inspection of Windows power events also found idle standby during the
test. The 682.46-second observation includes that affected execution period and
must not be interpreted as isolated CPU cost on this i5-13420H / 8 GB host.
The saved correctness checks completed; active-runtime performance needs a
separate measurement protected from automatic idle sleep.

## Speaker-label coverage

The audit compares application passage labels against complete, isolated human
MRT utterance intervals. It assigns anonymous labels to reference participant
IDs with an optimal one-to-one mapping after inference. It gives unknown or
overlapping application labels no correct-label credit, and does not double
count duplicate passage intervals.

| Interval audit | Result |
| --- | ---: |
| Reference interval time | 87.403 seconds |
| Time with one archived anonymous label | 49.896 seconds / 57.09% |
| Unassigned reference interval time | 37.507 seconds / 42.91% |
| No archived passage covering that time | 5.888 seconds |
| Covered by a passage without a usable anonymous label | 30.465 seconds |
| Covered by a passage marked overlapping speakers | 1.154 seconds |
| Best-mapped correct label time | 49.839 seconds |
| Agreement on attributed time only | 99.89% |
| Agreement including unassigned reference time | 57.02% |

The high conditional agreement must not hide the missing attribution. Only two
reference participant IDs receive a positive-duration mapping in this isolated
subset. The result concerns the combined transcription, timing, abstention and
archive path. It does not establish the standalone speaker count or accuracy of
Community-1. MRT utterance bounds may include pauses, and archived passages are
coarser than speaker turns. **These are not DER, identity-recognition, official
ICSI or full-recording speaker-accuracy scores.**

Recognition omissions and the safe coarse-timing fallback can leave speech
without an archived label. Improving coverage while retaining honest unknown
attribution is required before claiming strong speaker-labelled meeting recall.

A post-inference re-audit of the same saved intervals splits the 37.507
unassigned seconds into the three disjoint rows above. An unlabeled or
unrecognized passage takes precedence over a simultaneous overlap label;
either masks a simultaneous known label. No speech model was rerun and the
original aggregate scores and input fingerprints are unchanged.

The largest missing-label category is speech covered by an archived passage
without a usable anonymous label (30.465 seconds). This narrows the next
investigation to the timing/attribution/abstention path as well as ASR omissions.
The saved report does not retain enough intermediate timing and diarization
metadata to determine which component caused those abstentions. Preserve that
metadata in a future diagnostic run before choosing a fix; do not fill unknown
labels merely to raise coverage. A reported overlap here is an application
label, not proof that the human reference contains simultaneous speech.

## What passed and what remains open

The speech subprocess used the actual offline models. The final-answer HTTP
transport was scripted through the existing agent/tools. Citation checks prove
that the saved ASR source and its original revision remain readable after
restart. They do not certify the recognized words or a real language model's
answer. No paid/live provider quality test was performed.
The search term is selected from recognized speech to exercise lexical retrieval;
this is not a held-out question or semantic-recall benchmark.

This was a headless service-path test. Windows has no native desktop runner or
capture implementation in this repository, and the current UI ties transcription
controls to the Linux capture host. This result does not make those Windows
features available. Full-recording diarization, Arabic/code-switching, Zoom
account integration and Linux validation remain separate checks.

Two earlier setup attempts failed before inference: the new fixture initially
exceeded the media writer's chunk limit, then Windows Python could not resolve a
home directory in the isolated environment. The fixture now writes bounded
chunks; the app now supplies a disposable Windows `USERPROFILE` and explicit
library-cache directories. An earlier standalone runtime probe also found that
Lightning 2.6.6's checkpoint defaults were incompatible with pyannote 4.0.0;
the Windows runtime pins Lightning and pytorch-lightning 2.5.5. No global
serialization override was added. Later process-tree termination changes have
their own native regression check; the successful acoustic run did not time out.

Pyannote's optional TorchCodec file-path decoder was unavailable in this local
runtime. This application supplies PCM as an in-memory waveform, which completed
successfully. Other pyannote file-path decoding entrypoints were not validated.

## Evidence and reproduction

- [Later Small comparison on the same excerpt](windows-audio-chain-small-2026-11-26.md)
- [Application result and anonymous source intervals](windows-audio-chain-2026-11-25.app.json)
- [Speaker interval audit, mapping and input fingerprints](windows-audio-chain-2026-11-25.speaker.json)
- [Fixed excerpt provenance and source fingerprint](windows-audio-chain-2026-11-25.provenance.json)
- [Opt-in application test](../../../apps/agp/test/real_saved_audio_test.dart)
- [Windows dependency pins](../requirements-local-speech-windows.txt)
- [Protocol and reproduction](../ICSI.md)

Community-1 revision `3533c8cf8e369892e6b79ff1bf80f7b0286a54ee` and Tiny
revision `d90ca5fe260221311c53c58e660288d3deb8d356` were provisioned locally.
Community-1's four binary assets were verified against the SHA-256 fingerprints
on the official Hugging Face file pages; `config.yaml` matched official Git blob
`4022db43960736338378fdb6b5a85cfdae198910`. The user accepted the model gate.
The model was acquired through authenticated browser downloads without granting
the CLI account-management access or saving a CLI credential.

Audio attribution: Janin et al., *The ICSI Meeting Corpus*, ICASSP 2003;
[ICSI/Edinburgh distribution](https://groups.inf.ed.ac.uk/ami/icsi/), CC BY 4.0.
[Community-1](https://huggingface.co/pyannote/speaker-diarization-community-1)
is CC BY 4.0. No raw audio or transcript text accompanies this report.
