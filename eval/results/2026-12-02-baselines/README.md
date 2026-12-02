# Agent vs. a simpler design on Larkspur, 2026-12-02

**Question.** Does the tool-using agent loop earn its cost, compared with the
simplest design that uses the same parts: retrieve once with the user's
question, answer once?

**Result.** Yes. Over 3 runs each on all 110 Larkspur questions, the agent
scores 0.918 and single retrieval 0.582. The paired difference is +0.336
(95% CI 0.267 to 0.409); the agent is better on 63 questions and worse on 2.
The held-out test split alone gives +0.354 (0.267 to 0.443). Cost per correct
answer is about the same ($0.021 vs $0.019).

| Design (3 runs, 110 questions) | Mean score (95% CI) | Run means | Correct / partial / incorrect / failed per run | Cost per correct | Model latency p50 / p95 |
|---|---|---|---|---|---|
| Agent loop | **0.918** (0.888–0.945) | 0.932, 0.891, 0.932 | 94.0 / 14.0 / 2.0 / 0 | $0.0206 | 10.8 s / 33.3 s |
| Single retrieval | 0.582 (0.511–0.650) | 0.600, 0.582, 0.564 | 45.7 / 36.7 / 27.3 / 0.3 | $0.0185 | 4.0 s / 6.6 s |

Full tables per split and category: [comparison.md](comparison.md).

## Setup

- **Benchmark:** Larkspur (22 synthetic meetings, 110 questions: 37 dev, 73 held-out test). Labels at commit `d044e20`.
- **Model:** `anthropic/claude-haiku-5.5` via OpenRouter, temperature 0. **Judge:** `anthropic/claude-sonnet-5.5`. It sees the question, the labels, the answer and the cited passages. Score 1 correct, 0.5 partial, 0 incorrect or failed.
- **Agent loop** (`--system agent`): the app's assistant. It decides its own searches and reads, with the app's budget (24 model calls, 120 tool calls) and keyword (BM25) search.
- **Single retrieval** (`--system single-retrieval`): the host runs one search with the question (15 passages). The model answers once with no tools. Same model, prompt, search function, answer format and citation checks; only the agent's own search decisions are removed.
- **Matched conditions:** same questions, model, judge, retrieval index, date (`--now 2026-12-01T09:00Z`) and scoring code. Single retrieval sees up to 15 passages (about 12,000 characters). The agent sees as much as its loop retrieves within the app's budget. That difference is the mechanism being tested.

## What the difference comes from

| Category | Agent | Single retrieval |
|---|---|---|
| paraphrase_fact (n=16) | 0.98 | 0.38 |
| needle (n=10) | 1.00 | 0.40 |
| temporal (n=10) | 1.00 | 0.55 |
| latest_state (n=14) | 0.98 | 0.69 |
| history (n=10) | 0.83 | 0.50 |
| multi_meeting (n=14) | 0.79 | 0.48 |
| abstain_absent (n=6) | 1.00 | 0.94 |

One search with the user's wording misses facts phrased differently from the question (paraphrase, needle) and facts spread over several meetings. The agent searches again with other words, reads around passages, and checks later meetings for changes. On abstention questions both designs correctly say the answer isn't in the records.

## Agent errors (dev split only; test failures are not inspected)

Across 3 runs × 37 dev questions, 21 of 111 answers were not fully correct. By consequence for the user:

| Consequence | Answers | Cause found from the traces |
|---|---|---|
| Says the records don't contain an answer that exists (most harmful: the user stops looking) | 3 (d002 ×1, d017 ×2) | **Agent fault: context thrash.** In d017 the agent ran 40 searches (mostly 15 passages each) over its full 24 model calls. Compaction replaced every earlier result with a one-line "removed" note three times, so it re-searched what it had already found until the budget ran out, then answered "could not find any record". See `show_trace --id d017` on `agent-1.json.traces.jsonl.gz`. |
| States something false or overclaims completeness | 3 (d020 "firmware, not hardware"; d029 ×2 "only two suppliers were dropped") | Agent fault: stopped before covering every item of a list question. |
| Leaves out a required part | 15 | Mostly agent coverage (d018, d020, d021, d022). d033 (×3) asks only whether a backup factory was set up, but the label requires the "4–6 weeks of engineering pull" detail. That is a label-scope problem, to fix like d016 and t003. |

The context-thrash fault is fixed in a follow-up change: compaction shortens old results instead of erasing them, keeping every handle, meeting, date and speaker plus a 300-character extract. On the 10 failing dev questions × 3 runs, the false "not found" answers went from 3 to 0. A full dev rerun is the regression check. See `../2026-12-02-compaction/`.

## Reproduce

```sh
cd packages/agp_agent
# Live (needs OPENROUTER_API_KEY; about $1.95 per agent run and $0.83 per single-retrieval run):
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur --split all \
  --spend-cap 3 --output OUT.json [--system single-retrieval]
# Offline replay of a recorded run (no key, no network). Use the labels the run was
# recorded with (commit b55ff38) so the judge requests match:
git archive b55ff38 eval/benchmarks/larkspur | tar -x -C /tmp/b55
dart run tool/eval_answers.dart --benchmark /tmp/b55/eval/benchmarks/larkspur --split all \
  --replay ../../eval/results/2026-12-02-baselines/agent-1.json.cassette.jsonl.gz --output /tmp/replay.json
# Then the label fixes from d044e20 (t003, t007, t045, t063):
dart run tool/rejudge.dart --benchmark ../../eval/benchmarks/larkspur --report /tmp/replay.json \
  --only t003,t007,t045,t063 --output /tmp/final.json
# The comparison:
dart run tool/compare_runs.dart --split all --run agent=final/agent-1.json,final/agent-2.json,final/agent-3.json \
  --run single-retrieval=final/single-text-1.json,final/single-text-2.json,final/single-text-3.json --baseline single-retrieval
```

**Replay check (done).** All 6 runs used in the result replayed offline with **0 divergences**: identical answers, citations and judgements for 110 of 110 questions each. Replaying with the *newer* labels instead gave exactly 4 divergences, on the 4 questions whose labels changed. So replay detects a change in its inputs, and only that change. Replays re-parse the judge's saved replies with the final parser, which recovered 3 grades that an earlier parser had failed on (single-text-2: 0.573 → 0.582).

## Files

- `agent-N.json`, `single-text-N.json` (N = 1–3): the runs as recorded, each with its `.cassette.jsonl.gz` (every model exchange), `.traces.jsonl.gz` (every question's trajectory) and spend journal.
- `final/`: the reports behind the table above: replayed with the final code, then re-graded for the 4 label fixes. Their traces keep the cited passages and the re-grade calls.
- `single-N.json` and `single-N.rejudged.json`: an earlier single-retrieval variant that sent passages as tool messages. Its scores are the same (+0.006, CI −0.023 to 0.033), but it can't be replayed under the final code, which sends passages as plain text.
- `comparison.md`: `compare_runs` output for all, test and dev.

## Limits

- One model (Haiku 5.5) and one benchmark. Larkspur is synthetic. Fresh, independently written cases are still to come.
- The judge is a single LLM. Its validity against an independent reference has not yet been measured. With the final parser, all 660 grades in `final/` parsed (0 judge errors). The tool-message variant was graded with the earlier parser and has 4 judge errors scored 0.
- `single-text-3` has one failed run (t067, provider error), counted as incorrect.
- 26 of 110 questions changed score between agent runs. That is why every number here is a mean over 3 runs with a bootstrap interval.
