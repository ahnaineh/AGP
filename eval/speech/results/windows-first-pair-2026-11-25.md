# Windows sequential first-pair pilot — 2026-11-25

The later [protected timing recheck](windows-awake-pair-2026-11-26.md) has its
own observations. The original results below are preserved.

Both Tiny and Small decoded the complete 48.46-minute public ICSI Bmr013
recording. Both outputs passed the current admission guard. Models used the
same CPU int8, four-thread, automatic-language, word-timestamp and VAD settings.
No human reference or speaker labels were supplied to either model.

| Observation | Tiny | Small |
| --- | ---: | ---: |
| Ordered diagnostic WER, 9,507 reference words | 30.97% | 26.46% |
| Ordered reference deletions | 1,882 | 2,087 |
| Isolated-utterance diagnostic WER, 4,893 words | 24.10% | 22.99% |
| Isolated reference deletions | 768 | 924 |
| Collapsed word-alignment points | 439 | 76 |
| Observed model/ASR processing time | 9.51 min | 39.27 min |
| Process peak working set | 2.34 GiB | 2.18 GiB |
| Process peak commit | 3.94 GiB | 5.38 GiB |

Small made fewer substitutions and insertions, but more reference deletions:
205 more in the ordered diagnostic and 156 more in the isolated subset.
Lower WER therefore does not establish better recall of meeting details.
Small also returned fewer collapsed alignment points. That count does not
certify timestamp or speaker correctness.

**Decision:** keep the model selection open. Do not promote Small solely on
this single-meeting WER improvement. Investigate omitted content and extend the
comparison before choosing a production default.

The measurements came from a working Windows desktop with an i5-13420H and
8 GB installed RAM. Inference children ran one at a time. Small's elapsed time
also includes dependency installation and a Flutter test run that was stopped
after memory contention. These times are observations, **not an isolated
model-speed benchmark**. Committed virtual memory is not physical RAM; paging
can reduce the observed working set. Transient available-RAM minima were
18.47 MiB (Tiny) and 6.50 MiB (Small), which do not prove sustained pressure.

Later inspection of Windows power events also identified idle standby during
this pair. The elapsed observations therefore do not isolate CPU processing
cost. This timing qualification does not change either completed recognition
score or admission result.

One unseeded run per case does not establish statistical confidence. Do not
compare this one-meeting Tiny result with the historical three-meeting aggregate
as if the test population or fallback outputs were identical.

These custom-normalized diagnostics use the [declared ICSI policy](../ICSI.md).
They are not official ICSI, overlap-aware, speaker-attributed or DER scores.
Community-1, native capture, SQLite and real-provider answer quality were outside
these two ASR runs. [Machine-readable evidence](windows-first-pair-2026-11-25.json)
includes source/model hashes, settings, versions, error counts and limitations.

Audio attribution: Janin et al., *The ICSI Meeting Corpus*, ICASSP 2003;
[ICSI/Edinburgh distribution](https://groups.inf.ed.ac.uk/ami/icsi/), CC BY 4.0.
No raw meeting audio or transcript text is committed with this report.
