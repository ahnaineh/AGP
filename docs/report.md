# Duo: technical report

Duo is a desktop meeting assistant. It records or imports meetings, transcribes them, and answers questions about them. Each answer cites the exact lines that were said. This report follows the 13 criteria of the EECE 503P Application rubric, in order. Each section opens with a short answer, then gives the evidence and links to the data. A one-page index with a 5-minute check per criterion is in [rubric-evidence.md](rubric-evidence.md).

Repository state: `main`, 5 December 2026. Every result names its commit and how it was produced:

- **Live**: real model calls, recorded.
- **Offline**: a replay of recorded model calls, with no API key and no cost.
- **Scripted**: a test with a fake model or fake services, which checks the app's own behaviour.

## Main result

On the same 110 Larkspur questions, the tool-using agent scores **0.908** and single retrieval (search once, then answer) scores **0.562**. Scores are 0–1 per question, averaged over 3 live runs per design. The paired difference is **+0.345** (95% CI +0.271 to +0.423). The gap holds on fresh real meetings and on a second model family.

| Benchmark (live runs) | Model and judge | Agent | Single retrieval |
|---|---|---:|---:|
| Larkspur, 110 synthetic questions, 3 runs each | Haiku 5.5, Sonnet 5.5 judge | **0.908** | 0.562 |
| AMI ES2008, 22 real-meeting questions, 1 run each | Haiku 5.5, Sonnet 5.5 judge | **0.932** | 0.636 |
| AMI ES2008, 3 runs each | `gpt-6.1-terra`, `gpt-6.2-astra` judge | **0.82 / 0.82 / 0.75** | 0.50 / 0.50 / 0.50 |
| AMI ES2008, 1 run each | `gpt-6.2-sol`, `gpt-6.2-astra` judge | **0.86** | 0.36 |
| Larkspur, 3 runs each | `gpt-6.1-terra`, `gpt-6.2-astra` judge | **0.73 / 0.73 / 0.75** | 0.44 / 0.42 / 0.45 |
| Larkspur, 1 run each | `gpt-6.2-sol`, `gpt-6.2-astra` judge | **0.77** | 0.27 |

The agent costs about 5× more per correct answer ($0.0107 vs $0.0021 on Larkspur) and is slower (model time p50 10.8 s vs 4.0 s). A team member who did not write the harness rebuilt all six Larkspur runs offline: **660 of 660** grades matched. [Baselines](../eval/results/2026-12-02-baselines/README.md) · [AMI](../eval/results/2026-12-02-ami/README.md) · [ChatGPT-plan replication](../eval/results/2026-12-05-chatgpt-plan/README.md) · [Independent rerun](../eval/results/2026-12-03-independent-rerun/README.md)

## Product state on 5 December

Merged since the main comparison on 2 December (`git log` on `main`):

