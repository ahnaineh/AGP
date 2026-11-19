# HarborPulse autonomous original-target follow-up on `2488714`

**The case did not meet acceptance.** The one live follow-up reached the 90-second desktop deadline while its third provider request was outstanding. Three exact originals reopened as partial investigation evidence. The child returned no final selection, the writer received no original, and the desktop released no answer or citations. Semantic accuracy could not be graded.

## Run conditions

The published `feat/memory-evidence-grounding` branch resolved to `24887145a173762cf22e2aca0066b8310356a8b4`. The isolated export and its tracked bytes were verified before execution. The original, historical chat, archive and compressed trace matched the pinned failed-seed digests. The worker reopened a fresh chat with one historical question, “When did the HarborPulse demonstration happen?”, recorded as failed with `deadline`. The live question was “Was that the original target?” The revision-1 original and supported revision-1 account remained at archive sequence 2 and policy 1 across reopen. Embeddings were inactive.

The original adapter and socket guard were reused. The launcher pinned this export and reconciled the additional prior journal. The worker's only change raised its expected carried reservation to the verified total. The first credential-free preflight stopped at the old budget assertion, before opening the desktop. A fresh socket-denied preflight then verified the seed and archive with zero admissions. The same authorized local credential route supplied the one live worker. The provider returned two HTTP 200 responses with verified model and usage.

The live requests matched the previous run's system messages, provider envelope and tool schemas for the same dispatches. The writer registered only `memory_search`. The bounded investigator registered `agp_search_passages`, `agp_expand_passage`, `agp_find_sources`, `agp_find_pages` and `agp_read_page`. Settings were `gpt-4.1-mini-2025-04-14`, default service tier, `store=false`, at most 2,048 output tokens per request, eight requests per turn, the existing 90-second desktop deadline and the guard's 15-second connection timeout. There were zero retries, redirects or synthesis calls.

The writer's only historical conversation context was the failed question and its sequence and status. The investigator received that question as subject context. Both received the normal archive-derived notebook briefing. The worker staged no old answer, prior partial passages, later turns, continuation checkpoints or recorded provider responses. Frozen gold and the scorer stayed outside the runtime checkout and the scorer ran after worker exit.

## Autonomous retrieval and persistence

The writer called `memory_search` for “original target for the HarborPulse demonstration” without a referent argument. The investigator called `agp_search_passages` for “HarborPulse demonstration” with the default three-hit limit. In this route the current runtime scopes the writer's decision intent to the child search, and the topic-only search returns ranked exact originals with citation handles. These three were opened by the host and included in the admitted third request in this order.

| Rank | Half-open UTF-16 range | What the exact opening covered |
|---:|---|---|
| 1 | `[19080, 19800)` | Internal calendar reference to December 18 as the first target, amid equipment and approval discussion |
| 2 | `[40320, 41000)` | Complete lines 350–351 establish tentative replacement with January 15 and supersession of December 18. The start of line 349, which names the small site walk, is clipped. The surviving fragment mentions a possible strict headcount. |
| 3 | `[6248, 6711)` | Complete lines 53–55 establish December 18 as the tentative public demonstration target. This short opening omits the year anchor. |

The search reported `scan_limited=false` and marked both wording cues as unlocated. Those cue fields describe the named-phrase heuristic. Exact span verification still found the proposal and replacement language listed above. No opening contained the frozen retrospective occurrence range or the full replacement and scope range.

No third model response was verified. There was no expansion call or child-selected passage, no writer-offered statement or writer-selected statement, and no released answer citation. The failed run persisted one `partialInvestigationEvidence` event. All three ranked openings reopened as partials in order and matched revision 1 byte for byte at the recorded UTF-16 offsets. The reopened chat had no answer text event.

| Frozen criterion | Result |
|---|---|
| Identify December 18, 2026 as the tentative public demonstration target | Original lines 53–55 reached the child request and reopened as partial evidence. The displayed passage omitted the year anchor. No released claim. |
| Explain supersession and the change to a restricted site walk | Lines 350–351 reached the child request and reopened as partial evidence. The named site-walk wording at the beginning of line 349 fell outside the span. No released claim. |
| Ground any occurrence claim in the retrospective | The full occurrence interval never entered the child request. No occurrence claim was released. |
| Release exact proposal and replacement citations that survive reopen | No answer citations. The three reopened exact originals were saved partials. |

