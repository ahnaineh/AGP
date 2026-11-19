# HarborPulse deadline and partial investigation evidence

## What the frozen run establishes

The desktop set one 90-second deadline when it started the assistant. The writer and its investigator shared that deadline and the eight-call budget. The provider adapter also had a separate 90-second timeout per HTTP request. The frozen follow-up reached six admissions. Dispatch 5 delegated the reopened question, dispatch 6 requested a passage search, and dispatches 7–9 requested the three expansions. Dispatch 10 contained the search result and all three expansions in the investigator's tool history.

The desktop deadline cancelled the Genkit request and the linked investigator. The adapter marked attempt 6 as cancelled and retained its reservation. The export has no verified response or usage for dispatch 10 and no writer dispatch after it. It does not give elapsed time for each request. Before this change, only a successfully completed investigator could hand references to the writer. The desktop saved only the failed terminal status for this run. The earlier `child_unread_evidence` failure remains a separate case. [Frozen run](run-6b9594f.md) · [Frozen wire and journals](run-6b9594f-evidence.json.gz)

## Desktop behavior

A deadline still ends the turn as failed. When the current investigation opened bounded original passages before the deadline, **Partial investigation evidence** appears under the timeout. Choose a passage to see its exact source revision and verbatim UTF-16 span. The same controls are available after restarting AGP. The reader verifies eligibility again at each open.

The investigator collects passages only after the memory tool returns and its result passes the context bound. It keeps up to eight distinct spans, preferring a wider span when it fully covers an earlier span from the same revision. The desktop rereads each candidate and checks its bytes and generation under the archive publication fence. The chat store commits the reference event and failed status together under the current branch, writer, and cancellation fences.

The reference event holds source IDs, revisions, generations, offsets, and policy version. It carries no excerpts, notebook text, draft answers, provider state, or continuation checkpoints. Later requests can see the failed turn's question and status through ordinary chat history. The partial references are for desktop inspection. Explicit cancellation, stale context at commit, and unopened leads produce no reference event. After publication, a changed revision, exclusion, deletion, or policy change makes an affected passage unavailable at open time. Turn deletion removes its reference event. A process that exits before publication leaves recovery to the existing interrupted-run behavior.

The adapter now limits each desktop POST to the time remaining under the shared deadline or its own timeout, whichever is shorter. It denies admission when the time has already elapsed at the dispatch fence. A reservation synchronously recorded before expiry remains accounted for. The adapter keeps the existing output, byte, and call limits and makes no latency estimate or automatic retry.

## Offline demo

From `apps/agp`, using cached dependencies:

```bash
flutter test --no-pub test/desktop_deadline_evidence_test.dart
```

The desktop-shell test opens two independent culvert-inspection excerpts, holds the investigator reply past a test-only deadline, confirms HTTP abort, then closes and reopens the real stores. It checks the timeout label and clicks a passage chip to verify the exact excerpt in the dialog. Further cases cover unopened leads, a rejected draft, explicit cancellation during the provider call and at commit, freshness changes during execution and after reopen, and isolation from a later provider request.

To run the frozen case too, point `AGP_FROZEN_CHRONOLOGY_RUN` at the saved `chronology-6b9594f.*` directory containing `original.txt` and `live/full/memory.sqlite`. The test copies the archive, checks the original hash, reconstructs the frozen prior failed turn, and replays dispatches 5–9 with current runtime handles. It holds dispatch 10 until abort and reopens all three passages from disk. The three spans match the frozen wire output and source text byte for byte: `[18706, 20826)`, `[39600, 41720)`, and `[99403, 101523)`.

## Limits

The three spans include the replacement discussion, later authorization, and a later mention of the December 18 target. The initial proposal at lines 53–55 is outside them. The replay verifies availability and provenance. It does not complete the chronology answer, verify model interpretation or provider latency, or add evidence to already-failed historical runs. A newer build is needed to read the reference event once it has been written. The chat SQL schema is unchanged.
