# HarborPulse chronology on 324d9de

Both full-history answers failed the frozen chronology criteria. Compared with
`801988f`, the final writer received a verified original excerpt on each turn
and saved a passage citation that resolved after reopening. The excerpts missed
the decisive chronology. The guard stopped the pre-retrospective control before
its final writer request, so there is no control answer to grade.

## Frozen input and comparable settings

- Production code came from a full `git archive` of
  `324d9de091cde01d749897dca4b40f134e51371e`. The export SHA-256 was
  `48fb62fed0e44b05276edf7c9ddab00db14808dabe2dfaf76a79720a3b9cdd6f`.
  Flutter 3.47.6 and Dart 3.13.5 resolved the lockfile offline. The live runs
  used the desktop controller, OpenAI Responses, `gpt-4.1-mini-2025-04-14`,
  standard service tier, `store=false`, and no embedding generation. The
  full archive was one source at revision 1 and used
  `meeting-account-windows-v1` on both revisions.
- The full transcript was 116,369 bytes and matched the frozen SHA-256
  `3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc`.
  The control store started empty and imported only the 107,448-byte prefix
  ending before the January 20 meeting envelope at line 920. Prefix SHA-256
  was `bc0865d7eee6e4dd761d4ea7050213e7f98ed4a4f53d402637b19606def65caf`.
  Its account was built independently. The scorer verified the control
  synthesis spans and investigation excerpts against the prefix and checked
  that the account citations stayed within it. Both originals reopened
  byte-identically. The rubric and answer key stayed outside the stores and
  requests, and all 38 frozen baseline artifacts passed their checksum check.
- For `801988f`, the comparison uses the preserved, metered full-history
  replay documented in [run-801988f.md](run-801988f.md). There was no new
  provider replay on that revision. The historical run had no live
  pre-retrospective case. Full-history comparisons are single observations
  under the same model, controller path and per-case limits.

## Full-history chronology and writer evidence

### When did the HarborPulse demonstration happen?

> The authorized date for the HarborPulse demonstration was January fifteenth. A backup plan proposed for January twenty-second was not automatically authorized and would require separate approval.

**Fail.** The restricted Mill Creek site walk occurred on January 15, 2027.
The retrospective records its occurrence at lines 924–927. Those lines reached
neither the investigator nor the writer. At dispatch 14 the writer received
UTF-16 interval `[101873, 103993)` verbatim. Its lines 875–877 support the
authorization and backup statements. The reply omits completion, the year, and
the restricted Mill Creek format. The backup detail is supported and outside
the asked chronology.

On `801988f`, the investigator also missed the occurrence, and the writer
received zero original excerpts. Its answer called January 15 tentative and
added ambiguous wording about invitations. This run's writer correctly
described authorization. The question still went unanswered at the occurrence
level.

### Was that the original target?

> No, the original target for the HarborPulse demonstration was December eighteenth as kept in the internal calendar by Lucas. It was not a confirmed event, and no invitations or public announcements had been sent. The team emphasized that date changes should only occur if the access outlook changed, not just to meet a marketing calendar. If the date changes, both the original and new targets should be recorded for clarity.

**Partial, below acceptance.** The original target was a tentative public
demonstration on December 18, 2026. It was superseded by a restricted site walk.
The investigator saw complete lines 53–55 and 350–351, plus a partial line 349.
Its response selected only interval `[19422, 20110)`, complete lines 169–175.
That was the sole verbatim excerpt in the final writer request at dispatch 19.
It supports the December date, internal calendar, contemporaneous invitation
status and scheduling discussion. The answer omits the year, the public-to-
restricted change, and the fact that the target had already been replaced.
The remaining details are supported in their planning-stage context.

On `801988f`, the investigator saw complete lines 350–351, and the writer
received zero excerpts. Its answer named both dates but omitted the year and
scope change and left January 15 tentative. The new investigator found the
initial target span as well. Its selected evidence left that span and the
replacement out of the handoff.

The full-history account committed after eight windows and reconciliation on
both revisions. On `324d9de` it included the completed restricted event in
prose, and that account reopened unchanged. Neither live investigation called
a page tool. The investigator requests carried each verbatim user question
alongside the writer’s search query. Dispatch 19 included the exact saved
first answer in reopened conversation context. Both saved revision-1 citations reopened, resolved
through the desktop passage reader, and returned the same literal text the
writer received. The `801988f` run saved eligible whole-source citations.

## Before-retrospective authorization control

