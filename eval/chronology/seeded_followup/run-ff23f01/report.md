# HarborPulse original-target follow-up on `ff23f01`

**The single live run missed first-request delivery and did not meet the answer rubric.** The first investigator request returned HTTP 200 without original passages. The live writer's explicit referent list made the delegation ineligible for priming. The investigator received exact originals on request 3 and handed off two expansions. The final writer request reached the 90-second desktop deadline. The turn reopened with three exact partials and no answer or answer citations.

## Run conditions

The desktop ran from a verified export of `ff23f01535842cb7b7a047b1ab1d1a2f163bc18d`. It reopened the frozen synthetic archive and one historical failed turn, “When did the HarborPulse demonstration happen?” No historical answer, partials or checkpoint were staged. The only live question was “Was that the original target?” The active original and supported account remained at revision 1, archive sequence 2 and policy 1 across reopen. The frozen rubric, scorer and historical evidence were hash-checked. The rubric and scorer stayed outside the desktop runtime and the scorer inspected the evidence after worker exit.

The live desktop adapter from `2488714` used `gpt-4.1-mini-2025-04-14`, default service tier, `store=false`, at most eight requests for the turn, 60,000 UTF-8 request bytes, an 84,576-token reservation bound, 2,048 output tokens per request and the existing 15-second connection timeout. The transport guard was byte-identical. In the isolated adapter, the context assertion was prepared to recognize an optional investigator priming packet of at most three exact revision-1 originals. The actual sequence did not exercise that branch. The launcher pinned the new export and reconciled the additional journal. The credential-free preflight made zero admissions, and the inherited context and transport guard checks passed. There was one paid attempt with zero retries, redirects, extra questions, synthesis, fallback or embedding calls.

## Live request sequence

Times are measured locally from entry to the desktop ask. Client intervals include local guard, transport and response handling. They do not measure remote processing.

| Request | Role and observed result | Dispatch fence | Client elapsed | Request bytes |
|---:|---|---:|---:|---:|
| 1 | Writer called `memory_search` with “original target of the HarborPulse demonstration” and the explicit referent “HarborPulse demonstration.” Verified HTTP 200. | 0.236 s | 12.107 s | 4,780 |
| 2 | First investigator request contained the usual notebook briefing, with zero exact original passages and no priming packet. The investigator called `agp_search_passages` for “HarborPulse demonstration” at the default three-hit limit. Verified HTTP 200. | 12.466 s | 6.789 s | 9,770 |
| 3 | Investigator request carried the three verified exact openings. The investigator chose to expand rank 1. Verified HTTP 200. | 19.455 s | 5.240 s | 13,408 |
| 4 | Investigator received the first expansion and chose to expand rank 2. Verified HTTP 200. | 24.723 s | 3.586 s | 16,315 |
| 5 | Investigator received the second expansion and cited both expanded passages in its final finding. Verified HTTP 200. | 28.344 s | 6.179 s | 19,219 |
| 6 | Writer request carried the finding, two exact excerpts and 18 statement choices. No verified HTTP response, usage or writer selection. | 34.624 s | 55.495 s | 13,411 |

The exact originals were present in request 3's audited outbound JSON, and the verified response selected a passage handle from that request. The source gate in `assistant.dart` requires `input['referents'] == null` for first-delegation priming. The writer supplied referents before the investigator request was built. Request 2's missing originals are an observed routing outcome.

Request 6 was admitted at 34.632 s. The connection-only trace observed its IPv4 socket report `SO_ERROR=0` 6.301 ms after the nonblocking connect. At the deadline the desktop adapter recorded `cancelled` and the outer guard recorded `response_unverified`. The client stopped at 90.124 s and the desktop ask returned at 90.169 s. TLS completion, HTTP delivery, provider receipt, provider usage and the cause of the outstanding request are unverified. The request's full reservation remains in the ledger.

## Evidence, writer choices and user-visible result

