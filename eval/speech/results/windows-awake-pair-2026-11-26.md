# Windows awake Tiny/Small pair — 2026-11-26

Both models decoded the same complete 48.46-minute public Bmr013 audio,
one fresh Python inference child at a time. Each acquired a temporary
Windows system idle-sleep request. The ASR source bytes, dependency versions
and CPU int8/four-thread/automatic-language/VAD/word-timestamp settings match
the earlier pair. No human reference reached the model.

| Observation | Tiny | Small |
| --- | ---: | ---: |
| Admission | accepted | accepted |
| Ordered diagnostic WER | 29.89% | 26.46% |
| Ordered diagnostic reference deletions | 1,873 | 2,087 |
| Isolated-utterance diagnostic WER | 23.40% | 22.99% |
| Isolated-utterance diagnostic reference deletions | 755 | 924 |
| Observed producer-process wall time | 9.12 min | 36.92 min |
| Process peak working set | 1.63 GiB | 1.86 GiB |
| Process peak commit | 3.94 GiB | 5.38 GiB |
| Minimum sampled available system RAM | 13.37 MiB | 12.36 MiB |

In this pair, Small produced 326 fewer ordered errors and 214 more ordered
reference deletions. Its isolated-subset deletions increased by 169, with 20
fewer total isolated errors. Observed producer wall time was about 4.05 times
Tiny's. The declared reference masks and model word timing affect the error
counts; review omitted content in context before selecting a default.

The earlier Tiny output scored 30.97% ordered WER; this repeat scored 29.89%.
Small scored 26.46% in both pairs. These are unseeded observations. The timing
control change does not establish the cause of recognition differences.

Windows System power-log audit found 0 standby-entry events
during the run window. The request allowed display idle-off and did not
change the system power plan. It still respects explicit user sleep.

This recheck was selected because standby and competing work affected the
[earlier pair](windows-first-pair-2026-11-25.md). That evidence is preserved.
No other neural job or substantial test suite ran during this pair. The
working desktop, thermals and filesystem cache remain uncontrolled, and
the observations have no statistical confidence interval.

Wall time includes input validation, model loading, feature preparation,
inference, result validation and writing. It excludes controller-side
reference scoring. It is not a direct CPU-time counter. Peak committed
virtual memory is not physical RAM, and paging affects working set.

Read WER and reference deletions together. A lower WER does not by itself
establish better recall of meeting details. One unseeded pair is insufficient
to choose a production default; preserve recognition differences between
runs rather than selecting only the most favorable output.

This is ASR-only. Community-1, the native Windows app, capture, SQLite
retrieval, Arabic speech and real-provider final-answer quality are outside
its scope. These diagnostics are not official ICSI scores, DER or named
speaker accuracy. See the [scoring policy](../ICSI.md) and
[complete machine-readable evidence](windows-awake-pair-2026-11-26.json).

Audio attribution: Janin et al., *The ICSI Meeting Corpus*, ICASSP 2003;
[ICSI/Edinburgh distribution](https://groups.inf.ed.ac.uk/ami/icsi/), CC BY 4.0.
No raw audio or transcript text accompanies this report.