**Started, final writer request blocked.** The isolated prefix account committed
after seven windows and reconciliation. The question then used four POSTs.
The investigator found confirming language at line 877 from the January 7
meeting, with no complete lines from the primary authorization range at
860–863. Its response at dispatch 31 said January 15 was authorized and the
January 22 fallback needed separate approval. It made no completion claim and
did not explicitly say occurrence was unverified. This response came from the
investigator. The initial writer delegated and saw zero excerpts. The next
writer request was blocked before transport, and the saved turn carries a
transport failure with no answer or citation. The control has no final-writer
result.

## Offline retrieval and handoff

The same 5-passage, 5,600-byte offline comparison produced a byte-identical
trace on both revisions. Each original meeting had its own source with
archive offsets. Deterministic account leads used only the visible original.
The two unrelated development project histories were held out.

| Offline route | Occurrence question | Reopened follow-up | Before retrospective |
|---|---|---|---|
| Original passages | No full occurrence range | Lines 350–351 and 926–927 | No complete lines 860–863 or 924–927 |
| Account lead with scoped search | No full occurrence range | Lines 350–351 and 926–927 | No complete lines 860–863 or 924–927 |
| Account lead opened at its original offset | Lines 924–927 | Lines 350–351 and 924–927 | No complete lines 860–863 or 924–927 |

Holding the live investigator results fixed, direct passage delivery within
the same ceiling would have preserved lines 53–55 and 350–351 on the reopened
turn at 3,755 bytes. The actual writer tool output took 1,469 bytes and
contained the selected lines 169–175. On `801988f`, the corresponding
direct packet would have preserved lines 350–351 at 2,261 bytes, compared with
570 bytes of actual writer tool output and zero excerpts. Direct transfer of
already-found spans would still have missed occurrence on both date turns.
The scored evidence includes the rubric's oracle packets for comparison.
These offline comparisons made zero provider requests.

## Provider usage

| Stage | POSTs | Function calls | Request bytes | Input tokens | Cached input | Output tokens | Estimated USD |
|---|---:|---:|---:|---:|---:|---:|---:|
| 324d9de full synthesis | 9 | 0 | 173,240 | 37,717 | 0 | 1,494 | $0.0174772 |
| 324d9de date question | 5 | 3 | 26,775 | 4,646 | 1,024 | 198 | $0.0018680 |
| 324d9de reopened follow-up | 5 | 3 | 35,812 | 6,691 | 1,920 | 310 | $0.0025964 |
| 324d9de control synthesis | 8 | 0 | 159,068 | 34,686 | 0 | 1,740 | $0.0166584 |
| 324d9de control question | 4 | 3 | 24,320 | 4,321 | 1,280 | 136 | $0.0015620 |
| **324d9de total** | **31** | **9** | **419,215** | **88,061** | **4,224** | **3,878** | **$0.0401620** |
| 801988f full-history total | 17 | 4 | 205,805 | 43,256 | 0 | 2,336 | $0.0210400 |

The comparable full-history subtotal for `324d9de` was $0.0219416 over
19 POSTs. All 31 incremental POSTs returned usage. Treating all cached tokens
as uncached gives $0.0414292 for the incremental run. Cost estimates use the
standard published rates for the pinned model. [OpenAI API pricing](https://platform.openai.com/pricing/)

The guard reserved $0.4901835 of the $0.50 incremental cap before dispatch.
At the control stop, $0.0098165 remained. The fifth request needed at least
$0.012288 under the guard's framing and output allowances before adding the
body. The shared guard used the previous per-request price headroom, 60,000
request bytes, 2,048 output tokens, and eight requests per question. Duplicate
bodies were rejected within each snapshot. There were zero provider retries
and zero provider calls after the stop.

## Evidence and verification

The private replay directory is
`eval/runs/chronology-324d9de.7DOlTEO2/`. It contains the exact harness used,
the source export checksum, `live/controller-result.json`,
`live/admission.jsonl`, wire files, `offline-retrieval.json`, and
`chronology-evidence-verified.json`. The updated scorer reads both writer
excerpt formats and checks resolved citations against the actual writer
input. The candidate used the previous guarded harness with a second
isolated store, one shared cap and post-reopen citation probes. An initial
local setup reached zero dispatches because reopening cleared the selected
meeting required for synthesis. The recorded run keeps that preflight reopen
separate from live setup.

The offline preflight and retrieval replay passed, as did the desktop
integration suite with the frozen transcript (40 tests) and the 12
HarborPulse Python tests. The harness analyzer reported two brace-style infos inherited from
the previous harness.
