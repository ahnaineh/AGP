# Replication on a ChatGPT plan (Dec 5, 2026)

These runs repeat the main comparison with a different model family. We ran them after our OpenRouter keys stopped working. The answers come from `gpt-6.1-terra` through a ChatGPT plan sign-in, and `gpt-6.2-astra` grades them as the judge. The plan bills a flat fee, so the marginal cost per call is $0. It does not let us set temperature or output length, so these runs are less controlled than the [published Haiku runs](../2026-12-02-baselines/README.md). Semantic search (E5) was off, so retrieval used BM25 only.

**Labels.** Live runs, at commit `2a0df77`, with `--split all`. Each question has one answer per run, and the judge is a model. Read these scores as a provisional, model-judged replication, not as the headline result.

## Results

| Benchmark | Design | Runs | Mean score (0–1), per run | Correct, per run | Grounded citations | Model latency p50 |
|---|---|---:|---|---|---|---|
| AMI ES2008 (22 questions, real recorded meetings) | Agent loop | 3 | **0.82 / 0.82 / 0.75** | 18 / 18 / 16 | 80–85% | 8.0–12.6 s |
| AMI ES2008 | Single retrieval | 3 | 0.50 / 0.50 / 0.50 | 11 / 11 / 11 | 40–50% | 3.7–5.8 s |
| Larkspur (110 questions, synthetic archive) | Single retrieval | 3 | 0.44 / 0.42 / 0.45 | 35 / 30 / 34 | 26–27% | 4.8 s |
| Larkspur | Agent loop | — | *still running when this was written* | | | |

On real meetings, the agent loop beats single retrieval by about **+0.3 points** in every run. That matches the direction and rough size of the published Haiku result: 0.932 vs 0.636 on AMI, and 0.908 vs 0.562 on Larkspur. The agent's citations are also grounded about twice as often.

We also ran `gpt-6.2-sol` once per design on AMI:

| AMI ES2008, `gpt-6.2-sol`, 1 run each | Mean score | Correct (of 22) | Grounded citations | Model latency p50 |
|---|---:|---:|---:|---:|
| Agent loop | **0.86** | 19 | 80% | 15.8 s |
| Single retrieval | 0.36 | 8 | 40% | 12.5 s |

The stronger model widens the gap: it does better with tools and worse without them. That is one run each, so the gap is indicative only.

## Files

Each `*.json` file holds the per-question results and a summary. The `*.cassette.jsonl.gz` files keep every model exchange, the `*.traces.jsonl.gz` files keep the full agent trajectories, and the `*.journal.jsonl` files keep the run log. `run_single.sh` holds the exact flags we used. The agent runs used the same flags with `--system agent`.

## Open

- The Larkspur agent runs (Terra ×3, Sol ×1) and Sol single retrieval on Larkspur were still in progress when this was written.
- We plan to grade every answer a second time with a Claude judge (`--judge-provider claude-code`), to check that the ranking holds when the judge comes from a different model family.
