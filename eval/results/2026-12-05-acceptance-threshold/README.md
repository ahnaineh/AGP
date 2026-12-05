# When can the user accept an answer? 2026-12-05

**Acceptance test.** An answer passes when it is *correct*: it states every required fact, makes none of the forbidden claims, and cites the passages that support it (judge rules v2, the same grading as every other result here). A *partial* answer leaves out a required fact. An *incorrect* answer states something false or says the records hold no answer when they do.

**Why it matters.** An incorrect answer is the costly failure. A user who is told "we agreed on Friday" when the meeting moved it to Monday misses the deadline. A user who is told "there is no record" stops looking for a decision that exists. A partial answer is less harmful, because each stated fact is still cited and can be opened.

**The rule (what the user sees on screen).** Duo marks every answer with a status, citations and any limitation notice. We use those three signals and nothing else:

- **Accept** when the answer status is *answered*, it has at least one citation, and it shows no limitation notice.
- **Review** when the answer is *partial* or *not found*, has no citation, or shows "The investigation was cut short by budget or context limits". Open the cited lines, or ask again more narrowly.

The rule was fixed from the development split only, then applied unchanged to the held-out split and to the fresh AMI meetings. This is an offline analysis of the recorded runs in [2026-12-02-baselines](../2026-12-02-baselines/README.md) (3 agent runs) and [2026-12-02-ami](../2026-12-02-ami/README.md) (1 agent run). It makes no new model calls and costs $0.

## Result

| Set | Group | Answers | Correct | Partial | Incorrect | Failed / judge error |
|---|---|---:|---:|---:|---:|---:|
| Larkspur dev (development) | Accept | 98 | 83 (84.7%) | 15 (15.3%) | 0 (0.0%) | 0 |
| Larkspur dev (development) | Review | 13 | 10 (76.9%) | 0 (0.0%) | 3 (23.1%) | 0 |
| Larkspur test (held out) | Accept | 172 | 155 (90.1%) | 14 (8.1%) | 1 (0.6%) | 2 |
| Larkspur test (held out) | Review | 47 | 32 (68.1%) | 10 (21.3%) | 5 (10.6%) | 0 |
| AMI ES2008 test (fresh) | Accept | 15 | 15 (100.0%) | 0 (0.0%) | 0 (0.0%) | 0 |
| AMI ES2008 test (fresh) | Review | 7 | 5 (71.4%) | 1 (14.3%) | 1 (14.3%) | 0 |

Larkspur counts are answers across 3 runs (37 dev and 73 test questions per run). AMI is one run of 22 questions from real recorded meetings that were not used to develop the agent.

## Reading this

- **Accepted answers are almost never wrong.** On the held-out split, 1 of the 170 graded accepted answers was incorrect (0.6%; the other 2 of 172 were judge errors). On the fresh AMI meetings, 0 of 15 were. The "Review" flag caught 5 of the 6 incorrect held-out answers and the only incorrect AMI answer.
- **The cost of the rule is review time.** About 1 answer in 5 is flagged on Larkspur test (47 of 219), and 7 of 22 on AMI. Most flagged answers are in fact correct (68–71%), so the flag is cautious, not a verdict.
- **Residual risk.** 8.1% of accepted held-out answers were partial: correct as far as they go, but missing a required detail, usually one item of a list question. For a question that asks for *every* item ("which suppliers were dropped?"), the user should still open the citations.
- **Limits.** One model (`anthropic/claude-haiku-5.5`), one LLM judge, 22 fresh questions. The judge's stated verdict disagreed with its own checklist 15 times in 660 Larkspur grades; the harness scores from the checklist. The AMI set is too small to bound the rate of incorrect accepted answers tightly: 0 of 15 is consistent with a true rate of up to about 20% (95% one-sided).

## Reproduce

From the repository root, with Python 3 and no API key:

```sh
python eval/results/2026-12-05-acceptance-threshold/threshold.py
```

It prints the table above from the committed reports in `eval/results/2026-12-02-baselines/final/` and `eval/results/2026-12-02-ami/`.
