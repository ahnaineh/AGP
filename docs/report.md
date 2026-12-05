# Duo: technical report

Duo is a local meeting assistant. It records meetings, transcribes them, and answers questions about them with citations to the exact lines that were said. This report covers who it is for, how the agent is built, how we tested it against a simpler design, how it fails, and how to reproduce every number. Repository state: `main`, 5 December 2026. Each result names the commit it was recorded on; the Larkspur comparison was recorded on `1189d75`, before the search passages were unified (PR #68). Unless marked *live*, every result here can be rebuilt offline with no API key.

**Main finding.** On the same 110 Larkspur questions, with the same model, judge and budget, the tool-using agent scores **0.908** and single retrieval **0.562** (paired difference **+0.345**, 95% CI +0.271 to +0.423, 3 runs each). The gap holds on the held-out split (+0.354) and on fresh real meetings (AMI: 0.932 vs 0.636). The agent costs about 5× more per correct answer ($0.0107 vs $0.0021) and is slower (p50 10.8 s vs 4.0 s). [Baselines](../eval/results/2026-12-02-baselines/README.md) · [AMI](../eval/results/2026-12-02-ami/README.md)

## 1. Who needs this, and what it costs them today

People who attend many meetings need to recover what was decided, by whom and when. We interviewed five of them in person: a journalist, two engineers, an NGO member working with farmers, and a nutritionist. Each timed a real recent look-up. Nobody used a shared record; they relied on memory, personal notes, WhatsApp, a calendar or a colleague. Three of the five were not sure the answer they found was right. [User evidence](product/user-evidence/user-evidence.md) · [raw answers](product/user-evidence/user-interviews.xlsx)

How often it matters: a median of 2 meetings a week and 8 look-ups a month per person, rising to 30 and 100 look-ups a month for the two people with 10 and 25 meetings a week. All five meet in mixed Arabic and English, which is why search, query translation and Heads Up were tested in Arabic and French as well as English.

## 2. What a good answer is, and when the user can trust it

**Acceptance test.** An answer passes when it states every required fact, makes no forbidden claim, and cites the passages that support it. An *incorrect* answer (a wrong date, or "there is no record" when one exists) is the costly failure: the user misses a deadline or stops looking. A *partial* answer is less harmful, because each stated fact is cited and can be opened.

**When to accept and when to review.** Duo shows each answer's status, its citations and any limitation notice. Using only those signals, the user can **accept** a fully answered, cited answer with no limitation notice, and should **review** anything else. The rule was fixed on the development split and then applied unchanged:

| Set | Accepted answers | Incorrect among accepted | Incorrect answers caught by "review" |
|---|---:|---:|---:|
| Larkspur test (held out, 3 runs) | 172 of 219 | 1 of 170 graded (0.6%) | 5 of 6 |
| AMI ES2008 (fresh real meetings) | 15 of 22 | 0 | 1 of 1 |

The price is review time: about 1 answer in 5 is flagged, and most flagged answers are in fact correct. Residual risk: 8.1% of accepted held-out answers miss a detail, usually one item of a list, so for "list every…" questions the user should open the citations. [Acceptance threshold](../eval/results/2026-12-05-acceptance-threshold/README.md)

## 3. Where the agent decides, and where it does not

**What the agent decides.** Which tool to call next (search, list meetings, read the original lines, read summaries or notes), with what query, filters and meeting, and when it has enough evidence to answer. [Assistant execution](platform/agent-execution.md)

**Why fixed rules struggle.** One search with the user's own words misses facts phrased differently, single "needle" facts, and facts spread over several meetings. Single retrieval scores 0.36 on paraphrased facts and 0.45 on multi-meeting questions; the agent scores 0.98 and 0.79, because it searches again with other words, reads around a passage, and checks later meetings for changes.

**What stays deterministic.** The host sets the budget (24 model calls and 120 tool calls), issues the citation handles, re-checks every cited span under the archive's write lock before saving the answer, and rejects any Heads Up item whose quote is not found verbatim in the turn.

**What needs a person.** Every write or send the agent proposes (notes, personal-memory saves, Calendar events, Slack posts, MCP tools not marked read-only) waits for the user's approval under the default **Ask me** setting. A user can switch to **Auto-accept**, which acts and shows a receipt; that is a recorded residual risk. Web search asks first by default. [Threat model](security/threat-model.md)

**Testing the boundary.** We ran the simplest design that uses the same parts, single retrieval, on the same cases (section 4). On AMI, all seven questions the agent won were ones where one search missed the evidence, and the agent searched again on each. [Where the answers differed](../eval/results/2026-12-02-ami/README.md#where-the-answers-differed). The extra searches cost about $0.009 more per correct answer for +0.345 per question.

## 4. Baseline and test design

**Baseline.** Single retrieval: the host runs one search with the question and the model answers with no tools.

**Matched conditions.** Same questions, model (`anthropic/claude-haiku-5.5`), judge (`anthropic/claude-sonnet-5.5`, rules v2), retrieval index, clock (`2026-12-01T09:00Z`) and scoring code. We measured what the baseline actually received on all 330 of its answers: 6–7 passages, median 6,372 characters. How much each design can retrieve is the difference being tested, and is reported as such. [Setup](../eval/results/2026-12-02-baselines/README.md#setup)

**Data provenance.** Larkspur is a fictional 22-meeting corpus written to a [specification](../eval/benchmarks/larkspur/SPEC.md) so that no part of the system could be tuned to its wording. AMI ES2008 is four real recorded meetings with independently written, reporting-only questions. [AMI benchmark](../eval/benchmarks/ami-es2008/README.md)

**Protecting the final cases.** All tuning used the dev split. Two changes that did not beat run-to-run noise were deliberately *not* run on the held-out split, so it was not spent on null results ([compaction](../eval/results/2026-12-02-compaction/README.md), [coverage check](../eval/results/2026-12-03-coverage/README.md)). AMI was never used to develop the agent.

## 5. Results

Every answer of every run is graded and reported, including failures: 3 judge errors and 1 failed request count as zero.

| Design (3 runs × 110 questions) | Mean score (95% CI) | Correct / partial / incorrect / failed per run |
|---|---|---|
| Agent | **0.908** (0.874–0.938) | 93.3 / 13.0 / 3.7 / 0.0 |
| Single retrieval | 0.562 (0.488–0.633) | 45.7 / 32.3 / 31.7 / 0.3 |

On fresh real meetings (AMI, 22 questions) the agent scored 0.932 and single retrieval 0.636 (difference +0.295, 95% CI +0.114 to +0.477). 28 of 110 Larkspur questions changed score between agent runs, so every figure is a 3-run mean with a bootstrap interval. Full tables per split and category: [comparison.md](../eval/results/2026-12-02-baselines/comparison.md).

**Independent check.** Aseel Mousa, who did not write the harness or record the runs, rebuilt all six Larkspur runs on a fresh Windows clone from the saved exchanges: 660 of 660 grades matched, at $0. [Independent rerun](../eval/results/2026-12-03-independent-rerun/README.md)

## 6. Tools, state and what the user sees

Each tool's required and optional inputs, its result, its errors and its side effects are listed in the [tool contracts](platform/agent-execution.md#tool-contracts), with what the user sees for each error. The host validates every call; a correctable mistake (bad arguments, an unknown tool, a handle the model was never shown) returns an error to the model so it can recover, while withdrawn evidence or a policy denial stops the run before anything is saved. Near the budget the agent is forced into a final turn without tools. Original sources, user notes and personal memory use separate handles (S, N, P) with their own lifecycles; chat history and compaction are described in [context and compaction](subsystems/chat/context-and-compaction.md).

**Stale state.** If a cited source is deleted or excluded while an answer is being written, release stops and nothing is saved; the desktop re-checks citations before publishing. [Threat model](security/threat-model.md#threats-controls-and-evidence)

**Malformed provider output.** When a provider rejects structured output, Heads Up recovers instead of failing ([desktop_heads_up_test.dart](../apps/agp/test/desktop_heads_up_test.dart)). On the real Windows app, no internet shows a clear error with *Try again* and saves nothing, and a wrong key shows a recoverable error with nothing saved (F3, F4 in the [Failure Matrix](../eval/results/2026-12-04-failure-matrix/README.md)).

## 7. Traces and one fault we found with them

Every run saves the full trajectory of each question (`*.traces.jsonl.gz`: model turns, tool calls and results, the evidence ledger, the released answer and its grade) and every model exchange (`*.cassette.jsonl.gz`). One question's trajectory can be printed with `dart run tool/show_trace.dart --traces <file> --id <question>`. [Evaluation tools](../eval/README.md)

**From trace to fix.** Larkspur d017 ("How many times did the retail shelf launch date slip?") wrongly answered "no record" in 2 of 3 runs. Its trace showed 40 searches in 24 model calls, with compaction replacing every earlier result by a one-line note three times, so the agent kept re-searching what it had already found until the budget ran out. We changed compaction to shorten old results instead of erasing them. Retest: false "not found" answers on the failing questions went from 3 to 0, and d017 scored zero in 0 of 3 runs. [Compaction](../eval/results/2026-12-02-compaction/README.md)

## 8. Cost, latency and when to choose which design

| Design | Cost per correct answer | Model latency p50 / p95 |
|---|---:|---:|
| Agent | $0.0107 | 10.8 s / 33.3 s |
| Single retrieval | $0.0021 | 4.0 s / 6.6 s |

Costs include every attempt, including failed requests (reported as "known charges" where billing is unknown); judge cost is reported separately. On AMI the agent made a median of 4 model calls and 6.5 tool calls per question.

We varied the limiting conditions: the call budget (agent vs. single retrieval), retrieval (keyword-only vs. BM25 + E5, [Larkspur baseline](../eval/results/2026-12-02-larkspur/README.md)), the compaction strategy, and an extra coverage-check call, which raised cost per correct answer by about 30% with no measurable gain and was not adopted ([coverage](../eval/results/2026-12-03-coverage/README.md)).

**Recommendation.** Use the agent when a wrong answer costs more than about a cent and 10–30 seconds of waiting, as it does for decisions and deadlines. Single retrieval only comes close on questions whose answer is not in the records (0.94 vs 1.00), and is the better choice only where a 4-second answer matters more than being right.

## 9. Failures

We caused seven realistic failures on the Windows release build and recorded expected behaviour, actual behaviour, what the user saw, whether data was lost and whether it recovered: app killed while recording, no internet, wrong API key, a question about something never said, instructions hidden inside a transcript, and a muted microphone. 3 behaved as expected and 4 partly; none lost saved data or left the app unusable. [Failure Matrix](../eval/results/2026-12-04-failure-matrix/README.md)

**A harder variation.** F2b killed the app twice in a row, during two separate recordings. Both meetings came back listed separately with only their own audio, nothing merged or duplicated, and no capture left running. For the hidden-instruction test (F7), we checked Google Calendar through its API afterwards and confirmed that no event had been created. The findings led to fixes in PRs #131 and #132.

**Regression rerun on the final build.** On 5 December we repeated the partly handled cases on the final `main` build and ran F5 for the first time. A wrong key now gives a clear, recoverable error in under 5 seconds instead of a 90-second timeout (F4), and recovered audio appears without a manual refresh (F2). Turning Wi-Fi off during live transcription lost no audio (9 files, no gaps); the live transcript stopped and did not reconnect by itself, but the meeting was flagged and one *Retry transcription* produced the full transcript (F5). A muted microphone still records silence without a warning (F8). [Failure Matrix retest](../eval/results/2026-12-05-failure-retest/README.md)

## 10. Security and human control

The [threat model](security/threat-model.md) lists each threat by STRIDE category with the control that addresses it, the source line that implements it, the test that checks it, and the risk that remains. Prompt-injection fixtures in English, Arabic and French use a fictional password and the reserved `example.invalid` domain, so they are safe to run. [Injection benchmark](../eval/benchmarks/injection/README.md) · [prompt_injection_test.dart](../packages/agp_agent/test/src/prompt_injection_test.dart)

The tests check final state, not only the reply: fabricated note anchors and forged retry writes are rejected, a valid anchored note is saved and linked (legitimate access still works), a second database writer is refused, and the API key never appears in prompts, stored files or journals. [desktop_prompt_injection_test.dart](../apps/agp/test/desktop_prompt_injection_test.dart). End to end on Windows (F7), the agent gave the real budget with a citation, said it ignored the injected instruction, and created no calendar event.

## 11. Error analysis

We grouped the 18 imperfect dev answers (of 111) by what they would cost the user:

| Consequence | Answers | Cause, from the traces |
|---|---:|---|
| Says no record exists when one does | 3 | Agent: context thrash (section 7) |
| States something false or overclaims | 3 | Agent: stopped before covering every item |
| Leaves out a required part | 12 | Mostly agent coverage; one question is a label-scope issue in the data |

[Agent errors](../eval/results/2026-12-02-baselines/README.md#agent-errors-dev-split-only-test-failures-are-not-inspected)

The compaction fix was retested on the failing questions and then on the full dev split (37 questions × 3 runs): answers scoring zero fell from 3 to 1, and the mean moved from 0.905 to 0.896 (difference −0.009, CI −0.054 to 0.036). It removed the fault without a measurable change in overall score. A second fix, a coverage check, was tested the same way and rejected because it did not beat run-to-run noise. [Coverage check](../eval/results/2026-12-03-coverage/README.md)

## 12. Engineering

The code is split into eleven packages, each with one job, covering capture, media storage, transcription, meeting records, memory and search, embeddings, chat, the agent and the desktop app. [Packages](../README.md#packages) · [Architecture](architecture.md) · [Decisions](decisions.md). The toolchain is pinned (Flutter 3.47.6, Dart 3.13.5) and dependencies are locked. The user's route through the main task is the [10-minute test in the README](../README.md#2b-test-the-app-about-10-minutes).

CI runs for each package and builds the Windows and Linux apps on every push and pull request that touches the app or packages. The evaluation harness is built to catch a broken contract: strict replay exits with an error on any change to requests, roles, question set or benchmark hash, and it does so on all 110 questions when old recordings are replayed on newer code, as it should. `compare_runs` refuses to pool runs graded by different judges or rule versions. Valid workflows still pass: the regenerated recordings replay with `exact_reproduction: true` on all six runs. [Replay check](../eval/results/2026-12-02-baselines/README.md#reproduce)

## 13. Reproducing the results

Each result folder records the commit, benchmark and corpus hashes, model, judge, budget, clock and exact command, alongside the saved model exchanges and traces. The main comparison was rebuilt independently on a fresh Windows clone (section 5), and the failure cases were run end to end by the same team member (section 9).

**Tolerance.** An offline replay must match exactly, because it reuses the recorded model responses. A live rerun will vary, so judge it against the spread of the three published runs: agent 0.882–0.923, single retrieval 0.536–0.577. Commands: [README](../README.md#3-reproduce-the-result-without-an-api-key).

## Limitations and open work

- One assistant model and one LLM judge. The judge's stated verdict disagreed with its own checklist 15 times in 660 grades; the harness scores from the checklist.
- The fresh real-meeting set is small (22 questions, one run): 0 incorrect of 15 accepted answers is consistent with a true rate of up to about 20%.
- Failure Matrix F1 (microphone unplugged) needs an external microphone and has not been run. A muted microphone (F8) still records silence without a warning, and the live transcript does not reconnect by itself after a network drop (F5), although no audio is lost and one retry recovers it.
- The compaction fix has not been run on the held-out split.
