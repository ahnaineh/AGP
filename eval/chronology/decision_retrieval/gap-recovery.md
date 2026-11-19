# Recovering missing decision evidence

In the recorded follow-up, the investigator searched for the original HarborPulse target, received three windows and finished immediately. Only the calendar window reached the writer. Its two selected sentences both came from line 171. They establish that December 18 was on the internal calendar and invitations had not been sent. They leave the proposed public format and the replacement unexplained. [Recorded dispatches and released answer](../run-2744a41.md)

## What changed in the normal request

The first eligible named-decision search identifies which delivered windows matched initial or replacement wording. The review asks the investigator to check the original terms, the replacement terms and changed scope against the originals it plans to hand off. One window can carry both cues. A missing cue describes the ranker. Mixed terminology and parallel events still require reading the originals.

A delegated investigator can open a different notebook citation, expand near a qualifier, or call the existing passage search with new local wording and an optional `outside_passage_id`. That option excludes intersections with one opened span in the same source revision in both lexical and notebook results. It leaves nearby but overlapping evidence to ordinary search or expansion. Neither a stale handle nor an unopened notebook citation can select the excluded span. The pivot is available independently of named-question recognition. It consumes an ordinary model-requested tool call. There is no automatic retry, model dispatch or query encoder.

The child can report missing initial terms, replacement terms, changed scope or event year in its existing four-item open-question list. The writer sees those labels alongside the selected exact originals. The host preserves applicable limits on release even when it replaces the writer draft with selected statements. A named decision investigation that stops without a review or previous open questions gets an explicit coverage uncertainty. Review labels convey limits. They never grant citation rights. A model reporting no gaps can still be wrong.

In a long synthetic record, repeated background sentences filled the statement offer before decision sentences from a retrieved excerpt were offered. The writer now receives one selectable ID per equivalent statement within each excerpt. Quote, event, interpreted date, status and local record anchor all participate in equivalence. Distinct source excerpts keep their own IDs. Final selections still use the normal six-statement ceiling and exact-span reopens.

## Fixed-budget comparison

The test copies the same full and pre-retrospective preflight memory databases used for the 2744a41 replay. It opens a separate chat store for an adjacent named occurrence question, closes and reopens that store, and asks “Was that the original target?” The fixture uses a failed preceding turn to supply just the question. It does not replay the historical writer output or dispatch to its provider.

Each arm permits five model calls, 40 combined tool and internal operations, zero encodings and three hits per search. Every arm used five calls and three model-requested tools, including delegation. The writer and investigator are scripted. The first child search uses the recorded query `original target HarborPulse`. The repeat arm issues it twice. The other arms issue `December eighteenth demonstration public target`, an authored query combining a local date from the calendar with event and scope wording. One of those arms also supplies the calendar handle as the exclusion. The scripted child chooses passages containing known benchmark phrases and the writer chooses actual offered statement IDs. This tests delivery and release under controlled choices. It does not measure how often a model will discover that query or choose those passages independently.

| Snapshot | Second search | Retrieved UTF-16 windows | Child handoff | Writer selection | Internal operations |
| --- | --- | --- | --- | --- | ---: |
| Full | Repeat | 19422–20110, 29880–30547, 88732–89452 | First window | 1 calendar statement | 18 |
| Prefix | Repeat | 19422–20110, 29880–30547, 84738–85458 | First window | 1 calendar statement | 18 |
| Full | Reword, with and without exclusion | 6120–6832, 39891–40539, 100103–100823 | First two windows | 6 statements | 20 |
| Prefix | Reword, with and without exclusion | 6120–6832, 39891–40539, 89315–90035 | First two windows | 6 statements | 20 |

The repeat rows also give the first search results for all arms on the corresponding snapshot. Offsets are half-open in revision 1. Both reworded arms delivered the proposal in lines 53–55 and the planning discussion through line 350. The writer released the public-date question, the tentative site-walk window with possible headcount restrictions, the unconfirmed initial target, the proposed January 15 replacement, the access/readiness/venue conditions and the restriction on announcements and invitations. The third retrieved window reached neither writer. Every released excerpt reopened exactly.

Rewording accounted for the frozen-store improvement. Exclusion did not improve either frozen top three. The retrieved replacement ended before line 351's explicit supersession and safety/permits/equipment qualification. The released evidence retained the tentative wording and left the year unresolved. Neither answer establishes a completed event, its year or a confirmed final guest policy. Both questions here concern the changing plan; the prefix does not exercise occurrence release.

## Independent controls and limits

- In the North viaduct history, a calendar listing provided the local permit name. Searching outside it delivered an initial public scope, an engineer-only conditional replacement and a parallel inspection. The child handed off the calendar and two relevant spans. The writer selected all three, including the inspector condition. In the Elm turbine history, the parallel backup trial had a changed date but the requested trial had no replacement in the fixture. Two relevant originals reached release, with replacement terms and changed scope explicitly unresolved.
- In the Linden intake history, the named ranker identified initial wording only. The investigator opened a notebook lead for the changed audience. The original explicitly linked the local and formal names and preserved the referral and consent conditions. Both original statements reached release. An unopened notebook handle failed as an exclusion in a separate control.
- Immediate settlement on one listing without a review completed within four model calls and disclosed unassessed coverage. The desktop controller tests also exercise a reopened request with a deliberately misleading parallel-event delegation. The saved reply retains the explicitly reported replacement gap and the exact requested-event span.
- Fixed scripts supply the subject judgments in these controls. A lexical match, a shared date or a notebook heading cannot independently resolve aliases or parallel events. The unchanged scan, context and handoff budgets can exclude useful windows. An investigator can still stop early or misjudge completeness, and a writer can select fewer facets than were handed off.

## Reproduction

From the checkout root, with the cached Dart dependencies and saved preflight directory:

```bash
export AGP_FROZEN_PREFLIGHT="$(realpath eval/runs/chronology-2744a41.1QPjgab2/preflight)"
(cd packages/agp_agent && dart test test/src/child_citation_test.dart -r expanded)
(cd apps/agp && flutter test --no-pub test/desktop_notebook_investigation_test.dart)
```

The six frozen cases print both retrieval batches, child references, selected statements, released text and operation counts. Without the environment variable, the independent regressions still run. SHA-256 for the source databases was `b54b13cb135a6f3d1043c7f862423921a6834f505667f70dd1d344dc53162786` (full) and `e4ad88d6d1746e9c10ea32dd680d9f967b845480895a65693d2e0af59d7189be` (prefix) before and after copying.
