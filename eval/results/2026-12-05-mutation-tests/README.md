# Mutation tests: do the targeted tests catch a broken contract?

Date: 2026-12-05. Base: `origin/main` at `4695267`. Machine: local Linux, Dart from the repo's Flutter SDK.

We broke three safety contracts on purpose, one at a time. Each time, the targeted tests went red. After reverting, the same tests went green again. One extra mutation survived, and we report it below.

None of these mutations is on `main`. Each lives only in a patch file in this folder.

## Results

| # | Contract | Mutation (patch) | Test that caught it | Failure message | After revert |
|---|---|---|---|---|---|
| 1 | The agent refuses citation handles it never showed the model | Treat every returned handle as known: `final unknown = <String>[];` ([01-citation-check.patch](01-citation-check.patch)) | `assistant_test.dart:519` *inventing a citation handle triggers feedback, not failure*; `assistant_test.dart:536` *a stripped invented citation leaves the answer partial* | `Expected: <1> Actual: <0>` (no feedback round); `Expected: AnswerStatus.partial Actual: AnswerStatus.answered` (the made-up citation was accepted) | Pass, 71/71 |
| 2 | A write tool runs only when the user approves it | Ignore the user's answer: `if (false && !allowed)` in `_gated` ([02-approval-gate.patch](02-approval-gate.patch)) | `agent_actions_test.dart:127` *Ask: a declined note is not written and the agent continues*; `agent_actions_test.dart:273` *compaction preserves a declined built-in action* | `Expected: empty Actual: ['Fee is two dollars']` (the declined note was written) | Pass, 71/71 |
| 3 | Deleted or hidden evidence stops the answer run before the next model call | Skip the withdrawn check: `if (false && report.withdrawn.isNotEmpty)` in `answer_run.dart` ([03-withdrawn-evidence.patch](03-withdrawn-evidence.patch)) | `assistant_test.dart:946` *deleting a cited source mid-answer withholds the answer*; `:993` *a source deleted by a later tool in the batch is never sent*; `:1014` *excluding a searched source stops the next model dispatch*; plus 2 tests in `agp_memory/test/src/answer_run_test.dart` | `Expected: <2> Actual: <3>` model calls (the deleted text was sent to the model again); `Expected: throws MemoryException code 'evidence_withdrawn' Actual: Future<void>` | Pass, 71/71 agent and 5/5 answer run |
| 4 | Same contract, final re-check at release | Skip the release-time check in `assistant.dart` ([04-withdrawn-final-recheck.patch](04-withdrawn-final-recheck.patch)) | **None. The mutant survived.** | All 71 tests passed | n/a |

Each run used `assistant_test.dart` and `agent_actions_test.dart` (71 tests). Mutation 3 also ran `answer_run_test.dart` in `agp_memory` (5 tests). Full logs of the red runs are in [logs/](logs/).

### Why mutation 4 survived

The run-level check from row 3 already stops a withdrawn source before the agent reaches release. So the release-time check is a second guard, and no test reaches it alone. This is defense in depth, not a hole. But it has no test of its own. A test that withdraws a source after the last model call, with no tool call in between, would cover it. That is left open.

## CI proof

Mutation 2 was pushed as draft PR [#180](https://github.com/ahnaineh/AGP/pull/180) on branch `mutation-demo/approval-gate`. The Agent job `verify (ubuntu-latest)` failed in 20 s: [run 47573878446](https://github.com/ahnaineh/AGP/actions/runs/47573878446). We did not check that log under deadline, so it may have failed at the analyzer step (the `if (false && …)` line can trip `dead_code`) and not at the tests. The local red runs above are the confirmed result. The PR was then closed without merging and the branch deleted.

## Reproduce

Run from the repo root on a clean `main`.

```sh
export TMPDIR=/path/to/a/tmp/dir   # optional
M=eval/results/2026-12-05-mutation-tests
(cd packages/agp_agent && dart pub get)
(cd packages/agp_memory && dart pub get)

# 1. Citation check
git apply $M/01-citation-check.patch
(cd packages/agp_agent && dart test test/src/assistant_test.dart --name "citation")   # red
git apply -R $M/01-citation-check.patch

# 2. Approval gate
git apply $M/02-approval-gate.patch
(cd packages/agp_agent && dart test test/src/agent_actions_test.dart)                 # red
git apply -R $M/02-approval-gate.patch

# 3. Withdrawn evidence
git apply $M/03-withdrawn-evidence.patch
(cd packages/agp_agent && dart test test/src/assistant_test.dart --name "source")     # red
(cd packages/agp_memory && dart test test/src/answer_run_test.dart)                   # red
git apply -R $M/03-withdrawn-evidence.patch

# 4. Surviving mutant
git apply $M/04-withdrawn-final-recheck.patch
(cd packages/agp_agent && dart test test/src/assistant_test.dart)                     # still green
git apply -R $M/04-withdrawn-final-recheck.patch

# After every revert: all green
(cd packages/agp_agent && dart test test/src/assistant_test.dart test/src/agent_actions_test.dart)
(cd packages/agp_memory && dart test test/src/answer_run_test.dart)
```