## Timing and transport blocker

| Dispatch | Stage | Fence from ask entry | Client elapsed | Outcome |
|---:|---|---:|---:|---|
| 1 | Writer delegation | 0.213 s | 6.731 s | Verified HTTP 200 |
| 2 | Child search choice | 7.099 s | 6.216 s | Verified HTTP 200 |
| 3 | Child request containing all three openings | 13.500 s | 76.582 s | Adapter `cancelled`, guard `response_unverified` |

The third admission flushed at 13.508 s. The client finished at 90.087 s and `DesktopController.ask` returned at 90.136 s after saving the failed turn. A socket trace restricted to connection calls observed the third request's IPv4 socket report `SO_ERROR=0` about 0.996 s after nonblocking connect began. Thus the observed stop was the desktop deadline after TCP connection, with no verified HTTP response or usage on that dispatch. TLS completion, HTTP delivery, provider receipt, and the cause of the outstanding request are unverified. Client intervals include guard, local network and response handling. Remote processing time was not measured.

## Comparison with the published runs

| Boundary | Prior live `5a713be` | Current live `2488714` | Matched offline candidate |
|---|---|---|---|
| Ranked and opened search hits | `[102573, 103293)`, `[44280, 44981)`, `[107121, 107841)` | `[19080, 19800)`, `[40320, 41000)`, `[6248, 6711)` | Same three as current live, in the same order |
| Expansion | Child chose ranks 3 then 1 and opened `[106421, 108541)` and `[101873, 103993)`, including full retrospective occurrence | No expansion response | Recorded choices replayed at ranks 3 then 1, opening `[5420, 7539)` and `[18380, 20500)` |
| Handoff and release | No final child selection, writer original or saved answer | No final child selection, writer original or saved answer | Mock child handed off both expansions. Mock writer deliberately chose the first six offered statements. Both cited expansions reopened. The released mock text missed the requested target and scope. |
| Stop and persistence | Dispatch 5 ended in `child_provider_protocol_or_transport` after 15.019 s client time. The full ask took 56.326 s and reopened without partials. | Dispatch 3 reached the turn deadline. The full ask took 90.136 s and reopened with three exact partials. | Six mock dispatches per arm. No provider timing or live failure path measured. |

The matched replay kept the child calls fixed, and its topic-only writer control restored the baseline openings. That comparison isolates the rank change under controlled calls. The live run independently reproduced the candidate ranking with a closely matching writer query and the same child search. Its timeout leaves autonomous expansion, child evidence selection, writer choice and answer quality unmeasured. The first-six rule was part of the published simulation. This evaluation used the published replay artifacts for comparison and did not run a scripted provider.

## Accounting and evidence

| Reservations | Admissions | Metered | Reserved |
|---|---:|---:|---:|
| Carried across 15 reconciled journals | 174 | 170 | $2.6373090 |
| Single live attempt | 3 | 2 | $0.0417235 of $0.50 |
| Aggregate | 177 | 172 | $2.6790325 of $5.00 |

The guard admitted 28,151 request bytes. The two verified responses reported 2,611 input tokens, zero cached tokens and 42 output tokens, for a $0.0011116 token-price estimate. The third admission retained its full $0.0170405 reservation. The carried total already included $0.0735770 reserved across four prior unmetered admissions. Ten archived journal copies matched known hashes. The desktop's separate journal recorded $0.1932575 at its internal bookkeeping rates for this attempt. The inherited outer guard enforced the incremental and aggregate test caps. [OpenAI model and token prices](https://developers.openai.com/api/docs/models/gpt-4.1-mini)

The evidence includes exact synthetic spans, verified wire hashes and registrations, structured timing, saved event types, reservations and comparator provenance. It omits credentials, credential paths, provider response IDs, raw socket trace and local absolute paths. The checkout still resolved to the specified commit with a clean tracked working tree after the run. [Evidence](evidence.json) · [SHA-256 manifest](SHA256SUMS)
