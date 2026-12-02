## Split: all

Split: all. Score: 1 correct, 0.5 partial, 0 incorrect or failed.
Grader: anthropic/claude-sonnet-5.5, rules v2.

| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Assistant cost / correct | Judge cost / run | Model latency p50 / p95 |
|---|---|---|---|---|---|---|---|---|---|---|
| agent | 3 | 110 | 0.908 (0.874–0.938) | 0.918, 0.882, 0.923 | 0.022 | 93.3 / 13.0 / 3.7 / 0.0 | 28 of 110 | $0.0107 | $0.9357 (+$0.0335 rejudge) | 10.8 s / 33.3 s |
| single-retrieval | 3 | 110 | 0.562 (0.488–0.633) | 0.577, 0.573, 0.536 | 0.022 | 45.7 / 32.3 / 31.7 / 0.3 | 18 of 110 | $0.0021 (known charges; 1 unanswered request) | $0.7456 (+$0.0217 rejudge) | 4.0 s / 6.6 s |

Paired difference against single-retrieval (positive = better than the baseline):

| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |
|---|---|---|---|
| agent | 110 | 0.345 (0.271 to 0.423) | 64 / 42 / 4 |

Mean score by category:

| Category | agent | single-retrieval |
|---|---|---|
| abstain_absent | 1.00 (n=6) | 0.94 (n=6) |
| abstain_false_premise | 0.75 (n=4) | 0.71 (n=4) |
| aggregation | 0.88 (n=8) | 0.67 (n=8) |
| attribution | 0.90 (n=10) | 0.67 (n=10) |
| history | 0.83 (n=10) | 0.47 (n=10) |
| latest_state | 0.95 (n=14) | 0.69 (n=14) |
| multi_meeting | 0.79 (n=14) | 0.45 (n=14) |
| needle | 0.97 (n=10) | 0.40 (n=10) |
| paraphrase_fact | 0.98 (n=16) | 0.36 (n=16) |
| temporal | 1.00 (n=10) | 0.55 (n=10) |
| undecided | 0.85 (n=8) | 0.67 (n=8) |

## Split: test

Split: test. Score: 1 correct, 0.5 partial, 0 incorrect or failed.
Grader: anthropic/claude-sonnet-5.5, rules v2.

| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Assistant cost / correct | Judge cost / run | Model latency p50 / p95 |
|---|---|---|---|---|---|---|---|---|---|---|
| agent | 3 | 73 | 0.909 (0.870–0.943) | 0.925, 0.877, 0.925 | 0.028 | 62.3 / 8.0 / 2.7 / 0.0 | 21 of 73 | $0.0105 | $0.6204 (+$0.0335 rejudge) | 11.4 s / 31.8 s |
| single-retrieval | 3 | 73 | 0.555 (0.466–0.644) | 0.568, 0.568, 0.527 | 0.024 | 28.7 / 23.7 / 20.3 / 0.3 | 14 of 73 | $0.0023 (known charges; 1 unanswered request) | $0.4904 (+$0.0217 rejudge) | 4.1 s / 6.7 s |

Paired difference against single-retrieval (positive = better than the baseline):

| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |
|---|---|---|---|
| agent | 73 | 0.354 (0.263 to 0.450) | 45 / 24 / 4 |

Mean score by category:

| Category | agent | single-retrieval |
|---|---|---|
| abstain_absent | 1.00 (n=4) | 0.92 (n=4) |
| abstain_false_premise | 0.67 (n=3) | 0.61 (n=3) |
| aggregation | 0.90 (n=5) | 0.60 (n=5) |
| attribution | 0.86 (n=7) | 0.60 (n=7) |
| history | 0.88 (n=7) | 0.57 (n=7) |
| latest_state | 0.93 (n=9) | 0.67 (n=9) |
| multi_meeting | 0.81 (n=9) | 0.48 (n=9) |
| needle | 0.95 (n=7) | 0.43 (n=7) |
| paraphrase_fact | 1.00 (n=10) | 0.32 (n=10) |
| temporal | 1.00 (n=7) | 0.50 (n=7) |
| undecided | 0.87 (n=5) | 0.77 (n=5) |

## Split: dev

Split: dev. Score: 1 correct, 0.5 partial, 0 incorrect or failed.
Grader: anthropic/claude-sonnet-5.5, rules v2.

| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Assistant cost / correct | Judge cost / run | Model latency p50 / p95 |
|---|---|---|---|---|---|---|---|---|---|---|
| agent | 3 | 37 | 0.905 (0.842–0.959) | 0.905, 0.892, 0.919 | 0.014 | 31.0 / 5.0 / 1.0 / 0.0 | 7 of 37 | $0.0110 | $0.3153 | 10.1 s / 41.6 s |
| single-retrieval | 3 | 37 | 0.577 (0.437–0.712) | 0.595, 0.581, 0.554 | 0.021 | 17.0 / 8.7 / 11.3 / 0.0 | 4 of 37 | $0.0019 | $0.2552 | 3.8 s / 6.0 s |

Paired difference against single-retrieval (positive = better than the baseline):

| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |
|---|---|---|---|
| agent | 37 | 0.329 (0.203 to 0.459) | 19 / 18 / 0 |

Mean score by category:

| Category | agent | single-retrieval |
|---|---|---|
| abstain_absent | 1.00 (n=2) | 1.00 (n=2) |
| abstain_false_premise | 1.00 (n=1) | 1.00 (n=1) |
| aggregation | 0.83 (n=3) | 0.78 (n=3) |
| attribution | 1.00 (n=3) | 0.83 (n=3) |
| history | 0.72 (n=3) | 0.22 (n=3) |
| latest_state | 1.00 (n=5) | 0.73 (n=5) |
| multi_meeting | 0.73 (n=5) | 0.40 (n=5) |
| needle | 1.00 (n=3) | 0.33 (n=3) |
| paraphrase_fact | 0.94 (n=6) | 0.44 (n=6) |
| temporal | 1.00 (n=3) | 0.67 (n=3) |
| undecided | 0.83 (n=3) | 0.50 (n=3) |

