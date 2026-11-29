# Decision briefs from ordinary chat

A question asking for the current decision, what changed and who owns it can now produce a brief on the first Send. The brief compares eligible opened originals, shows who owns the decision when supported, and states any remaining gaps. The existing Sources button opens the exact spans for the current decision, the earlier plan and the owner.

## Matched first-Send observations

The base is PR43 at `c0ffa2e053bfcfcfcfd7f50b68ac6a2f39928488`. Both runs used the production Flutter composer and Send action with synthetic transcripts, a scripted HTTP transport and the same tool choices and writer selections. The [fixed cases](scorecard-selection.txt) count deterministic acceptance checks. These samples share fixtures and do not estimate user-wide accuracy or substitute for independent holdouts.

| Stratum | PR43 | Candidate | First failure on PR43 |
| --- | ---: | ---: | --- |
| Simple lookup and decoy | 4/4 | 4/4 | None. Both exact picks delivered the right time and both decoy picks abstained. |
| Multi-meeting field selection | 6/6 | 6/6 | None under the established field-selection contract. This control preserves supported fields and identifies gaps when the writer selects the old room or omits the approver. |
| Correction and as-of | 4/12 | 12/12 | Publication. The same opened originals could yield a future room early or the prior room after the move. Unknown boundaries and same-day corrections lacked a qualified release. |
| Scoped follow-up | 2/17 | 17/17 | Seven variants first exposed a saved value on the wire. Eight withheld the value but omitted scope clarification. Both legitimate current and previous recalls passed. |
| Missing fields and conflict | 6/12 | 12/12 | Publication. Six cases without the record argument picked a single time and missed the disagreement and other field gaps. |
| Decision brief | 0/3 | 3/3 | Publication. The earlier selection escaped as the answer despite the newer decision and the owner evidence or gap being available. |

The decision briefs returned **3/3 first-Send answers** with the operative value, the prior value, and the requested owner or gap. The candidate reopened eight exact spans after restart across the three Sends. PR43 reopened three, each for the earlier plan. Both heads made four mock requests per brief. Candidate inputs totaled 36,453–36,787 UTF-8 bytes per Send versus 36,329–36,655 on PR43. On the straightforward Sable lookup, both heads made four mock requests for each positive pick. The two phrasings used 32,890 → 33,268 and 32,905 → 32,905 serialized input bytes. Bytes include full request envelopes and repeated context. Live tokens, latency and billed cost remain unmeasured.

## One difficult Send

> What is the current decision for Larch ferry inspection, what changed from the earlier plan, and who owns it?

The same writer selected the Birch booking on both heads. The controlled clock was January 5, 2099.

| PR43 visible answer | Candidate visible answer |
| --- | --- |
| Quoted the Birch booking, reported an ownership gap and could not verify current status. | “The record confirms the move to Room Ash (effective January 4, 2099).” “Rina owns the Larch ferry inspection.” “Earlier plan for the requested location: Room Birch.” |

The test clicked **Sources (3)** after controller reopen and opened the move notice `update@1[0,91)`, the ownership line `update@1[92,129)`, and the earlier booking `earlier@1[0,51)`. It compared each visible excerpt to the exact UTF-16 slice. PR43's **Sources (1)** opened the earlier booking.

## What the controls isolate

- **Scope**. The host checks the current user turn against the adjacent, persisted recall slot. Exact implicit references can continue a live slot after restart. An ambiguous switch triggers a local clarification before the chat, delegated search, writer or synthesis receives the value. The positive wire controls also cover authorized direct and delegated recall, overlapping scopes and corrections, opt-out, and Forget.
- **Publication**. When the opened records and requested field bind to one event, the same conflict and supersession checks apply to typed claims and the statement-ID and source-reference paths. A writer's omission or selection cannot settle a dispute. The brief uses the same comparison to show a unique operative field and its supported predecessor. Missing or competing predecessors produce a gap.
- **Validity**. Calendar-day lookups use UTC. A dated change can be effective before its recording day. Undated assertions use recording day as the earliest supported day of an explicit as-of lookup. Unknown or invalid explicit change dates cannot supersede an assignment. The release retains the original date wording and exact citation. Unresolved user date expressions ask for a year or date.
- **Retrieval overhead**. A measured shadow call to the existing lexical passage search with the full chat question and a top-three limit returned both required original windows for all three briefs on both heads. These are small workspaces. A simple retrieval + one writer design would make one model request after this search. That request count is by construction. Writer correctness, tokens and latency for the simpler design were not measured.
- **Oracle handoff**. On independent holdouts, send the exact revision-checked original spans through the same writer and publication gate, with no expected values or answers in its context. Compare it with top-k lexical search plus the same writer and the ordinary agent path. Hold provider, model, budgets, clock and snapshot fixed. Log first failure at routing, ranking, exact opening, writer handoff, release or citation reopening. A lexical miss with an oracle success isolates evidence availability. An oracle failure points downstream. If shorter and agent paths both succeed, compare tool requests, provider-measured input/output tokens, and latency before attributing value to extra agent rounds.

## Replay

Run from `apps/agp` after restoring dependencies.

```sh
flutter test --no-pub --reporter expanded test/desktop_pr43_boundaries_test.dart
flutter test --no-pub --reporter expanded test/desktop_pr43_boundaries_test.dart --plain-name 'decision brief'
```

To reproduce the baseline, copy the same test file into a checkout of the PR43 SHA. Its final assertions intentionally fail for the reported regressions. The replay logs display offered statements, the visible answer, serialized input bytes, reopened ranges and UI clicks. Separate desktop controls exercise the same-name decoys, exact reopening, stale evidence, ownership gaps, authorized direct and delegated recall, and recorded history. Scripted pause/reopen/Continue traces recorded zero requests during pause/reopen and three after Continue on both heads. The candidate ran focused verification after the milestone changes.

No paid provider dispatch or billing retry was made. Autonomous model routing, retrieval, writer reliability, live tokens and cost remain open. Independent holdouts were not used.
