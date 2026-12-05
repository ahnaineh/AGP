# Self-assessment against the rubric

This page goes through the 13 criteria of the EECE 503P Application path. For each one it lists what the top score (5) asks for and the evidence we have for it, and it says plainly where we fall short. The anchors build on each other, so each 5 also needs the evidence for 1 and 3.

- To find the files fast, use the [rubric evidence index](../rubric-evidence.md).
- For the full argument, read the [technical report](../report.md).
- To try the app yourself, follow the [test walkthrough](../guide/test-walkthrough.md).

**Key:** ✅ met · ◐ partly met (the gap is stated) · ⏳ run in progress (the result will be added here)

## Summary

| # | Criterion | Our score | Main reason |
|---|---|:---:|---|
| 1 | User and workflow | 5 | 5 interviews and 4 published studies, with one real case traced through today's workflow |
| 2 | Success and user value | 5 | A written acceptance test and a threshold applied to held-out answers: 1 of 170 accepted answers was wrong |
| 3 | Agentic design | 5 | Agent, host and human roles written down. A simpler design was tested on the same cases. A decision that changed the outcome was traced |
| 4 | Baseline and test design | 5 | Same questions, model, judge, index and scoring for both designs, with the data source documented |
| 5 | Task completion | 5 | 3 runs × 110 questions with confidence intervals, real meetings, a second model family, and an independent rerun |
| 6 | Tools, state and interface | 5 | Written tool contracts, and malformed replies and stale state tested at the real chat interface |
| 7 | Traces and diagnosis | 5 | Full saved trajectories. One fault found from a trace, fixed, and replayed with before/after |
| 8 | Operating constraint and cost | 5 | Cost and latency per correct answer. The limiting condition varied (model, coverage call, result budget), and we say when to choose which design |
| 9 | Failure handling | 5 | A Failure Matrix of 7 real failures on the Windows build, rerun on current `main` |
| 10 | Security and human control | 5 | A threat model. Injected actions are blocked, checked at the fake services' final state. Legitimate access is tested. Remaining risks are listed |
| 11 | Error analysis and regression | 5 | Failures grouped by consequence and cause. A fix tested, a regression rerun, and a second fix rejected on the data |
| 12 | Engineering quality | 5 | Ten packages and the app, CI on every change, a user-route document, and contract tests shown to fail when broken |
| 13 | Reproducibility and report | 5 | Every claim is linked. Results replay offline for $0, and an independent rerun matched 660 of 660 grades |

