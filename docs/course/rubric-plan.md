# EECE 503P rubric plan (Application path)

> Planning notes from the start of the project. The "Have" and "Gap" columns are out of date; for the current state see the [technical report](../report.md).

Goal: evidence for a 5 on all 13 criteria by submission. The anchors are
cumulative, so each 5 also needs the 1 and 3 evidence. Team: two members, so the
expected depth is about 100 hours.

Status key: **Have** = evidence exists in the repo today. **Gap** = what a 5 still
needs. Work items refer to the workstreams below.

| # | Criterion | Have | Gap to a 5 | Work |
|---|---|---|---|---|
| 1 | User and workflow | Product overview names the user (people who attend many meetings) and the task (find what was decided, by whom, when). | One real case traced through today's workflow with its delay/cost/risk. Representative evidence of who faces the problem and how often: published studies plus our own observations. | W8 |
| 2 | Success and user value | Answers carry citations and an answer status. | A written acceptance test (correct, complete, every claim cited). Consequences of wrong or incomplete answers. A justified threshold applied to fresh cases, showing when the user can accept an answer and when they should review it. | W4, W7 |
| 3 | Agentic design | Tool-using loop; deterministic evidence gates; human approval for writes and integrations. | Write down agent decisions vs deterministic checks vs human authority. **Test a simpler design on the same cases** (single-shot retrieval + answer, no agent loop). Trace one decision that changed an outcome. | W1, W4 |
| 4 | Baseline and test design | Larkspur dev/test split with a hold-out rule; label review; keyword vs E5 runs. | A credible baseline (simple RAG, plus "current practice" = keyword search over transcripts) on the same questions, model, judge and metrics. Data provenance. Check for biased selection and unequal budgets or tools. | W1, W7 |
| 5 | Task completion | 110 questions × 2 configs, successes and failures reported, 0 failed runs. | Independent verification on **fresh** cases never seen in development. Comparison with the baseline. Uncertainty from repeat runs and confidence intervals. | W1, W7 |
| 6 | Tools, state, and interface | Tool schemas and error codes in code; extensive stale-evidence tests. | A contracts document (each tool's input, output, validation, errors). State and memory scope written down. A malformed model response and stale state tested at the real UI, with the user seeing a correct result or a recoverable error (screenshots). | W6 |
| 7 | Traces and diagnosis | AnswerRun keeps metadata traces; eval saves answers and citations only. | Full saved trajectories (request → model turns → tool calls → final state) for success and failure. One fault located from a trace, fixed, replayed, with before/after. | W1, W4 |
| 8 | Operating constraint and cost | Cost per run recorded ($1.94–1.96 per 110 questions). | Latency (p50/p95), usage and cost per **successful** task, counting failed attempts. Vary the limiting condition (tool budget, model, context limit, local-only). Say where this changes the recommendation. | W1 |
| 9 | Failure handling | Many failure tests exist (withdrawn evidence, cancelled runs, write receipts). No Failure Matrix. | A Failure Matrix. End-to-end tests with expected vs actual behaviour, retries or fallback, and the user-visible result. A harder variation, with final state and no unintended side effects verified. | W6 |
| 10 | Security and human control | Integration writes need review and consent; extensions declare permissions; notes need shown handles. No written threat model. | A threat model (prompt injection through transcripts, notes, Slack messages, extension manifests). Safe-fixture tests showing that protected actions (note writes, memory saves, Slack posts, calendar events) stay blocked, verified from traces and final state. Legitimate access tested. Residual risk recorded. | W5 |
| 11 | Error analysis and regression | Partial answers identified in the baseline; dev misses listed. | Failures grouped by consequence; agent mistakes separated from tool and data faults. A likely fix tested on additional cases. A regression rerun reporting the remaining failure frequency. | W4 |
| 12 | Engineering quality | Packages separated; CI for every package; strong tests. | A user-route document through the main task. A targeted test shown to catch a broken contract (deliberate mutation → CI red), and valid workflows still passing after a change. Naming and legacy cleanup. | W2, W8 |
| 13 | Reproducibility and report | Repo, setup docs, eval commands, result READMEs. | A technical report linking version, inputs, config, command, traces and results to each claim. **An independent rerun** of the main test and a failure case matching the report within a justified tolerance. Recorded replays let a reviewer reproduce without an API key; live reruns use the measured run-to-run spread as the tolerance. | W1, W8 |

## Workstreams, in order

- **W0. Merge the Larkspur benchmark and baseline into `main`.**
- **W1. Evaluation harness.** Save full traces per question. Record and replay model responses (offline, deterministic rerun). Latency and cost per successful task. Repeat runs with bootstrap confidence intervals. A single-shot RAG baseline (same retrieval, one answer call, same citation checks). Budget sweeps.
- **W2. Cleanup.** Use assistant and memory archive terminology and remove obsolete compatibility code.
- **W3. Unified chunking.** One cut per speaker turn, capped at E5's limit; keyword search and E5 share chunks. Then decide on E5 with repeat runs.
- **W4. Error analysis and fix.** Group the dev failures by consequence and cause, using traces. Implement the likeliest fix: a coverage check (every part of the question has a cited passage) and/or the research tool. Iterate on dev, then confirm once on the held-out test split. Define the acceptance test and threshold.
- **W5. Security.** Threat model and prompt-injection fixtures, with tests verified from traces and database state.
- **W6. Failures and contracts.** Failure Matrix, end-to-end failure tests (provider timeout, 5xx, malformed tool call, evidence removed mid-answer, disk full, device loss), contracts document, and UI-level screenshots.
- **W7. Fresh cases.** A second sealed benchmark authored independently, never used in development, plus a few real meetings with questions the team writes. Used once for the final comparison.
- **W8. Report and submission.** User evidence, technical report, poster, demo script, fresh-clone reproduction check.

## Needs from the team (cannot be done by an agent)

- Criterion 1 at 5 needs real user evidence: short interviews or observations (5–8 people who run or attend many meetings), or a diary of the team's own meetings. I can draft the interview guide and collect published evidence.
- Criterion 13 at 5 needs an independent rerun: Aseel (or someone outside the code) follows the report from a fresh clone.
- The Windows hardware test for PR #64.
- Real meeting recordings, with consent, for the fresh-case set.
- The poster, the live demo and the individual defense.
- API budget: about $32 is left on the shared key. The full plan needs roughly $25–35 of runs (repeats are the main cost), so it is tight. More credit or a cheaper judge for repeats would help.
