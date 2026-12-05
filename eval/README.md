# Evaluation

## Reproduce published results

```bash
eval/reproduce.sh
```

From the repository root on Linux or macOS, use Bash, Git, Dart 3.13.5,
Python 3 and system SQLite (`libsqlite3-dev` on Debian/Ubuntu).
Setup fetches any missing pinned commits from `origin` and installs locked
Dart dependencies. The evaluations then run offline without an API key.
The script checks individual questions and their comparison tables for
Larkspur and AMI ES2008, replays the Larkspur compaction runs, and checks the
`d017` failure trace and the acceptance table when published.
A failed check stops the script with a nonzero exit code.

Reports and logs go to a fresh directory under `TMPDIR` (default `/tmp`).
Use `--out DIR` to choose a new or empty directory. Both locations must resolve
outside the repository work tree. On Windows, the [PowerShell
reproducer](results/2026-12-03-independent-rerun/reproduce.ps1) covers the
Larkspur comparison and strict replay.

## Retrieval benchmarks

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

### Running without OpenRouter

From `packages/agp_agent`, run `dart run tool/chatgpt_login.dart`. Open the URL
it prints and grant Duo permission to use your ChatGPT plan. The CLI saves the
session outside the repository with mode 0600. Run
`dart run tool/chatgpt_login.dart --list-models` to choose a model slug.
Use `--session` on the login CLI and `--chatgpt-session` on an evaluator to
use a different session file. The default is
`${XDG_CONFIG_HOME:-$HOME/.config}/duo-eval/chatgpt-session.json`.
The session file requires a filesystem with POSIX permissions.

```sh
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur \
  --split test --provider chatgpt --model CHATGPT_MODEL_SLUG \
  --judge-provider claude-code --output /tmp/duo-plan.json
```

The judge defaults to the answering provider. Claude Code uses the locally
authenticated CLI and defaults to `claude-sonnet-5-5`, with up to two concurrent
judges (`--judge-concurrency`). Use `--judge-model` to select another judge.
The same provider options work with `rejudge.dart`. Use `--provider chatgpt`
and `--model` with `--query-translation` in `eval_multilingual.dart`.

The evaluators check arguments and benchmark inputs for the saved ChatGPT access
and refresh tokens and the configured OpenRouter key. If a credential is present,
the evaluator exits 65 before sending a prompt. The transport also screens
requests and provider replies before writing artifacts.

OpenRouter sends a 4,096-token output cap and temperature 0. The ChatGPT plan
endpoint uses provider defaults for both fields, matching the desktop app and the
[Sign in with ChatGPT request limits](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations).
Check `generation_controls` in the run config or cassette exchange. A null field
means the endpoint supplies the default.

Plan runs report input, output, and cached tokens, with zero per-call charges.
`--list-price-per-mtok in,out` estimates list price in USD per million input and
output tokens, with cached tokens included in the input. The spend ledger counts
calls with unknown input or output usage under `usage_missing` and flags the
affected totals and estimate as lower bounds. When no call reports cached tokens,
the provider's cached total is `null`. Missing cache counts also flag token
totals as lower bounds. Reported usage counts for incomplete replies and refusals.
Replay journals use the original exchange durations.

An authorization failure saves the partial results and exits 77. This includes
ChatGPT HTTP 401/403, rejected ChatGPT refresh grants, OpenRouter HTTP 401, and
Claude Code sign-in errors. A live subscription usage-limit stop saves the partial
results and exits 1. Use `--only` with a fresh output path to resume selected
questions.

For new answer runs, judge failures appear under `judge_error` with a null score.
They are counted under `judge_errors` and excluded from `mean_score`. The evaluator
exits 2 if grading is incomplete. A failed regrade saves the previous valid grade
and the failed attempt. Replays of older cassettes without `harness_version`
preserve their published zero-score treatment and historical exit behavior.

For offline replay or regrading from a cassette, pass `--replay` and the recorded
provider and model flags. Replay needs no provider sign-in or judge process. Older
cassettes without provider fields default to OpenRouter. The original AMI agent
requests use the prompt from the pinned AMI revision. Run [the offline reproduction
script](reproduce.sh) for those historical results.

### Cross-lingual query translation

`--query-translation` translates each search query into the archive's known languages with the agent's model (one small call per query) and fuses the results of every wording. A passage's language is known only from the transcription: the language the speech provider reported for most of its words, else its recording's configured languages. A benchmark gives those in `story.json` as each meeting's `spoken_languages`, loaded as the recording's configured languages, as the app stores them (Cedar has them; Larkspur does not). Passages of unknown language add no target, and no language is guessed from the text. Targets are the known languages ranked by passage count, at most three; with fewer than two, no call is made. Translation calls are recorded under the role `translate` and count toward the assistant's cost. The Cedar retrieval runner takes the same flag and records the calls in `OUT.cassette.jsonl.gz`. It uses the system SQLite on Linux and macOS (as the app does), so run `dart pub get` once with network access; after that, replays run offline (checked under `unshare -Urn`):

```sh
cd packages/agp_agent
dart run tool/eval_multilingual.dart ../../eval/benchmarks/cedar --split dev \
  --query-translation --spend-cap 0.5 --output ../../eval/results/RUN/cedar-dev-retrieval.json
# Offline, no key:
dart run tool/eval_multilingual.dart ../../eval/benchmarks/cedar --split dev \
  --query-translation --replay ../../eval/results/RUN/cedar-dev-retrieval.json.cassette.jsonl.gz --output /tmp/replay.json
```

The retrieval report sets `translation_partial` when any answerable question in
the split lacks a successful translation, including when `--only` limits the run
or a quota stops it early. It lists translated and untranslated IDs under
`query_translation`. Conditions with `+translation` aggregate only successfully
translated questions. The baseline conditions still cover the whole split.

Options: `--e5 DIR` adds local E5 semantic search; `--single-result-chars N` (single retrieval only) raises the character cap on its one search result from the app's 7,000, so the baseline can see all 15 passages for a budget-matched comparison; `--max-model-calls` and `--max-tool-calls` set the per-question budget (defaults 24 and 120, as in the app); `--now` pins the date the assistant sees (default 2026-12-01T09:00Z) so a recording replays on any day; `--only id,id` limits the questions. Replays with `--e5` need the same E5 model files, and assume E5 scores are identical on the replaying machine.
