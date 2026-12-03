# Retrieval benchmarks

`benchmarks/` contains `qamar-pilot` and `qamar-pilot-long`. Each benchmark has two inputs.

- `meetings/ID.txt` holds one transcript. Start with `key: value` lines and a line containing only `---`, then add the transcript. The loader requires `started_at`. The `title` and `timezone` fields are optional.
- `questions.json` holds a `questions` array. Question fields are `id`, `query`, `split` (`dev` or `test`), `category`, `meeting_ids`, `evidence`, `required_propositions`, `forbidden_claims`, and `expect_abstain`. `evidence` lists alternative groups of verbatim transcript phrases. A match requires all phrases in at least one group.

`Benchmark.load` checks that every gold phrase appears in a transcript. Gold labels match transcript text independently of chunk IDs, so changing chunk IDs or boundaries cannot change the labels. Tune on `dev` and report on `test`.

```sh
cd packages/agp_memory
dart run agp_memory eval-retrieval --benchmark ../../eval/benchmarks/qamar-pilot --split test --k 10
```

Add `--output report.json` to save the JSON report.

**Qamar Pilot test example (offline, BM25 chunks, 2026-12-01, 22 questions).** Recall@1 was 45.45% (10/22), recall@3 was 86.36% (19/22), and recall@5 and recall@10 were both 90.91% (20/22). Mean reciprocal rank was 0.6303. Retrieval scoring skips the two abstention questions in this split.

## Answer evaluation (live, recorded, replayable)

`packages/agp_agent/tool/eval_answers.dart` runs the assistant on every question and grades each answer with an LLM judge. The judge sees the question, the labels, the answer and the cited passages. Every run writes three files next to `--output`:

- `OUT` — the report: config, summary, each question's answer, citations, judgement, score, cost, model latency, and budget use.
- `OUT.cassette.jsonl.gz` — every model exchange in order (request SHA-256, response, latency).
- `OUT.traces.jsonl.gz` — each question's full trajectory: model turns, tool calls and results, the evidence ledger, the released answer and the judgement.

```sh
cd packages/agp_agent
# Live (needs OPENROUTER_API_KEY; always set a spend cap).
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur --split test \
  --spend-cap 3 --output ../../eval/results/RUN/agent-1.json
# The simpler design: one host search, model answers without tools (may repair malformed replies).
dart run tool/eval_answers.dart ... --system single-retrieval --output .../single-1.json
# Offline replay of a recorded run: no key, no network. Strictly verifies requests,
# roles, question set, benchmark hash and deterministic result fields, including the
# failure code and grader (exits 1 on any mismatch). Strict replay needs a complete
# current-format cassette; pass --reparse to deliberately re-derive results from an
# older one with the current parser.
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur --split test \
  --replay ../../eval/results/RUN/agent-1.json.cassette.jsonl.gz --output /tmp/replay.json
# Repeat runs, confidence intervals, paired differences, assistant cost per correct answer.
# Refuses runs graded by different judges or rule versions, or with no recorded rules
# version, unless --allow-mixed-grading. Costs that include a request with no response
# are labelled "known charges".
dart run tool/compare_runs.dart --split test --run agent=a1.json,a2.json,a3.json \
  --run single=s1.json,s2.json,s3.json --baseline single
# One question's trajectory as Markdown.
dart run tool/show_trace.dart --traces .../agent-1.json.traces.jsonl.gz --id t012
```

### Cross-lingual query translation

`--query-translation` translates each search query into the archive's languages with the agent's model (one small call per query) and fuses the results of every wording. Targets are the languages of the stored passages, most passages first, at most three; an archive with one language makes no call. A passage's language is the one its recording was configured for, given with `--meeting-languages FILE` (a JSON object of meeting id to language, such as [cedar/meeting_languages.json](benchmarks/cedar/meeting_languages.json)). Other passages are tagged by script: Arabic script is `ar`, and Latin script of unknown language adds no target. Translation calls are recorded under the role `translate` and count toward the assistant's cost. The Cedar retrieval runner takes the same flags and records the calls in `OUT.cassette.jsonl.gz`:

```sh
cd packages/agp_agent
dart run tool/eval_multilingual.dart ../../eval/benchmarks/cedar --split dev \
  --query-translation --meeting-languages ../../eval/benchmarks/cedar/meeting_languages.json \
  --spend-cap 0.5 --output ../../eval/results/RUN/cedar-dev-retrieval.json
# Offline, no key:
dart run tool/eval_multilingual.dart ../../eval/benchmarks/cedar --split dev \
  --query-translation --meeting-languages ../../eval/benchmarks/cedar/meeting_languages.json \
  --replay ../../eval/results/RUN/cedar-dev-retrieval.json.cassette.jsonl.gz --output /tmp/replay.json
```

Options: `--e5 DIR` adds local E5 semantic search; `--max-model-calls` and `--max-tool-calls` set the per-question budget (defaults 24 and 120, as in the app); `--now` pins the date the assistant sees (default 2026-12-01T09:00Z) so a recording replays on any day; `--only id,id` limits the questions. Replays with `--e5` need the same E5 model files, and assume E5 scores are identical on the replaying machine.
