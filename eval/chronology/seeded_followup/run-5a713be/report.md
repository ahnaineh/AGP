# HarborPulse seeded autonomous follow-up on `5a713be`

The desktop run failed with `child_provider_protocol_or_transport` after five guarded admissions. Four responses had verified usage. The fifth had no verified response or usage. The reopened conversation had no answer, citations, or saved partial passages. The original-target case **did not meet acceptance**. There was no released answer to grade for semantic accuracy.

This was one `seeded_autonomous_desktop` case. The sole live question was “Was that the original target?” The earlier occurrence question existed only as a seeded failed turn. The three-turn end-to-end chronology evaluation is a separate result.

## Seed and isolation

The Git archive was built from commit `5a713be5d2d7e1a1acd6f67ad700d0175124c6da`, tree `f826a96d1587783223a36e4ce309a038cc985885`. All tracked bytes used by the worker matched that archive. GitHub did not respond to the independent remote check, so export verification used the supplied local Git object.

The published seed preparer checked the original, historical chat, memory archive and compressed trace by digest. It extracted and cross-checked the first terminal turn from `f3ded2d`. The eval worker rebuilt a new chat containing one failed `deadline` turn and reopened it before the follow-up. The archived original and supported account were at revision 1 and retained the same archive sequence and policy after reopening. Embeddings were inactive. The only conversation data in the initial writer request was the failed question and its status and sequence. Each investigator request got the old question as subject context. No request carried an old answer, partial-evidence record, later turn or continuation checkpoint. The historical chat and wire responses were never staged. The frozen rubric and scorer were held outside the worker checkout and accessed by the audit after the worker exited. The approved synthetic archive supplied the normal notebook briefing and source passages.

## Autonomous route and exact original evidence

| Dispatch | Role | Observed response or tool action | Client elapsed |
|---:|---|---|---:|
| 1 | Writer | `memory_search` with “original target for HarborPulse demonstration” and referent “HarborPulse demonstration” | 11.308 s |
| 2 | Investigator | `agp_search_passages` for “HarborPulse demonstration” | 7.861 s |
| 3 | Investigator | Saw three opened originals and chose to expand the third, a retrospective passage | 14.004 s |
| 4 | Investigator | Saw that expansion and chose to expand the first search hit, on planned content and restrictions | 7.662 s |
| 5 | Investigator | Received both expansions in its request. No verified response | 15.019 s |

The three search hits came with citation handles. The search reported `scan_limited: false` and flagged that it had located neither initial nor replacement wording cues. The notebook briefing named the Mill Creek site walk and demonstration limitations. It did not supply an exact citation covering either required range.

| First sent | Exact UTF-16 interval | Complete original lines | Contents |
|---:|---|---|---|
| 3 | `[102573, 103293)` | 880–884 | Planned demonstration content and limits |
| 3 | `[44280, 44981)` | 382–389 | Proposed remote school-club participation and lack of approval |
| 3 | `[107121, 107841)` | 917–924 | Retrospective with the occurrence sentence |
| 4 | `[106421, 108541)` | 912–930 | Expanded retrospective containing all of occurrence lines 924–927 |
| 5 | `[101873, 103993)` | 874–890 | Expanded authorization, scope and contingency discussion |

The final request was admitted and contained both expansions. Provider receipt of that request is unknown. The investigator returned no final selection. The writer received no original excerpts. A subsequent controller reopen and read-only chat event inspection found no answer citation or partial-evidence record for the follow-up.

## Frozen original-target rubric

| Check | Observed result |
|---|---|
| Identify December 18, 2026 as the tentative public demonstration target | No released answer. Lines 53–55 were absent from the opened originals. |
| Explain supersession and the change to a restricted site walk | No released answer. Lines 349–351 were absent from the opened originals. |
| Ground any occurrence claim in the retrospective | No occurrence claim was released. The investigator saw the full occurrence range in dispatch 4. |
| Deliver and reopen exact citations for the original and replacement | No writer handoff or reopened answer citations. |

## Timing and accounting

The monotonic stopwatch covered 56.326 seconds from entry to return of `DesktopController.ask`. The unchanged desktop deadline was 90 seconds. The fifth request stopped earlier with `response_unverified` in the outer guard and `provider_protocol_or_transport` in the adapter. The inherited guard uses a 15-second connection timeout and reports a generic transport/response error, so the 15.019-second observation does not establish the cause, provider receipt, or remote processing time. Client measurements include local guard work, connection and response handling. The evidence records fence, client entry, admission flush and client finish separately.

| Accounting | Admissions | Metered | Reserved |
|---|---:|---:|---:|
| Prior batch | 169 | 166 | $2.5537995 |
| This attempt | 5 | 4 | $0.0835095 of $0.50 |
| Aggregate | 174 | 170 | $2.6373090 of $5.00 |

Four responses returned 8,656 input tokens, including 4,224 cached tokens, and 120 output tokens. Their token-price estimate was $0.0023872. The fifth admission retains its full $0.0220755 reservation. The 14 prior journals reconciled at their full reservations, including all three unmetered admissions. Ten archived copies matched known journal hashes. The new guard admitted 64,619 request bytes across the five requests. It ran the original `gpt-4.1-mini-2025-04-14` snapshot with `store=false`, default tier, and at most eight requests on the turn. The process made zero synthesis calls, redirects, or retries. [OpenAI model profile and rates](https://developers.openai.com/api/docs/models/gpt-4.1-mini)

## Evidence and provenance

| Input or boundary | SHA-256 |
|---|---|
| Exact Git archive | `79d158439d0be80d9d99421ab6d46d2b3fb4ea6fc4b7181a246e33720a0d95e1` |
| Original transcript | `3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc` |
| Historical chat | `77478f84ffb6485181882e75d36e1c4762c4eed5021a01106a962bb38944cb1a` |
| Historical memory | `7134542ca0866760e6b5efc5a6ba7e1dcac130c0528484e7883411926f022d45` |
| Historical trace | `1eeeef2ac518557412fd2cc6b05a0faab36007bc2598ffa4c60dbade54ba2f2f` |
| Frozen rubric | `68d5bc920957e2ad7e0e5895b0d7a3f9dc1d0976c03ffad1f74b0faca3f489f1` |
| Frozen scorer | `e4b1d23804829d3a6c974f7e8a4af7a62630040bf8593aec1f882fa4ea0e44e2` |
| New guard journal | `1a5359fae4104e0ee08660b35092e55a96167725691d3c603792c2b1c25ad2b5` |

The accompanying evidence includes cleaned tool calls and outputs, exact synthetic originals, notebook briefing, wire hashes, saved chat event types and both journal views. It excludes authorization headers, provider response IDs, credential paths, and local absolute paths. The first credential-free setup stopped before opening the desktop because the launcher passed a relative output path across a working-directory change. The corrected preflight passed with no admissions. The live worker ran once. Both eval guard tests and all five published seed tests passed.