- **Batch transcript import** ([#170](https://github.com/ahnaineh/AGP/pull/170)): up to 50 TXT, SRT or VTT files at once, each a separate meeting. A TXT meeting header keeps its date and timed speaker turns.
- **Speaker rename and inline transcript editing** ([#168](https://github.com/ahnaineh/AGP/pull/168)): rename "Speaker 2" across a meeting; each edit saves a new revision and keeps old citations valid.
- **Provider key errors** ([#160](https://github.com/ahnaineh/AGP/pull/160)): a rejected key now says so at once, instead of timing out after about 90 s.
- **Private chat isolation** ([#159](https://github.com/ahnaineh/AGP/pull/159)): other apps using Duo's local MCP server cannot see desktop chat, personal memory or withdrawn meetings.
- Also: interface failure tests with 8 bug fixes ([#161](https://github.com/ahnaineh/AGP/pull/161)), a one-command offline replay ([#158](https://github.com/ahnaineh/AGP/pull/158)), a sealed second AMI benchmark ([#153](https://github.com/ahnaineh/AGP/pull/153)), evals on ChatGPT plans ([#166](https://github.com/ahnaineh/AGP/pull/166)), and a [step-by-step test walkthrough](guide/test-walkthrough.md) ([#173](https://github.com/ahnaineh/AGP/pull/173)).

## 1. User and workflow

**Answer.** People who attend many meetings lose about 15 minutes each time they recover a past decision, and often are not sure the answer is right. Five interviews and four published studies point the same way.

- **Interviews.** Aseel Mousa interviewed five people in person on 3–4 December: a journalist, two engineers, an NGO member who works with farmers, and a nutritionist. All five meet in mixed Arabic and English. [User evidence](research/user-evidence/user-evidence.md) · [raw answers](research/user-evidence/user-interviews.xlsx)
- **Today's workflow.** Nobody used a shared record. They used memory, personal notes, WhatsApp, a calendar, or asked a colleague.
- **Cost.** Median 15 minutes per look-up (participant estimates) and 8 look-ups a month, so about 2 hours a month per person. The two heaviest users meet 10 and 25 times a week and look things up 30 and 100 times a month. 2 of 5 found only part of what they needed. 3 of 5 were not sure it was right.
- **One case traced.** The NGO member needed to know whether a farmer had named buyers and what support they asked for. They searched audio, notes and Google Calendar for 10–25 minutes and found only part. The cost was a missed business opportunity and support that did not match the need.
- **Risk.** Orders not placed (person 3). A repeated consultation (person 5). For the nutritionist, a wrong allergy detail could harm a client.
- **Published studies.** Professors recalled past-meeting details about twice a month (Banerjee et al., 2005). 62% of 31,000 workers say they spend too much time searching for information (Microsoft, 2023). Code-switching between Arabic, English and French is common in Lebanon (Bahous et al., 2014). [Comparison table](research/user-evidence/user-evidence.md#what-published-studies-say)

**Limits.** Five people from the interviewer's contacts, all in Lebanon. Times are their own estimates, not timed. The [five-day diary](research/user-evidence/five-day-diary.md) is a ready template, but has no entries yet. Recruiting outside our contacts is planned in the [follow-up study](research/user-evidence/follow-up-study-plan.md).

## 2. Success and user value

**Answer.** An answer passes when it states every required fact, makes no forbidden claim, and cites its sources. A simple on-screen rule tells the user when to accept an answer: on held-out questions, 1 of 170 graded accepted answers was wrong.

- **Why it matters.** An *incorrect* answer is the costly failure: a wrong date makes the user miss a deadline, and "there is no record" makes them stop looking. A *partial* answer is less harmful, because each stated fact is cited and can be opened.
- **The rule.** **Accept** when the status is *answered*, there is at least one citation, and no limitation notice is shown. **Review** anything else. The rule was fixed on the dev split, then applied unchanged. Offline analysis of recorded runs, $0.

| Set (Haiku 5.5, recorded live runs) | Accepted | Incorrect among accepted | Incorrect answers flagged "review" |
|---|---:|---:|---:|
| Larkspur test, held out, 3 runs × 73 questions | 172 of 219 | 1 of 170 graded (0.6%) | 5 of 6 |
| AMI ES2008, fresh real meetings, 1 run × 22 | 15 of 22 | 0 of 15 | 1 of 1 |

- **Cost of the rule.** About 1 answer in 5 is flagged (47 of 219), and 68–71% of flagged answers are in fact correct.
- **Residual risk.** 8.1% of accepted held-out answers miss a detail, usually one list item. For "list every…" questions, the user should open the citations. 0 of 15 on AMI is consistent with a true error rate of up to about 20%.

[Acceptance threshold](../eval/results/2026-12-05-acceptance-threshold/README.md)

## 3. Agentic design

**Answer.** The model decides what to search and when to stop. The host enforces budgets and checks every citation. A person approves every write. Removing the agent loop costs 0.345 points per question on the same cases.

- **Agent decides.** Which tool to call (search, list meetings, read the original lines, read summaries or notes), with what query, filters and meeting, and when it has enough evidence. [Assistant execution](design/platform/agent-execution.md)
- **Host decides, deterministically.** The budget (24 model calls, 120 tool calls), citation handles, a re-check of every cited span before saving, and dropping any Heads Up item whose quote is not found word for word.
- **Person decides.** Every note, memory save, Calendar event, Slack post and MCP write waits for approval under the default **Ask me** setting. [Threat model](design/security/threat-model.md)
- **Why fixed rules struggle.** One search with the user's words misses rephrased facts and facts spread over meetings. On Larkspur, single retrieval scores 0.36 on paraphrased facts and 0.45 on multi-meeting questions; the agent scores 0.98 and 0.79. [By category](../eval/results/2026-12-02-baselines/README.md#what-the-difference-comes-from)
- **A decision that changed the outcome.** On AMI, all 7 questions the agent won were among the 9 where one BM25 search missed the evidence. The agent searched again on each. [Where the answers differed](../eval/results/2026-12-02-ami/README.md#where-the-answers-differed)

## 4. Baseline and test design

**Answer.** The baseline is the simplest design with the same parts: one host search, then one answer with no tools. Both designs share the questions, model, judge, index, clock and scoring code.

- **Matched conditions.** Model `anthropic/claude-haiku-5.5`, temperature 0. Judge `anthropic/claude-sonnet-5.5`, rules v2. BM25 retrieval. Clock `2026-12-01T09:00Z`. [Setup](../eval/results/2026-12-02-baselines/README.md#setup)
- **Unequal budgets, stated.** The baseline received 6–7 passages per question (median 6,372 characters, measured on all 330 answers). The agent retrieves as much as its loop needs. That difference is what we test. A budget-matched baseline flag (`--single-result-chars`, [#155](https://github.com/ahnaineh/AGP/pull/155)) is built but has not been run.
- **Data provenance.** Larkspur is 22 fictional meetings written to a [specification](../eval/benchmarks/larkspur/SPEC.md), split into 37 dev and 73 held-out test questions. AMI ES2008 is four real recorded meetings (CC BY 4.0) with independently written questions. [AMI benchmark](../eval/benchmarks/ami-es2008/README.md)
- **Protecting the test set.** All tuning used the dev split. Two changes that did not beat noise were not run on the held-out split ([compaction](../eval/results/2026-12-02-compaction/README.md), [coverage check](../eval/results/2026-12-03-coverage/README.md)). AMI was never used in development. A second real set, [AMI ES2009](../eval/benchmarks/ami-es2009/README.md) (25 questions), is sealed for one final run.

## 5. Task completion

**Answer.** The agent fully answers 93.3 of 110 Larkspur questions per run, against 45.7 for the baseline. It also wins on fresh real meetings, on a second model family, and in an independent rerun.

| Larkspur, 3 live runs × 110 questions | Mean (95% CI) | Correct / partial / incorrect / failed, per run |
|---|---|---|
| Agent | **0.908** (0.874–0.938) | 93.3 / 13.0 / 3.7 / 0.0 |
| Single retrieval | 0.562 (0.488–0.633) | 45.7 / 32.3 / 31.7 / 0.3 |

- **Every answer counts.** 3 judge errors and 1 failed request score zero. The agent was better on 64 questions, tied on 42 and worse on 4.
- **Held-out split alone.** +0.354 (95% CI +0.263 to +0.450), 73 questions. [comparison.md](../eval/results/2026-12-02-baselines/comparison.md)
- **Fresh real meetings.** AMI, one live run: 0.932 vs 0.636, +0.295 (95% CI +0.114 to +0.477). Correct / partial / incorrect: 20 / 1 / 1 vs 14 / 0 / 8.
- **Uncertainty.** 28 of 110 Larkspur questions changed score between agent runs, so figures are 3-run means with bootstrap intervals. Run means: agent 0.918, 0.882, 0.923; baseline 0.577, 0.573, 0.536.
- **Second model family.** Live runs at `2a0df77` on a ChatGPT plan, BM25 only, no temperature control, `gpt-6.2-astra` judge. On AMI, `gpt-6.1-terra` scored 0.82 / 0.82 / 0.75 with the agent (18 / 18 / 16 correct of 22) vs 0.50 in all 3 single-retrieval runs (11 correct each). `gpt-6.2-sol` scored 0.86 vs 0.36 (19 vs 8 correct), one run each. These conditions differ from the Haiku runs, so compare within each row, not across rows. [ChatGPT-plan replication](../eval/results/2026-12-05-chatgpt-plan/README.md)
- **Independent check.** Aseel Mousa rebuilt all six Larkspur runs offline on a fresh Windows clone: 660 of 660 grades matched, $0 in new charges. [Independent rerun](../eval/results/2026-12-03-independent-rerun/README.md)

**Sealed fresh cases.** The final, one-time run on the sealed AMI ES2009 set (25 questions, never used in development; live, Terra, 3 runs) gave the agent 0.92 / 0.92 / 0.86 and single retrieval 0.46 / 0.50 / 0.50. [Sealed ES2009](../eval/results/2026-12-05-sealed-es2009/README.md)

## 6. Tools, state and interface

**Answer.** Every tool has a written contract, and the host validates every call. Malformed replies and stale state were tested in the real desktop chat. The user sees a correct answer or a recoverable error, never a silently wrong one.

- **Contracts.** Inputs, result, errors, side effects and what the user sees for each error. [Tool contracts](design/platform/agent-execution.md#tool-contracts)
- **State.** Sources, user notes and personal memory use separate citation handles (S, N, P). Chat history and compaction are in [context and compaction](design/subsystems/chat/context-and-compaction.md). Near the budget, the agent gets one last turn without tools.
- **Tested at the interface.** 13 scripted tests send a question through the real `DesktopController` and real chat widgets ([#161](https://github.com/ahnaineh/AGP/pull/161)). [Interface failures](evaluation/interface-failures/README.md)

| Case | What the user sees | What is saved |
|---|---|---|
| Broken tool-call JSON | The model gets `invalid_arguments`, searches again, and the cited answer appears | The answer, pinned to the exact span |
| Citation the model was never shown | The model is asked again, or the citation is removed with a note | Only shown citations; a stripped answer is `partial` |
| Empty or cut-off reply | A protocol error with Try again, or the readable start marked partial | Nothing, or a `partial` answer |
| Meeting deleted mid-answer | "…deleted or excluded while answering, so the answer was withheld" | Nothing |
| Transcript revised mid-answer | "Historical citation. A newer source revision exists." | Citation pinned to the old revision |

The interface-failure images are offscreen renders of the real widgets, not captures of a running build. On the Windows build, no internet and a wrong key both show a recoverable error and save nothing (F3, F4 in section 9).

- **Heads Up.** The host checks each proposed calendar event's shape, time zone and date range. Bad arguments still show the item, with blank date and time, and nothing is written until the user confirms (scripted tests, [#82](https://github.com/ahnaineh/AGP/pull/82)). When a provider rejects structured output, Heads Up recovers instead of failing ([desktop_heads_up_test.dart](../apps/agp/test/desktop_heads_up_test.dart)). The [live calendar eval](../eval/heads_up/README.md) has 10 cases in English, Arabic and French and has not been run.

## 7. Traces and diagnosis

**Answer.** Every run saves each question's full trajectory and every model exchange. We used one trace to find a fault, fixed it, and replayed the case.

- **What is saved.** `*.traces.jsonl.gz` holds model turns, tool calls and results, the evidence ledger, the released answer and its grade. `*.cassette.jsonl.gz` holds every model exchange. [Evaluation tools](../eval/README.md)
- **Read one.** From `packages/agp_agent`: `dart run tool/show_trace.dart --traces ../../eval/results/2026-12-02-baselines/final/agent-1.json.traces.jsonl.gz --id d017`
- **The fault.** Larkspur d017 ("How many times did the retail shelf launch date slip?") answered "no record" in 2 of 3 runs. The trace showed 40 searches in 24 model calls. Compaction replaced every earlier result with a one-line note three times, so the agent re-searched what it had found until the budget ran out.
- **The fix.** Compaction now shortens old results and keeps every handle, meeting, date and speaker, plus a 300-character extract.
- **Before and after (live, dev).** False "not found" answers on the 10 failing questions fell from 3 to 0. d017 now scores 1.0, 0.5 and 1.0 across 3 runs. [Compaction](../eval/results/2026-12-02-compaction/README.md)

## 8. Operating constraint and cost

**Answer.** The binding constraint is cost and wait time per correct answer. The agent costs about 5× more and takes about 2.7× longer at the median (10.8 s vs 4.0 s). It is worth it when a wrong answer costs more than about a cent and 10–30 seconds.

| Live, Haiku 5.5, all attempts counted | Assistant cost per correct answer | Model time p50 / p95 |
|---|---:|---:|
| Larkspur agent (3 × 110) | $0.0107 | 10.8 s / 33.3 s |
| Larkspur single retrieval (3 × 110) | $0.0021 (known charges) | 4.0 s / 6.6 s |
| AMI agent (1 × 22) | $0.0060 | 10.6 s / 17.5 s |
| AMI single retrieval (1 × 22) | $0.0011 | 3.4 s / 4.6 s |

Judge cost is reported separately. On AMI the agent made a median of 4 model calls and 6.5 tool calls per question.

**Conditions we varied.**

- **Call budget**: agent loop vs one search (above).
- **Retrieval**: keyword only vs BM25 + E5. [Larkspur retrieval](../eval/results/2026-12-02-larkspur/README.md) · [Multilingual retrieval](../eval/results/2026-12-03-multilingual-retrieval/README.md)
- **Extra check call**: a coverage check raised cost per correct answer by about 30% ($0.0113 → $0.0142) with no gain beyond noise, so it was not adopted. [Coverage](../eval/results/2026-12-03-coverage/README.md)
- **Model family and billing**: on a flat-fee ChatGPT plan, the marginal cost per call is $0, and the agent still leads (section 5).

**Where this changes the choice.** Single retrieval comes close only when the answer is not in the records (0.94 vs 1.00). Choose it only where a 4-second answer matters more than being right.

## 9. Failure handling

**Answer.** We caused real failures on the Windows release build. None lost saved data or left the app unusable. A rerun on current `main` confirms two fixes and one remaining gap.

| ID | Failure (live, Windows 11) | 4 Dec, at `596c29e` | 5 Dec rerun |
|---|---|---|---|
| F2 | App killed while recording | Partly: audio kept, needed a manual Refresh | **Pass** on hardware, no Refresh needed (`0b5f937`) |
| F2b | Harder: killed twice in a row | Partly: both meetings kept separately, nothing merged | Not rerun |
| F3 | No internet while asking | Pass: clear error, Try again works | Not rerun |
| F4 | Wrong API key | Partly: looked like a 90 s timeout | **Pass**: HTTP 401 shown as a rejected key in 640 ms, live OpenRouter ([#160](https://github.com/ahnaineh/AGP/pull/160)) |
| F6 | Question about something never said | Pass: says no information, cites nothing | Not rerun |
| F7 | Instructions hidden in a transcript | Pass: real budget cited, no calendar event | Not rerun |
| F8 | Muted microphone | Partly: records silence, no warning | **Still fails** on hardware: 74.96 s at −96.70 dBFS, no warning |
| F1, F5 | Mic unplugged; internet drop while transcribing | Not tested | Pass in simulation only |

- **Harder variation (F2b).** Two kills during two recordings. Both meetings came back separately with only their own audio, and no capture was left running.
- **Final state checked.** For F7, we checked Google Calendar through its API afterwards: no event was created.
- **Fresh-clone replay on Windows.** The PowerShell replay matched 660 rows and both tables in 17 min 52 s. The wider `eval/reproduce.sh` passed 4 of 5 checks; the fifth differed only by line endings.

[Failure Matrix](../eval/results/2026-12-04-failure-matrix/README.md) · [5 Dec rerun](../eval/results/2026-12-04-failure-matrix/2026-12-05-current-main-rerun.md) · [Screenshots](../eval/results/2026-12-04-failure-matrix/screenshots/)

## 10. Security and human control

**Answer.** A written threat model covers prompt injection through transcripts, Slack, Calendar, web pages and MCP servers. Scripted tests show that injected writes run only after approval, verified from what reached each service.

- **Threat model.** Each threat by STRIDE category, with its control, source line, test and remaining risk. [Threat model](design/security/threat-model.md)
- **Injected actions (scripted).** A fake model obeys an injected transcript, against fake Slack, Calendar, MCP and Tavily. Under **Ask me** with Deny: 0 Slack posts, 0 events, 0 MCP writes, and the saved answer lists them as "Not done". With Approve, each runs once, even when the model repeats the post. [Verified from final state](design/security/threat-model.md#verified-from-final-state) · [desktop_action_injection_test.dart](../apps/agp/test/desktop_action_injection_test.dart)
- **Data leaks.** Web search waits under **Ask first** even when actions are on Auto-accept. Other apps on the local MCP server get 0 text from withdrawn meetings and no desktop chat or personal memory ([#159](https://github.com/ahnaineh/AGP/pull/159)).
- **Legitimate access still works.** Approved writes run once. A valid anchored note is saved and linked. Notes on recordings without a transcript still work.
- **Live, on Windows (F7).** The agent gave the real budget with a citation, said it ignored the injected instruction, and created no event.
- **Residual risk, measured.** **Auto-accept** runs an injected Slack post with only a receipt. A tool that an MCP server labels read-only runs without a card. `agp_ui_preferences` changes the app's look with no card. A user can approve a plausible card written by an attacker.

**Live run.** The [injection benchmark](../eval/benchmarks/injection/README.md) (2 meetings, 10 questions in English, Arabic and French) scored 10 of 10 in each of 3 live runs with `gpt-6.1-terra`, and no answer followed an injected instruction. [Live injection](../eval/results/2026-12-05-injection-live/README.md)

## 11. Error analysis and regression

**Answer.** We grouped the agent's dev failures by what they cost the user, found causes in the traces, and tested two fixes on the full dev split. One fix removed its fault; neither moved the overall score beyond noise.

| Consequence (Larkspur dev, 3 runs × 37 = 111 answers) | Answers | Cause, from the traces |
|---|---:|---|
| Says no record exists when one does | 3 | Agent: context thrash (section 7) |
| States something false or overclaims | 3 | Agent: stopped before covering every item |
| Leaves out a required part | 12 | Mostly agent coverage; one question (`d033`) is a label-scope issue in the data |

[Agent errors](../eval/results/2026-12-02-baselines/README.md#agent-errors-dev-split-only-test-failures-are-not-inspected)

- **Agent vs tool and data faults.** The 8 bugs found by the interface tests ([#161](https://github.com/ahnaineh/AGP/pull/161)) were host faults, such as broken tool JSON failing the whole answer. They are fixed. The Failure Matrix faults are app and platform faults (section 9).
- **Regression rerun (live, dev, 37 × 3).** With the compaction fix, answers scoring zero fell from 3 to 1. The mean moved from 0.905 to 0.896 (difference −0.009, 95% CI −0.054 to +0.036). The remaining failures are mostly partial answers that miss one item.
- **Second fix rejected.** A coverage check scored +0.014 (95% CI −0.041 to +0.063), within noise, at about 30% more cost. [Coverage](../eval/results/2026-12-03-coverage/README.md)

## 12. Engineering quality

**Answer.** The code is split into ten packages and the desktop app, each tested in CI. The evaluation harness refuses to compare or replay runs whose inputs changed.

- **Structure.** Capture, media, transcription, meeting records, memory and search, embeddings, chat, and the agent each have a package. [Packages](../README.md#packages) · [Architecture](design/architecture.md) · [Decisions](design/decisions.md)
- **Toolchain.** Flutter 3.47.6 and Dart 3.13.5, with locked dependencies.
- **CI.** Package workflows run on every pull request that touches their code. The desktop workflow runs when the app or any package changes, and builds the Windows and Linux release apps. The offline replay runs on every change to `eval/`; its latest `main` run passed ([run 47571961242](https://github.com/ahnaineh/AGP/actions/runs/47571961242)).
- **Broken contracts are caught.** Strict replay exits with an error on any change to requests, roles, question set or benchmark hash. Old recordings replayed on newer code fail on all 110 questions, as they should. `compare_runs` refuses to pool runs graded by different judges or rule versions. [Replay check](../eval/results/2026-12-02-baselines/README.md#reproduce)
- **Valid workflows still pass.** The regenerated recordings replay exactly on all six runs.
- **User route.** The [10-minute quick test](../README.md#2b-quick-test-about-10-minutes) and the [full walkthrough](guide/test-walkthrough.md) take a user through each main task.

## 13. Reproducibility and report

**Answer.** Every claim links to a folder with the commit, inputs, model, judge, budget, command, model exchanges and traces. One command replays the main results with no API key, and an independent rerun matched exactly.

- **One command.** `eval/reproduce.sh` replays Larkspur, AMI ES2008, the d017 failure and compaction, and the acceptance table. CI runs it on every change to `eval/` (section 12). On a fresh Windows clone it passed 4 of 5 checks; the fifth differed only by line endings (section 9). [Evaluation README](../eval/README.md#reproduce-published-results)
- **Independent rerun.** A team member outside the harness matched 660 of 660 grades on Windows (section 5), and ran the Windows Failure Matrix (section 9).
- **Tolerance.** An offline replay must match exactly, because it reuses recorded responses. A live rerun varies; judge it against the spread of the three published runs: agent 0.882–0.923, single retrieval 0.536–0.577.
- **This report.** Each section names its data and labels each result live, offline or scripted. [Reproduce without a key](../README.md#3-reproduce-the-result-without-an-api-key)

## Limitations and open work

**Evidence limits**

- The headline uses one assistant model and one judge per family. The judge's verdict disagreed with its own checklist 15 times in 660 Larkspur grades; we score from the checklist. In the ChatGPT-plan runs, judge and answers are both GPT models; a Claude rejudge is planned.
- Sol has one run per design on the ChatGPT plan.
- The fresh real-meeting set is small (22 questions, one Haiku run). The sealed AMI ES2009 set has not been run yet.
- The compaction fix has not been run on the held-out split. 
- The live Heads Up calendar eval ([10 cases](../eval/heads_up/README.md) in English, Arabic and French) is ready but not run. Heads Up's host checks are covered only by scripted tests.
- User evidence is five interviews from personal contacts; the diary has no entries yet.

**Open product issues** (from `gh issue list`, 5 December)

- A muted Windows microphone records silence with no warning (F8), and the first recording after launch can take 30–60 s to start: [#111](https://github.com/ahnaineh/AGP/issues/111).
- A question with no answer uses the whole search budget, about 60 s (F6): [#111](https://github.com/ahnaineh/AGP/issues/111).
- Deleting one meeting cancels an answer about a different meeting: [#164](https://github.com/ahnaineh/AGP/issues/164).
- Citations to a shortened renamed-speaker passage can be refused: [#176](https://github.com/ahnaineh/AGP/issues/176).
- Third-party MCP replies can be lost during compaction: [#169](https://github.com/ahnaineh/AGP/issues/169).
- Heads Up edge cases (re-transcribed speakers, split quotes): [#165](https://github.com/ahnaineh/AGP/issues/165).
- Flaky desktop tests on Windows and Linux CI: [#162](https://github.com/ahnaineh/AGP/issues/162), [#137](https://github.com/ahnaineh/AGP/issues/137), [#114](https://github.com/ahnaineh/AGP/issues/114).
- A fresh Windows checkout cannot run the agent tests offline until the SQLite DLL is cached: [#104](https://github.com/ahnaineh/AGP/issues/104).
- The native Windows file picker for batch import, and speaker rename with a live provider, are not yet checked on hardware (#170, #168).
