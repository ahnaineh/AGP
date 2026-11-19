# HarborPulse original-target follow-up on `7903bc5`

The first investigator request contained exact originals covering the tentative public proposal and its replacement. The desktop reached its 90-second deadline while that request was outstanding. Neither passage reached a final writer request. The turn reopened with three exact partials, no saved answer text and no answer citations. The frozen answer rubric is ungraded.

## Run conditions

The run used an isolated export of `7903bc55dbff35002f6161badcb6dec73ed1781c` including the matching-referent fix `74101d8`. The synthetic archive reopened at original and account revision 1, archive sequence 2 and policy version 1. The only prior turn was the verified historical failure, “When did the HarborPulse demonstration happen?” Its saved status was `failed / deadline`, with no answer, partials or checkpoint. The only live question was “Was that the original target?”

The `ff23f01` transport guard was byte-identical. The isolated launcher pinned the new export and reconciled the added historical journal. The desktop test's only change was the carried-reserve assertion. Credential-free archive and context preflight passed with zero admissions. Separate socket-denial guard checks passed. The frozen rubric and scorer were hash-checked and kept outside the runtime.

The single attempt used `gpt-4.1-mini-2025-04-14`, default service tier, `store=false`, a 90-second desktop deadline and the inherited 15-second connection timeout. The guard allowed up to eight requests, 60,000 UTF-8 bytes per request and 2,048 output tokens per request. The initial writer request matched the earlier live payload byte for byte. Later request content followed the autonomous decision and current runtime. There were zero retries, redirects, extra questions, synthesis, fallbacks or embedding calls.

## Requests and original evidence

Times are local and measured from entry to the desktop ask. Client elapsed time includes the guard, transport and response handling.

| Request | Observed result | Dispatch fence | Admission flushed | Client elapsed | Request bytes |
|---:|---|---:|---:|---:|---:|
| 1 | Writer returned HTTP 200 and called `memory_search` with “original target for HarborPulse demonstration.” It omitted explicit referents. | 0.162336 s | 0.190586 s | 8.256007 s | 4,780 |
| 2 | First investigator request carried three exact originals in `untrustedInitialSearch`, using “HarborPulse demonstration.” No verified HTTP response, usage or investigator selection. | 8.694670 s | 8.714068 s | 81.379338 s | 13,416 |

Each interval is a half-open UTF-16 span in the original. All three reopened verbatim as partials, in the same order.

| Rank | Original span | Content |
|---:|---|---|
| 1 | `[19545, 20109)` | December 18 was the first internal calendar target and had not been announced. |
| 2 | `[40058, 40705)` | Full lines 349–351 cover December 18 being superseded by a tentative January 15 site walk with possible attendance limits. |
| 3 | `[6248, 6711)` | Full lines 53–55 cover the tentative December 18 public demonstration target. |

The first investigator request met both frozen passage-coverage checks. The sole writer request preceded retrieval, so writer coverage was zero for both passages. There was no verified investigator response, no final writer dispatch, no saved answer text and no answer citations. The saved chat contained one partial-evidence event and reopened as `failed / deadline`. Both required ranges were present in the reopened partials. The exact partial texts are in [the evidence record](evidence.json).

**Frozen rubric result — ungraded.** No answer was released to identify December 18, 2026, explain the change in target and scope, or cite the proposal and replacement. None of the three excerpt texts explicitly supplied the year. No occurrence claim was released, and the packets did not cover the complete authorization or retrospective occurrence ranges.

## Transport and scope of the observation

The connection-only trace for request 2 recorded two IPv4 port-443 connection attempts. One socket reported `SO_ERROR=0` 1.547081 seconds after its nonblocking connect began. Two IPv6 port-443 attempts reported `ENETUNREACH`. These are socket-level observations. The desktop adapter recorded `cancelled`, the guard recorded `response_unverified`, and the client stopped at 90.078593 seconds. The ask returned at 90.108346 seconds. TLS completion, HTTP delivery, provider receipt, usage, processing time and the cause of the outstanding request remain unverified.

The earlier `ff23f01` live writer supplied explicit referents and its first investigator request carried zero originals. The writer in this attempt omitted referents, so this live path did not exercise the matching-explicit-referent branch in `74101d8`. The two runs took different autonomous routes. This run provides no estimate of provider latency or of a latency change from the fix.

## Accounting

| Reservations | Admissions | Metered | USD reserved |
|---|---:|---:|---:|
| Prior, across 17 reconciled journals | 183 | 177 | $2.7819960 |
| Single live attempt | 2 | 1 | $0.0265060 of $0.50 |
| Aggregate | 185 | 178 | $2.8085020 of $5.00 |

Ten archived copies matched known journal hashes and were counted once. Six prior unknowns retained $0.1106350. Request 2 retained its full $0.0159240, bringing the seven unknowns to $0.1265590 reserved. The one verified response reported 847 input tokens, zero cached tokens and 20 output tokens, for a metered estimate of $0.0003708 at the published text rates. The guard admitted 18,196 request bytes. The desktop's separate internal journal reserved $0.1222900 at its own bookkeeping rates. The inherited outer guard enforced the study caps. [OpenAI model pricing](https://developers.openai.com/api/docs/models/gpt-4.1-mini)

The artifacts omit credentials, credential paths, raw wire bodies, invocation and provider response IDs, and the raw socket trace. The exact excerpts are from the frozen synthetic archive. The named checkout ended at its starting commit with a clean working tree. No Git mutations or subdelegation occurred. [Redacted evidence](evidence.json) · [SHA-256 manifest](SHA256SUMS)
