# Agent vs. a simpler design on Larkspur, 2026-12-02

**Question.** Does the tool-using agent loop earn its cost, compared with the
simplest design that uses the same parts: retrieve once with the user's
question, then answer without tools?

**Result.** It scores far higher, at roughly 5× the assistant cost per correct
answer. Over 3 runs each on all 110 Larkspur questions, the agent scores 0.908
and single retrieval 0.562. The paired difference is +0.345 (95% CI 0.271 to
0.423); the agent is better on 64 questions, tied on 42, and worse on 4. On the
held-out test split (73 questions) the difference is +0.354 (0.263 to 0.450),
and on dev (37 questions) +0.329 (0.203 to 0.459). Assistant cost per correct
answer is $0.0107 for the agent versus $0.0021 for single retrieval (~5× higher,
all attempts included; judge cost is reported separately). The single-retrieval
figure is the known charges: one request (`single-text-3` `t067`) lost its
connection before any response, so whether it was billed is unknown.

| Design (3 runs, 110 questions) | Mean score (95% CI) | Run means | Correct / partial / incorrect / failed per run | Assistant cost / correct | Judge cost / run | Model latency p50 / p95 |
|---|---|---|---|---|---|---|
| Agent loop | **0.908** (0.874–0.938) | 0.918, 0.882, 0.923 | 93.3 / 13.0 / 3.7 / 0.0 | $0.0107 | $0.9357 (+$0.0335 rejudge) | 10.8 s / 33.3 s |
| Single retrieval | 0.562 (0.488–0.633) | 0.577, 0.573, 0.536 | 45.7 / 32.3 / 31.7 / 0.3 | $0.0021 (known charges) | $0.7456 (+$0.0217 rejudge) | 4.0 s / 6.6 s |

Full tables per split and category: [comparison.md](comparison.md).

## Setup

- **Benchmark:** Larkspur (22 synthetic meetings, 110 questions: 37 dev, 73 held-out test). Original runs used labels at commit `b55ff38`; the 4 scope/ambiguity fixes from commit `d044e20` (`t003`, `t007`, `t045`, `t063`) were re-graded on both systems.
- **Model:** `anthropic/claude-haiku-5.5` via OpenRouter, temperature 0. **Judge:** `anthropic/claude-sonnet-5.5`. It sees the question, the labels, the answer and the cited passages. Verdicts are derived from the validated `propositions`, `forbidden_violated`, and `abstained` booleans (score 1 correct, 0.5 partial, 0 incorrect, failed, or judge error).
- **Agent loop** (`--system agent`): the app's assistant. It decides its own searches and reads, with the app's budget (24 model calls, 120 tool calls) and keyword (BM25) search.
- **Single retrieval** (`--system single-retrieval`): the host runs one search with the question (requesting up to 15 passages, trimmed to the 7,000-character single-tool result cap) and passes those passages as plain text. The model answers with no tools; if a reply is malformed, truncated, or cites an unknown handle, the host may ask it to repair the reply up to the model budget without new retrieval (0 repair turns occurred across these 330 answers).
- **Matched conditions:** same questions, model, judge, retrieval index, date (`--now 2026-12-01T09:00:00Z`) and scoring code. Across all 330 single-retrieval answers, the baseline actually received **6 to 7 passages** (median 6, mean 6.2; median **6,372 characters**, range 5,866–6,989). The agent sees as much as its loop retrieves within the app's budget. That difference is the mechanism being tested.

## What the difference comes from

| Category | Agent | Single retrieval |
|---|---|---|
| paraphrase_fact (n=16) | 0.98 | 0.36 |
| needle (n=10) | 0.97 | 0.40 |
| temporal (n=10) | 1.00 | 0.55 |
| latest_state (n=14) | 0.95 | 0.69 |
| history (n=10) | 0.83 | 0.47 |
| multi_meeting (n=14) | 0.79 | 0.45 |
| abstain_absent (n=6) | 1.00 | 0.94 |

One search with the user's wording misses facts phrased differently from the question (paraphrase, needle) and facts spread over several meetings. The agent searches again with other words, reads around passages, and checks later meetings for changes. On abstention questions both designs usually say the answer isn't in the records.

