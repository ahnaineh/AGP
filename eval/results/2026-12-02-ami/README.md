# Agent vs. single retrieval on AMI ES2008, 2026-12-02

**Question.** Does the agent's lead over single retrieval on Larkspur (0.908 vs.
0.562, synthetic meetings) hold on real meetings that neither system was
developed on?

**Result.** Yes. On the 22 AMI ES2008 questions the agent scores **0.932** and
single retrieval **0.636**. The agent is better on 7 questions, tied on 15 and
worse on none. Assistant cost per correct answer is $0.0060 for the agent and
$0.0011 for single retrieval (about 5.5× higher, close to the ~5× on Larkspur).
This is one run per system, so treat the numbers as a replication check, not a
precise estimate.

| Design (1 run, 22 questions) | Mean score | Correct / partial / incorrect / failed | Grounded citations | Assistant cost / correct | Judge cost | Model latency p50 / p95 |
|---|---|---|---|---|---|---|
| Agent loop | **0.932** | 20 / 1 / 1 / 0 | 0.85 | $0.0060 | $0.1416 | 10.6 s / 17.5 s |
| Single retrieval | 0.636 | 14 / 0 / 8 / 0 | 0.55 | $0.0011 | $0.1086 | 3.4 s / 4.6 s |

| Category | n | Agent | Single retrieval |
|---|---|---|---|
| paraphrase_fact | 14 | 0.93 | 0.64 |
| latest_state | 4 | 0.88 | 0.25 |
| attribution | 1 | 1.00 | 1.00 |
| needle | 1 | 1.00 | 1.00 |
| abstain_absent | 2 | 1.00 | 1.00 |

## Setup

- **Benchmark:** `eval/benchmarks/ami-es2008` at commit `4c75c18` (labels after
  the PR #77 review corrections), test split, 22 questions. Benchmark hash
  `b4426b018e1e…` in both reports.
- **Model:** `anthropic/claude-haiku-5.5` via OpenRouter. **Judge:**
  `anthropic/claude-sonnet-5.5`, grading rules version 2. 0 judge errors, 0
  verdict disagreements.
- **Search:** keyword (BM25) only, no E5 (`"e5": false`).
- **Matched conditions:** same questions, model, judge, index, date
  (`--now 2026-12-01T09:00:00Z`) and scoring code. The agent uses the app's
  budget (24 model calls, 120 tool calls). Median per question: agent 4 model
  calls and 6.5 tool calls, single retrieval 1 model call and 2 tool calls.
- **Machine:** Windows 11 x64, Dart 3.13.5. It was run independently of the
  machine that produced the Larkspur results.

## What the difference comes from

All 7 questions where the agent wins (`a04`, `a09`, `a10`, `a12`, `a16`,
`a18`, `a20`) are ones where the answer is a late decision or is phrased
differently from the question. Six of them (`a04`, `a09`, `a10`, `a12`, `a16`,
`a18`) are among the 7 questions whose gold passage the keyword search missed in
the top 10 in the PR #77 retrieval baseline (measured before the label review). One search with the user's wording does not
reach the passage. The agent searches again with other words and checks the
last meeting.

**Single retrieval fails safely.** All 8 of its incorrect answers are
abstentions ("the records don't confirm…"). None states a false fact or
violates a forbidden claim. The cost of the simpler design is missed answers,
not wrong ones.

## Agent errors

| Question | Verdict | Cause from the trace |
|---|---|---|
| `a09` lost-remote finder | partial | Says correctly that the final design has no finder, but does not give bright colours as what replaces it. |
| `a15` final prototype | incorrect | 10 tool calls. Finds "leaning towards the potato" and also "I do like the Martian remote" / "let's all go for the yellow" in `ES2008d`, and concludes no final pick is recorded. The transcript has preference statements but no explicit vote, so this label should be reviewed. The label may be stricter than the source supports. |

## Reproduce

```sh
cd packages/agp_agent
# Live (needs OPENROUTER_API_KEY).
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/ami-es2008 --split test \
  --spend-cap 2 --now 2026-12-01T09:00:00Z --output ../../eval/results/2026-12-02-ami/agent-1.json
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/ami-es2008 --split test \
  --spend-cap 2 --now 2026-12-01T09:00:00Z --system single-retrieval \
  --output ../../eval/results/2026-12-02-ami/single-1.json
# Offline replay, no key.
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/ami-es2008 --split test \
  --replay ../../eval/results/2026-12-02-ami/agent-1.json.cassette.jsonl.gz --output /tmp/replay.json
```

Total spend: $0.26 (agent) + $0.12 (single retrieval), judge included.
