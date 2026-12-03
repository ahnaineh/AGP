# AMI ES2008 answer results, 2026-12-02

The agent scored higher than single retrieval on 7 of 22 reporting-only test questions, tied on 15 and scored lower on none. The mean difference was **+0.295 points per question** (paired 95% bootstrap interval across questions, +0.114 to +0.477). This was one live run per design on four recorded meetings from one AMI role-play series. The direction matches the [Larkspur result](../2026-12-02-baselines/README.md), which used synthetic meetings and three runs per design.

| Recorded live result | Agent loop | Single retrieval |
|---|---:|---:|
| Mean answer score (0–1, 22 questions each) | 0.932 | 0.636 |
| Correct / partial / incorrect / failed (answers) | 20 / 1 / 1 / 0 | 14 / 0 / 8 / 0 |
| Answers citing a complete gold evidence group (20 answerable questions) | 17/20 (85%) | 11/20 (55%) |
| Assistant cost per fully correct answer (USD, all attempts included) | $0.0060 | $0.0011 |
| Judge cost for the run (USD) | $0.1416 | $0.1086 |
| Total assistant and judge cost for the run (USD) | $0.2615 | $0.1238 |
| Assistant model time per question, p50 / p95 (seconds) | 10.6 / 17.5 | 3.4 / 4.6 |

Correct answers earn 1 point, partial answers 0.5 and incorrect or failed answers 0. The citation measure excludes the two questions designed for abstention. Assistant cost per correct answer was 5.5× higher for the agent. Both runs recorded zero judge errors and zero disagreements between the judge's stated verdict and its checklist.

| Category | Test questions | Agent mean (0–1) | Single retrieval mean (0–1) |
|---|---:|---:|---:|
| paraphrase_fact | 14 | 0.93 | 0.64 |
| latest_state | 4 | 0.88 | 0.25 |
| attribution | 1 | 1.00 | 1.00 |
| needle | 1 | 1.00 | 1.00 |
| abstain_absent | 2 | 1.00 | 1.00 |

## Recorded conditions

The author ran both designs on Windows 11 x64 with Dart 3.13.5. Both used the reviewed AMI labels from `4c75c18` (merged in `f3ad242`), benchmark hash `b4426b018e1e8bdcc4a7a7f610702cbc498526dc5c021d25dadd676a70470748`, and the same 22 test IDs. The assistant was `anthropic/claude-haiku-5.5` via OpenRouter and the judge was `anthropic/claude-sonnet-5.5`, rules v2. Both used BM25, the clock `2026-12-01T09:00:00Z`, a $2 cap per run, and ceilings of 24 model calls and 120 tool calls per question.

The agent made a median of 4 model calls and 6.5 tool calls per question. Single retrieval made a median of 1 model call and 2 host tool calls. The reports, cassettes, traces and spend journals are alongside this README. [Agent report](agent-1.json) · [Single-retrieval report](single-1.json)

## Where the answers differed

An offline BM25 check against the reviewed labels found a complete evidence group in the top 10 passages for **11/20** answerable questions. All seven agent wins (`a04`, `a09`, `a10`, `a12`, `a16`, `a18`, `a20`) were among the nine retrieval misses. The agent made multiple searches on each of those seven questions. Retrieval rank and final answer grade are separate measurements. For example, on `a13` single retrieval earned full credit even though its citations did not contain a complete gold evidence group. [Benchmark and retrieval results](../../benchmarks/ami-es2008/README.md)

The judge marked all eight incorrect single-retrieval answers as abstentions and flagged zero listed forbidden claims. Some abstentions included incorrect statements about the meetings. On `a10` the answer said the material was unsettled and named titanium and wood as the only candidates. In ES2008d at 25:12, the project manager says the case is rubber. [Single-retrieval answers](single-1.json) · [ES2008d transcript](../../benchmarks/ami-es2008/meetings/ES2008d.txt#L435)

| Agent question | Grade | What the recording shows |
|---|---|---|
| `a09`, lost-remote finder | Partial | The answer correctly says the finder was dropped. It omits the bright colours that replaced it. |
| `a15`, final prototype | Incorrect | After 10 tool calls, the agent said no final pick was recorded. The author flagged the label for review because the dialogue expresses preferences without an explicit vote. At 11:24–11:27 the designers name the potato and the project manager agrees tentatively. At 29:58 the project manager calls the Martian a second choice. The published grade uses the potato label. |

## Reproduce offline

From the repository root, use Bash and Dart 3.13.5. The merged benchmark revision below has the same evaluation code and labels as `4c75c18`. Later agent prompts change the recorded requests. The commands read both live recordings and write all generated files to a fresh temporary directory.

```bash
r="$(git rev-parse --show-toplevel)/eval/results/2026-12-02-ami"
work=$(mktemp -d)
git archive f3ad242 packages eval/benchmarks/ami-es2008 | tar -x -C "$work"
cd "$work/packages/agp_agent"
dart pub get --enforce-lockfile
dart run tool/compare_runs.dart --split test --baseline single-retrieval \
  --run "agent=$r/agent-1.json" --run "single-retrieval=$r/single-1.json"
for system in agent single-retrieval; do
  case "$system" in agent) run=agent-1 ;; single-retrieval) run=single-1 ;; esac
  dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/ami-es2008 \
    --split test --system "$system" --now 2026-12-01T09:00:00Z \
    --replay "$r/$run.json.cassette.jsonl.gz" --output "$work/$run.replayed.json"
done
cd ../agp_memory
dart pub get --enforce-lockfile
dart run agp_memory eval-retrieval --benchmark ../../eval/benchmarks/ami-es2008 \
  --split test --k 10 --output "$work/retrieval.json"
```

Each strict replay reports `exact_reproduction: true`, 22 questions and zero divergences. Replay incurs $0 in new model charges. With dependencies already cached, add `--offline` to both `dart pub get` commands.

For a new live measurement, use the pinned `agp_agent` checkout and the same benchmark, split, system and clock. Supply `OPENROUTER_API_KEY`, omit `--replay`, set `--spend-cap 2` and use a fresh output path for each system. Run-to-run variation on AMI and the wording of the `a15` label remain open.