## Agent errors (dev split only; test failures are not inspected)

Across 3 runs × 37 dev questions, 18 of 111 answers were not fully correct (3 incorrect, 15 partial). By consequence for the user:

| Consequence | Answers | Cause found from the traces |
|---|---|---|
| Says the records don't contain an answer that exists (most harmful: the user stops looking) | 3 (`d002` ×1, `d017` ×2) | **Agent fault: context thrash.** In `d017` the agent ran 40 searches over its full 24 model calls. Compaction replaced every earlier result with a one-line "removed" note three times, so it re-searched what it had already found until the budget ran out, then answered "could not find any record". See `show_trace --id d017` on `final/agent-1.json.traces.jsonl.gz`. |
| States something false or overclaims completeness | 3 (`d020` ×1 "firmware, not hardware"; `d029` ×2 "only two suppliers were dropped") | Agent fault: stopped before covering every item of a list question or misread the fix. |
| Leaves out a required part | 12 | Mostly agent coverage (`d015`, `d018` ×2, `d019`, `d020` ×2, `d021`, `d022`, `d029` ×1). `d033` (×3) asks only whether a backup factory was set up, but the label requires the "4–6 weeks of engineering pull" detail — a label-scope issue like `d016` and `t003`. |

The context-thrash fault is fixed in a follow-up change: compaction shortens old results instead of erasing them, keeping every handle, meeting, date and speaker plus a 300-character extract.

## Reproduce

From the repository root on Linux or macOS, run the offline checks.

```bash
eval/reproduce.sh
```