All spans are half-open UTF-16 offsets into the frozen revision-1 original. The audited text matched the original at the stated offsets.

| Stage | Span | What it establishes |
|---|---|---|
| Search rank 1 | `[19545, 20109)` | December 18 was the first internal calendar target and had not been announced. |
| Search rank 2 | `[40058, 40705)` | Complete lines 349–351 establish the tentative January 15 replacement, the small site walk, possible headcount restriction and supersession of December 18. |
| Search rank 3 | `[6248, 6711)` | Complete lines 53–55 establish December 18 as the tentative public demonstration target. |
| Rank 1 expansion, selected by child and handed to writer | `[18767, 20887)` | The internal target and withholding of announcement, plus surrounding planning discussion. |
| Rank 2 expansion, selected by child and handed to writer | `[39322, 41441)` | The full replacement and scope language, with conditions on the later target. |

The investigator's finding conveyed that December 18 was the initial internal target for a public demonstration and that January 15 replaced it as a tentative, smaller site walk with restricted attendance. The original target's dedicated lines 53–55 reached the investigator and later reopened as partial evidence. The investigator did not select that opening for handoff. Its finding supplied neither year. None of the five exact excerpt texts contained an explicit year. The initial search packets carried the archive's 2026 recording timestamp as metadata. That timestamp was distinct from a local statement anchoring the planning dates. The writer's 18 offered statements contained zero record anchors. Offer 18 concerned lack of field permission making December 18 unrealistic for a public demonstration. The replacement date and site-walk decision were in the full writer excerpt but outside the statement offers. No final writer choice was verified.

The saved turn reopened as `failed / deadline`. The desktop's partial-evidence reader verified `[6248, 6711)`, `[18767, 20887)` and `[39322, 41441)` verbatim in that order. The chat contained one partial-evidence event and no answer-text event. A user opening those partials could inspect the December 18 public proposal and its supersession by a tentative January 15 site walk. No released answer identified December 18, **2026**, or stated the change in scope. No packet covered the complete authorization or retrospective occurrence interval, and no occurrence claim was released. The frozen answer rubric is ungraded because no answer was released.

## Comparison and accounting

The earlier `2488714` live writer omitted referents. Its investigator also first received exact originals on request 3, then the run reached the deadline before a verified child selection or writer handoff. This live run reached both stages. The committed `ff23f01` simulations used a scripted writer delegation without referents and scripted investigator and writer choices. In those simulations, originals arrived on request 2 and selected citations reopened as part of completed mock releases. That result demonstrates the eligible priming path under controlled choices. This live run observed a different autonomous route and cannot estimate the latency gain from priming.

| Reservations | Admissions | Metered | Reserved |
|---|---:|---:|---:|
| Carried across 16 reconciled journals | 177 | 172 | $2.6790325 |
| Single live attempt | 6 | 5 | $0.1029635 of $0.50 |
| Aggregate | 183 | 177 | $2.7819960 of $5.00 |

Ten archived journal copies matched known hashes and were counted once. The carried reserve includes $0.0906175 for five unmetered admissions. Request 6 added $0.0200175 of unmetered reservation, bringing the total reserved against six unknowns to $0.1106350. The five verified responses reported 12,196 input tokens, 7,296 cached input tokens and 267 output tokens. At the inherited token rates the metered estimate was $0.0031168, or $0.0053056 at uncached rates. These are estimates from reported usage. The guard admitted 76,903 total request bytes. The desktop's separate journal reserved $0.4840975 at internal rates for this attempt. The inherited outer guard enforced both study caps.

The checksummed evidence contains request and excerpt hashes, timings, selections by original span, statement hashes, reopen checks and reconciled accounting. It omits credentials and their paths, raw wire payloads, invocation and provider response IDs, and the raw socket trace. The named checkout ended at the same commit with a clean tracked tree. No Git mutations, subdelegation or second attempt occurred. [Redacted evidence](evidence.json) · [SHA-256 manifest](SHA256SUMS)