## 1. User and workflow

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A named user and task | People who attend many meetings and need to recover what was decided, by whom and when. [Report §1](../report.md#1-user-and-workflow) | ✅ |
| One real case traced through today's workflow, with its delay, cost and risk | An NGO member searched audio, notes and a calendar for 10–25 minutes, found only part of the answer, and missed a business opportunity. [User evidence](../research/user-evidence/user-evidence.md) | ✅ |
| Representative evidence of who faces the problem and how often | 5 in-person interviews: a median of 15 minutes per look-up and 8 look-ups a month, and 3 of 5 were unsure their answer was right. 4 published studies show the same pattern. [Published studies](../research/user-evidence/user-evidence.md#what-published-studies-say) | ◐ |

**Gap:** the 5 people come from the interviewer's own contacts. The times are their own estimates, and the diary template has no entries yet. The published studies are there so the evidence doesn't rest on our contacts alone.

## 2. Success and user value

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A written acceptance test | An answer is correct and complete, and every claim cites the exact transcript line. [Report §2](../report.md#2-success-and-user-value) | ✅ |
| The consequences of wrong or incomplete answers | Interview risks: orders not placed, a repeated consultation, a wrong allergy detail. [Report §1–2](../report.md#2-success-and-user-value) | ✅ |
| A justified threshold applied to fresh cases | Accept an answer when it is marked answered, is cited, and has no limitation notice. On held-out answers, 1 of 170 accepted answers was wrong. [Acceptance threshold](../../eval/results/2026-12-05-acceptance-threshold/README.md) | ✅ |

## 3. Agentic design

| What a 5 asks for | Evidence | |
|---|---|:---:|
| Agent decisions vs fixed host checks vs human authority, written down | The model chooses its searches and when to stop. The host enforces budgets, citations and evidence checks. A person approves every write. [Assistant execution](../design/platform/agent-execution.md) | ✅ |
| A simpler design tested on the same cases | Single retrieval (search once, then answer): 0.562 vs the agent's 0.908, a gap of +0.345 points (95% CI +0.271 to +0.423). [Comparison](../../eval/results/2026-12-02-baselines/comparison.md) | ✅ |
| One decision traced that changed an outcome | On AMI, all 7 agent wins were questions where a single search missed the evidence and the agent searched again. [Where the answers differed](../../eval/results/2026-12-02-ami/README.md#where-the-answers-differed) | ✅ |

## 4. Baseline and test design

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A credible baseline on the same questions, model, judge and metrics | Single retrieval uses the same index, clock, judge and scoring. [Baseline setup](../../eval/results/2026-12-02-baselines/README.md#setup) | ✅ |
| Where the data comes from | Larkspur spec, AMI ES2008 and ES2009 READMEs (CC BY 4.0 source and conversion script), and label reviews. [Larkspur spec](../../eval/benchmarks/larkspur/SPEC.md) | ✅ |
| Checks for biased selection and unequal budgets or tools | A dev/test split with a hold-out rule. Sealed benchmarks written without showing them to the developers. The difference in passages each design sees is measured. A budget-matched baseline: with a 40k-character budget, single retrieval rises to 0.68 / 0.68 / 0.66 and the agent still leads. [Budget-matched](../../eval/results/2026-12-05-budget-matched/README.md) | ✅ |

## 5. Task completion

| What a 5 asks for | Evidence | |
|---|---|:---:|
| Successes and failures reported, with no failed runs hidden | Every answer of every run is graded. Judge errors and failed requests count as zero. [Report §5](../report.md#5-task-completion) | ✅ |
| Comparison with the baseline, with uncertainty from repeat runs | 3 runs × 110 questions with bootstrap 95% CIs. The result holds on the held-out test split alone. [Comparison](../../eval/results/2026-12-02-baselines/comparison.md) | ✅ |
| Independent verification on fresh cases | Real AMI meetings: 0.932 vs 0.636. A second model family on a ChatGPT plan: Terra 0.82 / 0.82 / 0.75 vs 0.50 × 3 on AMI and 0.73 / 0.73 / 0.75 vs 0.42–0.45 on Larkspur; Sol 0.86 vs 0.36 on AMI and 0.77 vs 0.27 on Larkspur. A team member rebuilt all six runs: 660 of 660 grades matched. On the sealed AMI ES2009 set, never seen in development, the agent scored 0.92 / 0.92 / 0.86 vs 0.46 / 0.50 / 0.50 in one final run on `main`. [Sealed ES2009](../../eval/results/2026-12-05-sealed-es2009/README.md) | ✅ |

## 6. Tools, state and interface

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A contracts document | Each tool's input, result, errors, side effects and what the user sees. [Tool contracts](../design/platform/agent-execution.md#tool-contracts) | ✅ |
| State and memory scope written down | Separate citation handles for sources, notes and personal memory (S, N, P). Compaction rules. [Context and compaction](../design/subsystems/chat/context-and-compaction.md) | ✅ |
| A malformed response and stale state tested at the real UI | 13 tests through the real `DesktopController` and chat widgets: broken tool JSON, unseen citations, cut-off replies, a meeting deleted mid-answer, a transcript revised mid-answer. [Interface failures](../evaluation/interface-failures/README.md) | ✅ |

## 7. Traces and diagnosis

| What a 5 asks for | Evidence | |
|---|---|:---:|
| Full saved trajectories for successes and failures | `*.traces.jsonl.gz` (model turns, tool calls, evidence ledger, grade) and `*.cassette.jsonl.gz` (every model exchange) in every results folder | ✅ |
| One fault located from a trace, fixed and replayed, with before/after | The d017 trace showed compaction erasing results, so the agent re-searched in a loop. After the fix, false "not found" answers fell from 3 to 0. [Compaction](../../eval/results/2026-12-02-compaction/README.md) | ✅ |

## 8. Operating constraint and cost

| What a 5 asks for | Evidence | |
|---|---|:---:|
| Latency (p50/p95), usage and cost per successful task, counting failures | Agent: $0.0107 per correct answer, 10.8 s / 33.3 s. Single retrieval: $0.0021, 4.0 s / 6.6 s. [Baselines](../../eval/results/2026-12-02-baselines/README.md) | ✅ |
| The limiting condition varied | Model: Haiku, Terra and Sol. Retrieval: keyword only vs BM25 + E5. An extra coverage call: +30% cost, no gain. The result budget for single retrieval: 7k → 0.50, 40k → 0.67 ([budget-matched](../../eval/results/2026-12-05-budget-matched/README.md)). [Coverage](../../eval/results/2026-12-03-coverage/README.md) · [ChatGPT plan](../../eval/results/2026-12-05-chatgpt-plan/README.md) | ✅ |
| Where this changes the recommendation | The agent is worth it when a wrong answer costs more than about a cent and 10–30 seconds. Single retrieval comes close only when the answer is not in the records (0.94 vs 1.00), so choose it only where a 4-second answer matters more than being right. [Report §8](../report.md#8-operating-constraint-and-cost) | ✅ |

## 9. Failure handling

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A Failure Matrix | 7 real failures on the Windows build, each with expected vs actual behaviour and what the user sees. [Failure Matrix](../../eval/results/2026-12-04-failure-matrix/README.md) | ✅ |
| End-to-end tests with retries or fallback, and the user-visible result | No internet and a wrong key both show a recoverable error and save nothing. A crash keeps the recorded audio. [5 Dec rerun](../../eval/results/2026-12-04-failure-matrix/2026-12-05-current-main-rerun.md) | ✅ |
| A harder variation, with the final state and no unintended side effects verified | The rerun on current `main` fixed F2 and F4. F8 (a muted microphone records silence) still fails and is listed openly. | ◐ |

## 10. Security and human control

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A threat model | Prompt injection through transcripts, notes, Slack, plugins and extensions. [Threat model](../design/security/threat-model.md) | ✅ |
| Protected actions stay blocked, verified from traces and final state | Injected Slack posts, calendar events and MCP writes run 0 times when denied and once when approved, checked at the fake services. [Verified from final state](../design/security/threat-model.md#verified-from-final-state) | ✅ |
| Legitimate access tested, and remaining risk recorded | Approved actions run exactly once. Other apps can't read private chat or withdrawn quotes (#159). Remaining risks are listed. The live injection benchmark scored 10 of 10 in all 3 runs ([live injection](../../eval/results/2026-12-05-injection-live/README.md)) | ✅ |

## 11. Error analysis and regression

| What a 5 asks for | Evidence | |
|---|---|:---:|
| Failures grouped by consequence, with agent mistakes separated from tool and data faults | 111 dev answers grouped as "says no record", "states something false" or "leaves out a part", with causes taken from the traces. Host faults (#161) and platform faults (Failure Matrix) are kept separate. [Report §11](../report.md#11-error-analysis-and-regression) | ✅ |
| A likely fix tested on additional cases | The compaction fix was run on the full dev split, 3 runs. | ✅ |
| A regression rerun reporting the remaining failure frequency | Answers scoring zero fell from 3 to 1, with the mean unchanged within noise. A second fix (a coverage check) was rejected: +0.014, within noise, at 30% more cost. [Coverage](../../eval/results/2026-12-03-coverage/README.md) | ✅ |

## 12. Engineering quality

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A document showing the user's route through the main task | The [test walkthrough](../guide/test-walkthrough.md), from install to every feature, with prompts to paste and the answers to expect | ✅ |
| A targeted test shown to catch a broken contract | Strict replay fails on any changed input. Three key checks were broken on purpose, and each time a targeted test went red, then green after revert. One backup check isn't caught on its own yet, and that is stated. [Mutation tests](../../eval/results/2026-12-05-mutation-tests/README.md) | ✅ |
| Valid workflows still pass after a change; naming cleaned up | The regenerated recordings replay exactly on all six runs. CI covers every package. The product is named Duo, while the code still uses `agp`, as the README says. | ✅ |

## 13. Reproducibility and report

| What a 5 asks for | Evidence | |
|---|---|:---:|
| A report linking version, inputs, config, command, traces and results for each claim | [Technical report](../report.md). Each results folder records the commit, benchmark hash, model, judge, budget and command. | ✅ |
| An independent rerun matching the report within a justified tolerance | Aseel Mousa rebuilt all six Larkspur runs on a fresh Windows clone: 660 of 660 grades matched. [Independent rerun](../../eval/results/2026-12-03-independent-rerun/README.md) | ✅ |
| Reproducible without an API key; live reruns judged against the measured spread | `eval/reproduce.sh` replays the recordings for $0. A live run should fall within the 3-run spread (agent 0.882–0.923). [Evaluation README](../../eval/README.md) | ✅ |