The script rebuilds the six reports in a temporary directory and compares the
tables with `final/`. It also checks strict replay, AMI ES2008, the `d017`
failure and compaction results, and the acceptance table when present. See the
[evaluation README](../../README.md#reproduce-published-results) for
prerequisites and output options.

### Manual fallback

Run these commands from the repository root.

```bash
# Live run (needs OPENROUTER_API_KEY; about $1.00 assistant + $0.94 judge per agent run,
# and $0.10 assistant + $0.75 judge per single-retrieval run):
dart run packages/agp_agent/tool/eval_answers.dart --benchmark eval/benchmarks/larkspur --split all \
  --spend-cap 3 --output /tmp/out.json [--system single-retrieval]

# Offline rebuild of all 6 recorded runs with the current validated judge (no key, no network).
# Run it from a checkout of commit 1189d75. The runs were recorded before PR #68 changed how
# transcripts are split into search passages; on later code every request differs and replay
# reports a divergence on all 110 questions, as it should.
git worktree add /tmp/agp-1189d75 1189d75 && cd /tmp/agp-1189d75
mkdir -p /tmp/b55 /tmp/repro
# b55ff38 predates the eol=lf attribute, so force LF: CRLF transcripts change every request.
git -c core.autocrlf=false -c core.eol=lf archive b55ff38 eval/benchmarks/larkspur | tar -x -C /tmp/b55
R=eval/results/2026-12-02-baselines
for run in agent-1 agent-2 agent-3 single-text-1 single-text-2 single-text-3; do
  case $run in agent-*) system=agent ;; *) system=single-retrieval ;; esac
  # Step 1: re-parse the recording against the b55ff38 labels it was recorded with:
  dart run packages/agp_agent/tool/eval_answers.dart --benchmark /tmp/b55/eval/benchmarks/larkspur \
    --split all --system $system --replay $R/$run.json.cassette.jsonl.gz --reparse \
    --output /tmp/repro/$run.reparsed.json
  # Step 2: replay the saved d044e20 re-grade judge exchanges (t003, t007, t045, t063):
  dart run packages/agp_agent/tool/rejudge.dart --benchmark eval/benchmarks/larkspur \
    --report /tmp/repro/$run.reparsed.json --only t003,t007,t045,t063 \
    --replay $R/final/$run.json.cassette.jsonl.gz --output /tmp/repro/$run.json
done

# Step 3: compare the rebuilt reports, then check they give the same tables as the committed final/:
compare() { dart run packages/agp_agent/tool/compare_runs.dart --split all \
  --run agent=$1/agent-1.json,$1/agent-2.json,$1/agent-3.json \
  --run single-retrieval=$1/single-text-1.json,$1/single-text-2.json,$1/single-text-3.json \
  --baseline single-retrieval; }
compare /tmp/repro
diff <(compare /tmp/repro) <(compare $R/final) && echo "Rebuilt reports match final/."
```

**Replay check (done).** The committed raw cassettes (`agent-N`, `single-text-N`) **fail strict `--replay`** under the current harness. They predate its cassette format: they have no header or per-question result records, and the 3 raw agent cassettes record no role on any of their 2,084 exchanges. Their saved results do not match either. Of the 660 recorded rows, 659 differ from what the current judge validation derives. 638 of those differ only by the fields the validated judge adds to each judgement (`stated_verdict`, `derived_verdict`, `verdict_disagreed`). The other 21 change a verdict, score or judge error:

- 15 answers the judge called `"partial"` with every required proposition false now derive `"incorrect"`.
- 2 earlier `"correct"` grades (`agent-1` `t017`, `agent-3` `t024`) now fail shape validation.
- 4 replies the old parser could not read now parse. `agent-2` `t045` and `single-text-2` `t027` then fail shape validation. `single-text-2` `d015` derives `"incorrect"`, and `single-text-2` `t039` derives `"partial"`.

The raw rows also have no grader record.

So the published reports in `final/` are re-derived, not strictly replayed. Step 1 re-parses each recording against `b55ff38` with `--reparse`: 0 request, role or question divergences on all 6 runs. Step 2 replays the saved `d044e20` re-grade judge exchanges offline with `rejudge --replay`: 0 divergences and 0 errors on all 6 runs. The current-format cassettes that step 1 writes pass strict `--replay` (exit 0, `exact_reproduction: true`) on all 6 runs. Those regenerated cassettes are not committed (0.4–1 MB each); step 1 rebuilds them. To check one, replay `/tmp/repro/$run.reparsed.json.cassette.jsonl.gz` with the step 1 command, without `--reparse`.

Every row in `final/` records its grader (`grading: {judge_model: anthropic/claude-sonnet-5.5, rules_version: 2}`). `compare_runs` refuses to compare or pool rows graded under different judges or rule versions unless `--allow-mixed-grading` is passed. A row without a rules version counts as an unknown grader, even next to another such row. For example, it refuses to compare the raw `single-text-1.json` (unknown rules) with `final/single-text-1.json` (rules v2), or the raw runs with each other. Each report also records a `corpus_hash` of the transcripts, and `rejudge` refuses a benchmark whose corpus or question split differs from the report's, so a re-grade can only change the labels.

## Files

- `agent-N.json`, `single-text-N.json` (N = 1–3): the original live runs as recorded, each with its `.cassette.jsonl.gz`, `.traces.jsonl.gz` and spend journal.
- `final/`: the reports behind the tables above, rebuilt offline from the recorded cassettes via `--reparse` and `rejudge --replay` using the validated judge and separated assistant/judge costs.
- `single-N.json` and `single-N.rejudged.json`: an earlier single-retrieval variant that sent passages as tool messages (retained for history; graded with an earlier parser and cannot replay under the plain-text code).
- `comparison.md`: `compare_runs` output for `all`, `test` and `dev`.

## Limits

- One model (Haiku 5.5) and one benchmark. Larkspur is synthetic. Fresh, independently written cases are still to come.
- Recorded with the search passages from before PR #68 (unified chunking). The agent and single-retrieval numbers here have not been re-run on the new passages.
- The judge is a single LLM. Across the 660 grades in `final/`, the judge's stated verdict disagreed with its own boolean checklist **15 times** (3 agent, 12 single retrieval — all cases where the judge stated `"partial"` with every required proposition `false`; the harness scores from the derived verdict `"incorrect"`). Another **3** judge replies had invalid array shapes (`agent-1` `t017`, `agent-3` `t024`, `single-text-2` `t027`) and are counted as judge errors (score 0).
- `single-text-3` has one failed run (`t067`: the connection closed before any response), counted as incorrect. Whether that request was billed is unknown, so the single-retrieval cost figures are known charges (`unknown_charges` in the report).
- 28 of 110 questions changed score between agent runs (18 of 110 for single retrieval). That is why every score here is a mean over 3 runs with a bootstrap interval.
