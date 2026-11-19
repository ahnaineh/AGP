# First specialist dispatch on a delegated decision search

The desktop can open three bounded originals between the writer's explicit read-only delegation and the specialist's first request. On the frozen failed-turn seed this moved the first exact evidence from request 3 to request 2. The scripted investigator could cite immediately or expand both decisions. The scripted writer and the reopened citations were identical across arms within each comparison.

| Seed and specialist choice | Requests, baseline → candidate | Whole request bytes | First originals at mock HTTP entry | Desktop ask elapsed |
|---|---:|---:|---:|---:|
| Failed, cite immediately, 2 s mock delay/request | 4 → 3 | 36,694 → 27,049 | 4.35 → 2.31 s | 8.44 → 6.42 s |
| Failed, expand twice, 250 ms/request | 6 → 5 | 76,009 → 66,602 | 0.82 → 0.55 s | 1.94 → 1.69 s |
| Completed historical turn, cite immediately, 250 ms/request | 4 → 3 | 37,538 → 27,893 | 0.82 → 0.54 s | 1.41 → 1.12 s |

Each timing is a single local observation with an artificial delay on every mock response. Byte counts include the entire serialized Responses API body. The candidate's first specialist request grew from 9,764 to 13,414 bytes on the failed seed. The next writer request was 8,861 bytes in both direct arms. Real provider latency, autonomous tool choices and autonomous answer quality remain unmeasured. [Direct](direct.json) · [Expanded](expanded.json) · [Completed seed](completed.json)

## Search and release

The baseline at `3b50bd4` uses the recorded writer query “original target for the HarborPulse demonstration” and the child search “HarborPulse demonstration”. The candidate uses the verified event name for lexical eligibility and notebook discovery and the delegated decision wording for ranking. Both run the same search operation and default three-hit limit. A pilot that passed the entire writer sentence as lexical terms displaced the beginning of the site-walk line. Its second hit was [40383, 41000), compared with [40058, 40705) in the current baseline. That pilot was discarded. Its later scripted selection also differed from the final harness. [Pilot evidence](literal-query-pilot.json)

Both final arms opened [19545, 20109), [40058, 40705) and [6248, 6711) in order on the revision-1 original. The frozen scorer found all of lines 53–55 (tentative public target) and 349–351 (small site walk, replacement and conditional scope) in the first hits, handoff and reopened citations. Neither arm opened the full authorization or occurrence interval. In the direct comparison the mock writer selected text about the tentative December 18 public target and its January 15 replacement with a possible strict headcount. Both replies explicitly left the event year unresolved. In the expansion comparison, both reopened citations cover both decisions, but the released text omitted the replacement and restricted audience. Neither comparison receives a full semantic pass. These are completed host-validated mock releases. No interrupted model draft was published.

The historical live trace supplies only the two tool choices. It used an earlier passage windower and never reached a verified specialist finding. All timings, later selections and final answers above are from the mock. The frozen original, account, historical turn, scorer and rubric are hash-checked. The comparison copies them to private run directories, disables sockets in the mock worker, and grades exact UTF-16 spans after the worker exits. A second comparison ran all three baseline scripts on an unmodified export of 3b50bd4. Every per-dispatch byte count and reply type, selected statement, search and handoff span, reopened citation, tool and operation count, and released text matched the switch-disabled arm. The existing replay launcher retains its historical mode. [Live trace](../run-2488714/report.md) · [Runner](../first_dispatch.py)

## Where the desktop enables it

Only the first individual, fresh, read-only bounded delegation can prime. The host must recognize a named decision or resolve the adjacent timing follow-up, and the writer query must contain the same subject and question-supported modifiers. Explicit referent lists, ambiguous subjects, continuations, batched delegations, later children and a configured hybrid capability keep specialist routing. The standalone agent API retains its original default. This adds no stored settings, archive migrations, encoder calls, network requests or budget increases.

The search is one charged internal operation. The child receives the notebook and the separate original search result with invocation-scoped handles. A same-scope request for the subject or the displayed ranking intent reuses the delivered result. Different queries, limits, meeting filters and outside-passage searches remain available. Rereading exact originals for publication and the existing context, cancellation and snapshot fences still apply. If the packet exceeds available context, the host drops it and its handles, restores the notebook task, and can reuse the raw read for a matching subject search. The scan still costs one operation. A subsequent different search can cost a second scan.

