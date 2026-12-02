## Split: all


| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Cost per correct | Model latency p50 / p95 |
|---|---|---|---|---|---|---|---|---|---|
| agent | 3 | 110 | 0.918 (0.888–0.945) | 0.932, 0.891, 0.932 | 0.024 | 94.0 / 14.0 / 2.0 / 0.0 | 26 of 110 | $0.0206 | 10.8 s / 33.3 s |
| single-retrieval | 3 | 110 | 0.582 (0.511–0.650) | 0.600, 0.582, 0.564 | 0.018 | 45.7 / 36.7 / 27.3 / 0.3 | 21 of 110 | $0.0185 | 4.0 s / 6.6 s |
| single-retrieval-toolmsg | 3 | 110 | 0.588 (0.515–0.658) | 0.573, 0.614, 0.577 | 0.022 | 46.7 / 36.0 / 27.3 / 0.0 | 20 of 110 | $0.0176 | 3.4 s / 5.3 s |

Paired difference against single-retrieval (positive = better than the baseline):

| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |
|---|---|---|---|
| agent | 110 | 0.336 (0.267 to 0.409) | 63 / 45 / 2 |
| single-retrieval-toolmsg | 110 | 0.006 (-0.023 to 0.033) | 14 / 86 / 10 |

Mean score by category:

| Category | agent | single-retrieval | single-retrieval-toolmsg |
|---|---|---|---|
| abstain_absent | 1.00 (n=6) | 0.94 (n=6) | 1.00 (n=6) |
| abstain_false_premise | 0.83 (n=4) | 0.75 (n=4) | 0.83 (n=4) |
| aggregation | 0.88 (n=8) | 0.69 (n=8) | 0.69 (n=8) |
| attribution | 0.90 (n=10) | 0.67 (n=10) | 0.75 (n=10) |
| history | 0.83 (n=10) | 0.52 (n=10) | 0.53 (n=10) |
| latest_state | 0.98 (n=14) | 0.69 (n=14) | 0.73 (n=14) |
| multi_meeting | 0.79 (n=14) | 0.49 (n=14) | 0.39 (n=14) |
| needle | 1.00 (n=10) | 0.40 (n=10) | 0.40 (n=10) |
| paraphrase_fact | 0.98 (n=16) | 0.38 (n=16) | 0.38 (n=16) |
| temporal | 1.00 (n=10) | 0.55 (n=10) | 0.55 (n=10) |
| undecided | 0.88 (n=8) | 0.75 (n=8) | 0.73 (n=8) |

## Split: test


| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Cost per correct | Model latency p50 / p95 |
|---|---|---|---|---|---|---|---|---|---|
| agent | 3 | 73 | 0.925 (0.890–0.954) | 0.945, 0.890, 0.938 | 0.030 | 63.0 / 9.0 / 1.0 / 0.0 | 19 of 73 | $0.0203 | 11.4 s / 31.8 s |
| single-retrieval | 3 | 73 | 0.573 (0.486–0.658) | 0.582, 0.582, 0.555 | 0.016 | 28.7 / 26.3 / 17.7 / 0.3 | 16 of 73 | $0.0194 | 4.1 s / 6.7 s |
| single-retrieval-toolmsg | 3 | 73 | 0.575 (0.489–0.662) | 0.575, 0.603, 0.548 | 0.027 | 29.3 / 25.3 / 18.3 / 0.0 | 15 of 73 | $0.0184 | 3.5 s / 5.2 s |

Paired difference against single-retrieval (positive = better than the baseline):

| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |
|---|---|---|---|
| agent | 73 | 0.352 (0.265 to 0.438) | 45 / 26 / 2 |
| single-retrieval-toolmsg | 73 | 0.002 (-0.037 to 0.039) | 9 / 57 / 7 |

Mean score by category:

| Category | agent | single-retrieval | single-retrieval-toolmsg |
|---|---|---|---|
| abstain_absent | 1.00 (n=4) | 0.92 (n=4) | 1.00 (n=4) |
| abstain_false_premise | 0.78 (n=3) | 0.67 (n=3) | 0.83 (n=3) |
| aggregation | 0.90 (n=5) | 0.60 (n=5) | 0.60 (n=5) |
| attribution | 0.86 (n=7) | 0.60 (n=7) | 0.71 (n=7) |
| history | 0.88 (n=7) | 0.60 (n=7) | 0.52 (n=7) |
| latest_state | 0.96 (n=9) | 0.67 (n=9) | 0.69 (n=9) |
| multi_meeting | 0.81 (n=9) | 0.54 (n=9) | 0.39 (n=9) |
| needle | 1.00 (n=7) | 0.43 (n=7) | 0.43 (n=7) |
| paraphrase_fact | 1.00 (n=10) | 0.33 (n=10) | 0.38 (n=10) |
| temporal | 1.00 (n=7) | 0.50 (n=7) | 0.50 (n=7) |
| undecided | 0.90 (n=5) | 0.83 (n=5) | 0.77 (n=5) |

## Split: dev


| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Cost per correct | Model latency p50 / p95 |
|---|---|---|---|---|---|---|---|---|---|
| agent | 3 | 37 | 0.905 (0.842–0.959) | 0.905, 0.892, 0.919 | 0.014 | 31.0 / 5.0 / 1.0 / 0.0 | 7 of 37 | $0.0212 | 10.1 s / 41.6 s |
| single-retrieval | 3 | 37 | 0.599 (0.468–0.730) | 0.635, 0.581, 0.581 | 0.031 | 17.0 / 10.3 / 9.7 / 0.0 | 5 of 37 | $0.0169 | 3.8 s / 6.0 s |
| single-retrieval-toolmsg | 3 | 37 | 0.613 (0.486–0.734) | 0.568, 0.635, 0.635 | 0.039 | 17.3 / 10.7 / 9.0 / 0.0 | 5 of 37 | $0.0163 | 3.2 s / 5.4 s |

Paired difference against single-retrieval (positive = better than the baseline):

| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |
|---|---|---|---|
| agent | 37 | 0.306 (0.189 to 0.437) | 18 / 19 / 0 |
| single-retrieval-toolmsg | 37 | 0.014 (-0.023 to 0.050) | 5 / 29 / 3 |

Mean score by category:

| Category | agent | single-retrieval | single-retrieval-toolmsg |
|---|---|---|---|
| abstain_absent | 1.00 (n=2) | 1.00 (n=2) | 1.00 (n=2) |
| abstain_false_premise | 1.00 (n=1) | 1.00 (n=1) | 0.83 (n=1) |
| aggregation | 0.83 (n=3) | 0.83 (n=3) | 0.83 (n=3) |
| attribution | 1.00 (n=3) | 0.83 (n=3) | 0.83 (n=3) |
| history | 0.72 (n=3) | 0.33 (n=3) | 0.56 (n=3) |
| latest_state | 1.00 (n=5) | 0.73 (n=5) | 0.80 (n=5) |
| multi_meeting | 0.73 (n=5) | 0.40 (n=5) | 0.40 (n=5) |
| needle | 1.00 (n=3) | 0.33 (n=3) | 0.33 (n=3) |
| paraphrase_fact | 0.94 (n=6) | 0.44 (n=6) | 0.36 (n=6) |
| temporal | 1.00 (n=3) | 0.67 (n=3) | 0.67 (n=3) |
| undecided | 0.83 (n=3) | 0.61 (n=3) | 0.67 (n=3) |

