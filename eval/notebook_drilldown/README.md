# Investigator-led notebook drill-down

A fresh ordinary chat delegation can now open one bounded original around a relevant synthesized block. The host opens that window before calling the Memory model. The model uses the original passage to check conditions, find distinctive wording for another search, and compare records about the same event. The block itself is navigation data. Released citations resolve to current original spans.

## Matched offline replay

Both arms ran the same three plain-English chat questions through `AssistantAgent.run`. They used the same in-memory archive, notebook pages, ranking, prompts, budgets, and scripted investigator and writer. The control disabled only the host's automatic opening. The scripted investigator used the existing lead-open and nearby-expansion tools when the automatic passage was absent. It derived the follow-up query from local wording in the original and sent an observed passage ID with `outside_passage_id`.

Counts are per question across both model roles. Tool calls include the assistant's `memory_search` delegation. Internal operations include host reads and fences.

| Scenario | Control model / tool / internal | Automatic opening model / tool / internal | Result in both arms |
| --- | ---: | ---: | --- |
| “Why did we pause the Cedar East opening, and did that decision stick?” | 6 / 4 / 21 | 4 / 2 / 20 | Recovered the wet-weather condition halfway through the transcript and the later clearance. Both searches returned the parallel western-branch decision, which the script excluded from handoff and release. |
| Same question after a source correction left the notebook block stale | 4 / 2 / 17 | 4 / 2 / 17 | Opened no notebook original. Found the repaired hinge in source revision 2 and cited that revision. |
| “What check used Cedar East opening code AX-732?” | 5 / 3 / 18 | 5 / 3 / 18 | Used literal source lookup and opened the ranked source. Found and cited the hinge check. |

The qualifying passage reached the writer from the 720-code-unit window `planning@1 [35047,35767)` in the automatic arm and the 2,119-code-unit expansion `planning@1 [34348,36467)` in the control. The later clearance was `clearance@1 [0,92)` in both. Every released citation was checked against the matching original's UTF-16 substring. Both arms answered all three questions under the script. The observed gain was two fewer model calls and two fewer tool calls on the one supported drill-down case, with the relevant evidence preserved.

The opening and provenance checks ran in production code. Both models were scripted. The fixture measures routing, work, evidence delivery, and exact reopening under those decisions. It provides no live-model accuracy estimate or evidence that a live model chooses the follow-up search on its own. No provider was called, and no held-out data was used.

## Reproduction

Run `dart test test/src/notebook_drilldown_test.dart --reporter expanded` from `packages/agp_agent`. The test emits counts and writer/released references for each question. On a disposable copy, disable the single `if (opening != null && ...)` branch in `runtime.dart` and set `AGP_NOTEBOOK_OPENING_ABLATION=1` for the control assertions. The environment variable changes only the test expectations. Both local runs used cached dependencies and system SQLite.