A shared child deadline may fire ahead of the parent timer. The parent now recognizes that terminal reason so the desktop can revalidate partial evidence against the archive. Explicit cancellation saves no partials. Deadline partials contain checked references and never become an answer. The deadline, cancellation, oversized-packet, tight shared budget, notebook navigation, hybrid capability and cross-invocation rejection tests exercise those boundaries.

## Independent desktop controls

Each row uses fresh synthetic desktop profiles, the production adapter and a scripted HTTP client. Both arms assert the same selected spans and final text, or the same failure. A scoped no-hit is an empty bounded result. It establishes no archive-wide absence.

| Case | Requests, baseline → candidate | Request bytes, baseline → candidate |
|---|---:|---:|
| Aligned named decision | 4 → 3 | 26,556 → 18,111 |
| Unrelated writer query | 4 → 4 | 26,480 → 26,480 |
| Exact identifier | 4 → 4 | 24,459 → 24,459 |
| Ambiguous alternatives | 4 → 4 | 25,236 → 25,236 |
| Eligible subject with no hits | 4 → 3 | 24,472 → 16,038 |
| Specialist chooses different focus | 4 → 4 | 26,326 → 28,860 |
| Specialist repeats subject | 4 → 4 | 26,556 → 29,090 |
| Specialist repeats delegated wording | 4 → 4 | 26,580 → 29,114 |
| Second fresh delegation | 7 → 6 | 51,530 → 43,085 |
| Continue previously checked work | 7 → 6 | 52,124 → 43,679 |
| Cite earlier invocation's handle | 5 → 4 | 35,118 → 26,673 |

Refocusing spent an extra initial scan and 2,534 bytes with no saved request. Repeating kept the same passage IDs and spent 2,534 additional wire bytes. These costs motivate the narrow automatic scope. Both stale-handle arms failed without an answer. The independent notebook test can ignore the initial result and open a notebook citation. [Desktop controls](../../../../apps/agp/test/desktop_first_search_test.dart) · [Agent controls](../../../../packages/agp_agent/test/src/child_citation_test.dart)

## Reproduce

Run from the checkout root with the existing verified run directories and locally cached Flutter dependencies. Supply fresh output paths.

```bash
python3 -B eval/chronology/seeded_followup/first_dispatch.py --delay-ms 2000 --direct eval/runs/chronology-f3ded2d.m4jmoyvb /tmp/failed-direct.json
python3 -B eval/chronology/seeded_followup/first_dispatch.py eval/runs/chronology-f3ded2d.m4jmoyvb /tmp/failed-expanded.json
python3 -B eval/chronology/seeded_followup/first_dispatch.py --completed --direct eval/runs/chronology-2744a41.1QPjgab2 /tmp/completed-direct.json
```

Verification passed 257 agent tests with the archived preflight stores, 101 desktop tests with the frozen timeout replay, five Python seed tests and both static analyzers. The desktop suite skipped the separately launched staged-seed test, the cache-dependent real E5 test and the private-transcript test.

The older decision-intent replay using recorded expansion ranks reproduced identical output on a separate export of unmodified `3b50bd4` and this checkout with priming disabled. Its topic-only assertion against the older published opening offsets fails on both current-parent and candidate builds. The historical artifacts and assertion remain intact.

## Explicit event label in the live delegation

In the [live run](../run-ff23f01/report.md) the writer supplied the same event as an explicit referent. The original eligibility check skipped first-request retrieval for every supplied list. A single label matching the subject independently derived from the current or preceding user question now preserves eligibility. Matching folds case and whitespace. Different or multiple labels leave search to the specialist.

Run the failed-seed direct comparison above with `--explicit-referent` to replay the published writer and search arguments. With scripted immediate citation, originals arrived on dispatch 2 versus 3. Total requests fell from 4 to 3, and request bytes from 36,739 to 27,093. Both arms reopened identical passages. The historical live run had two additional investigator expansions and an unverified final writer request. Its completion time cannot be inferred from this comparison. [Scripted result](explicit-referent.json)
