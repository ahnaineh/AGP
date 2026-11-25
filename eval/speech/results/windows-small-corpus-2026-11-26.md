# Windows Small three-meeting pilot — 2026-11-26

Small decoded all three frozen public ICSI inputs completely. These are
ASR-only runs: CPU int8, four threads, automatic language, word timestamps
and VAD. No human transcript or speaker reference was given to the model.

The pilot started on 2026-11-25. The first Bro021 attempt entered Windows
standby and timed out without a complete decode. It remains ungraded and is
preserved in the evidence. Only Bro021 was retried from fresh input, with
identical ASR settings and a temporary idle-sleep request. The published
quality scores use one complete decode per meeting.

| Meeting | Audio | Admission | Ordered diagnostic WER | Reference deletions | Isolated diagnostic WER | Isolated deletions |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| Bmr013 | 48.46 min | accepted | 26.46% | 2,087 | 22.99% | 924 |
| Bmr018 | 57.03 min | accepted | 25.79% | 2,585 | 18.68% | 548 |
| Bro021 | 60.48 min | accepted | 28.19% | 1,803 | 24.42% | 768 |

Weighted totals sum errors and reference words, rather than averaging percentages.

| Cohort | Ordered WER | Ordered deletions | Isolated WER | Isolated deletions |
| --- | ---: | ---: | ---: | ---: |
| New Small | 26.68% (8,326/31,208) | 6,475 | 22.20% (2,977/13,412) | 2,240 |
| Historical Tiny | 31.17% (9,727/31,208) | 6,493 | 24.88% (3,337/13,412) | 2,138 |

Small has 1,401 fewer ordered errors and 360 fewer isolated-subset errors in
this comparison. Ordered reference deletions fall by 18; isolated-subset
deletions increase by 102. Review the omission tradeoff alongside the lower
total error count before choosing a default. The declared interval mask and
model word timing also affect these diagnostic counts.

Tiny is a separate, unseeded historical cohort, not a new paired run.
The inputs, reference counts and nominal model settings match; the admission
runner bytes and fallback outputs differ. The
[contemporaneous first pair](windows-first-pair-2026-11-25.md) remains
separate evidence. Do not combine its Tiny result with the historical
aggregate as if all outputs belonged to one controlled execution.

A separate [protected timing pair](windows-awake-pair-2026-11-26.md) repeats
Bmr013 with both models. This frozen three-meeting cohort retains its original
Bmr013 Small output rather than selecting between repeats.

| Meeting | Observed process wall time | Peak working set | Peak commit | Minimum available system RAM |
| --- | ---: | ---: | ---: | ---: |
| Bmr013 | 39.27 min | 2.18 GiB | 5.38 GiB | 6.50 MiB |
| Bmr018 | 91.17 min | 2.06 GiB | 5.94 GiB | 4.14 MiB |
| Bro021 | 37.25 min | 2.03 GiB | 5.79 GiB | 7.70 MiB |

Bmr013 timing includes competing dependency installation, an interrupted
Flutter run and idle standby. The other Small cases ran sequentially without
another neural job or Flutter suite. Brief scorer controls and report preparation
were performed; the desktop was not otherwise controlled. Windows power
events confirm idle standby during Bmr018 and the incomplete Bro021 attempt.
Do not interpret standby-affected elapsed time as CPU processing cost.
The Bro021 retry acquired a system idle-sleep request; this permits
display idle-off and still respects explicit user sleep. These are
observations on an i5-13420H / 8 GB host, not isolated model-speed results.
Commit is virtual committed memory, not physical RAM. Transient free-RAM
minima do not establish sustained pressure, and paging affects working set.

**Decision:** keep model selection open. WER, reference deletions, archived
speaker coverage and resource use are separate concerns. This pilot does
not validate named speakers, a native Windows recorder, Arabic speech,
semantic recall or live-provider answer quality. Linux validation is deferred.

See the [declared normalization and exclusion policy](../ICSI.md),
[machine-readable evidence](windows-small-corpus-2026-11-26.json) and
[real-audio archive/speaker audit](windows-audio-chain-2026-11-25.md).

Audio attribution: Janin et al., *The ICSI Meeting Corpus*, ICASSP 2003;
[ICSI/Edinburgh distribution](https://groups.inf.ed.ac.uk/ami/icsi/), CC BY 4.0.
No raw audio or transcript text is included in the committed report.
