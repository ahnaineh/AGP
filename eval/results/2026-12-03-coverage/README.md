# Answer coverage check, 2026-12-03 (not adopted)

**Problem.** In the baselines, multi-meeting questions scored lowest on dev
(0.57). Answers often listed some of the items asked for, not all of them.

**What was tried** (PR #76, closed without merging):

1. **Coverage check (`treat-N`).** The model marks when a question needs
   every item (`coverage_required`). If it does, the draft is checked once more
   against the evidence before the answer is final. This was built on the
   compaction change in [2026-12-02-compaction](../2026-12-02-compaction/README.md).
2. **Draft as floor (`floor-N`).** After a trace of d029 showed the check
   dropping an item (Boreal) from the draft once compaction had shortened its
   evidence, the check was told to build on the draft. The evidence was also no
   longer shortened during the check.

**Results.** Larkspur dev split, 37 questions, 3 live runs each. Model,
judge (Sonnet 5.5, rules v2) and budget were the same as the baseline.

| Configuration | Mean score (95% CI) | Run means | Paired difference vs base (95% CI) | Better / same / worse | Failed requests | Model latency p50 / p95 |
|---|---|---|---|---|---|---|
| base | 0.901 (0.838–0.955) | 0.878, 0.905, 0.919 | — | — | 0 | 12.6 s / 46.5 s |
| treat | 0.914 (0.856–0.964) | 0.919, 0.919, 0.905 | +0.014 (−0.041 to 0.063) | 6 / 27 / 4 | 1 | 14.0 s / 59.0 s |
| floor | 0.865 (0.802–0.923) | 0.919, 0.905, 0.770 | −0.036 (−0.104 to 0.027) | 4 / 25 / 8 | 6 | 16.1 s / 59.6 s |

By category, multi-meeting rose from 0.57 to 0.73 under both versions.
Aggregation (treat 0.72) and temporal (floor 0.67) fell. Each category has
only 3–5 questions.

**Reading this.**
- Neither version beats the baseline by more than run-to-run noise.
- Assistant cost per correct answer went up about 30%: $0.0113 for base,
  $0.0142 for treat, $0.0149 for floor.
- In floor-3, 5 questions got no provider answer (`provider_failed`). The other
  two floor runs scored 0.919 and 0.905, so the low mean comes mostly from that
  run. But floor's requests are longer and slower, so the change may have
  contributed to the failures.
- The held-out test split was not run, so it is not spent on a null result.

**Still worth knowing.**
- The multi-meeting gain was the same under both versions. A narrower check,
  used only for multi-meeting questions, is the variant to try if this comes
  back.
- The code is on branch `fix/answer-coverage`.

Compare with:

```
cd packages/agp_agent && dart run tool/compare_runs.dart --split dev \
  --run base=…/base-1.json,…/base-2.json,…/base-3.json \
  --run treat=…/treat-1.json,…/treat-2.json,…/treat-3.json \
  --run floor=…/floor-1.json,…/floor-2.json,…/floor-3.json --baseline base
```

The runs replay offline only on the `fix/answer-coverage` code (floor) or the
commit each was recorded on, not on main.

Files: each run's report, cassette (offline replay), traces, spend journal and
console log.
