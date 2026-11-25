# Small real-audio archive comparison — 2026-11-26

The same fixed public Bmr013 excerpt, original time 100–280 seconds,
completed the Windows headless saved-audio path with Small + Community-1:

`saved audio → real offline speech models → SQLite passages → scripted
tool/answer exchange → saved citation → close/reopen and read citation`

Only the Whisper model and report destination changed in the test config.
Each run used a fresh temporary workspace. No transcript, human speaker
labels or reference speaker count was supplied to either model.

| Observation | Earlier Tiny + Community-1 | Small + Community-1 |
| --- | ---: | ---: |
| Real input audio | 180 s | 180 s |
| Archived passages | 43 | 38 |
| Anonymous labels in archive | 3 | 3 |
| Citation readable after restart | Passed | Passed |
| Audited interval time with one label | 57.09% | 92.30% |
| Agreement on singly attributed time | 99.89% | 100.00% |
| Agreement including unassigned time | 57.02% | 92.30% |
| Reference interval time | 87.403 s | 87.403 s |
| No archived passage | 5.888 s | 2.870 s |
| Passage without a usable label | 30.465 s | 2.650 s |
| Application reported overlap | 1.154 s | 1.210 s |
| Conflicting active known labels | 0.000 s | 0.000 s |

These are isolated MRT utterance-interval audits with an optimal one-to-one
anonymous-label mapping after inference. The same 44 complete isolated
utterances and 87.403 seconds of reference intervals are used for both.
MRT bounds include pauses; archived passages are coarser than speaker turns.
These are not DER, full-meeting accuracy, raw Community-1 speaker counts
or named-person recognition. The conditional agreement must be read with
coverage and agreement including unassigned time.

Both speech components ran again for Small. With no fixed neural seed or
shared diarization output, the comparison does not isolate which component
caused a difference. Saved intervals also omit intermediate timing and
abstention metadata needed to attribute the remaining gaps.

Small's measured application path wall time was 543.63 s;
the complete Flutter test process took 561.22 s.
The queued dependency wait is excluded. These times include model
validation/loading and archive/citation checks. The earlier Tiny run
included Windows standby, so its wall time cannot support an isolated
model-speed comparison with this run.

The final-answer transport used five scripted requests. The search term
comes from recognized speech to test lexical retrieval. Correctly reading
a saved citation does not certify the words or a real assistant answer.
No live provider, Arabic/code-switching, native Windows capture or Linux
execution is validated by this test.

Existing recording reprocessing after a model change remains separate
work; this comparison used fresh workspaces, not an existing user archive.

- [Exact application result and anonymous source intervals](windows-audio-chain-small-2026-11-26.app.json)
- [Interval audit and input fingerprints](windows-audio-chain-small-2026-11-26.speaker.json)
- [Audio/model provenance and execution scope](windows-audio-chain-small-2026-11-26.provenance.json)
- [Earlier Tiny baseline](windows-audio-chain-2026-11-25.md)
- [Existing opt-in acceptance test](../../../apps/agp/test/real_saved_audio_test.dart)

Audio attribution: Janin et al., *The ICSI Meeting Corpus*, ICASSP 2003;
[ICSI/Edinburgh distribution](https://groups.inf.ed.ac.uk/ami/icsi/), CC BY 4.0.
Community-1 is CC BY 4.0. No raw audio or transcript text is committed.
