# Shortening instead of erasing old tool results, 2026-12-02

**Fault.** In the baseline traces, Larkspur d017 ("How many times did the
retail shelf launch date slip?") failed in 2 of 3 runs with a false "I could
not find any record". The trace showed why: the agent ran 40 searches over its
24 model calls, and compaction replaced every earlier result with a one-line
"removed" note three times. The agent re-searched for what it had already
found until its budget ran out. ([baseline README](../2026-12-02-baselines/README.md#agent-errors-dev-split-only-test-failures-are-not-inspected))

**Change.** Compaction first shortens old results. Every citation handle, id,
meeting, date and speaker stays, plus a 300-character extract of each text.
Results are erased only if shortening is not enough.

**Test 1: the failing dev questions** (10 questions × 3 runs, `dev-fails-N.json`).
False "not found" answers on d002 and d017 went from 3 to 0. This set was
chosen because it had failed, so it also improves on a plain rerun (regression to
the mean). It shows the mechanism, not the effect size.

**Test 2: the full dev split** (37 questions × 3 runs, `dev-N.json`, same
model, judge and budget as the baseline):

| Dev split | Mean score (95% CI) | Answers scored 0 (3 runs) | Model latency p50 / p95 | Cost per run |
|---|---|---|---|---|
| Before (baseline `final/agent-N`) | 0.905 (0.842–0.959) | 3 (d017 ×2, d002) | 10.1 s / 41.6 s | about $0.66 |
| After | 0.896 (0.838–0.946) | 1 (d025) | 8.9 s / 49.5 s | about $0.72 |

Paired difference −0.009 (95% CI −0.054 to 0.036): 4 questions better, 28
the same, 5 worse.

**Reading this.** The change removes the d017 failure: 0 of 3 runs answer
"not found" or score 0 on it. But it does not measurably change the dev
score. The answers scored 0 fall from 3 to 1, too few to separate from noise.
The remaining dev failures are mostly partial answers that miss one item or
reason, which this change does not address. The held-out test split has not
been run with this change. It should be run once, together with the next fix,
so the test set is not spent on a null result.

Files: each run's report, cassette (offline replay), traces and spend journal.
