# Final writer boundary evaluation

At `90550ee`, the advertised statement-ID protocol allowed the final writer to select evidence for **one of six scored facets** in the exact `ff23f01` handoff. A cap-only experiment made all six selectable and releasable as attributed quotes. Neither arm could verify the event years from the handed-off originals. The historical writer had no verified response, so its autonomy, selection quality and answer remain unmeasured.

The production follow-up compares inline statement marks at 8k with both historical arms on the same frozen inputs. [Compact desktop results](compact.md)

## Recorded input and evidence available

Request 6 was admitted and its response remained unverified at the desktop deadline. The worker verifies the recorded 13,411-byte request, five earlier response bodies, published evidence, frozen rubric and scorer, original transcript, archive and each statement digest. It reruns the five verified outputs locally, rebinding invocation-local passage and citation handles, and checks the full regenerated final request against the capture after removing only invocation-bound IDs. Every one of the five recorded spans opens verbatim from the copied revision-1 archive through both the bounded original read and the saved-citation reader. Only two originals reached request 6. All offsets are half-open UTF-16 code units. [Historical run](../seeded_followup/run-ff23f01/report.md)

| Writer original | What it supports |
| --- | --- |
| `[18767, 20887)` | Lucas kept **December 18** as the first internal demonstration target and had sent no invitations or announcements. |
| `[39322, 41441)` | Lack of field permission made December 18 unrealistic for a **public demonstration**. The team replaced it with a **tentative January 15** target, a small site-walk window with a possible strict headcount and no confirmed public event. December 18 was superseded. The later target depended on safety, permits and tested equipment. |

Together these originals support that the tentative January date replaced the December date and changed the planned format. The public framing of December 18 comes from the discussion that it was unrealistic as a public demonstration. The dedicated initial public proposal at `[6248, 6711)` reached the investigator and reopened as a partial. It was absent from the writer handoff. The exact writer request also contains untrusted notebook orientation and child prose. Neither supplies original support for the occurrence mentioned there, and neither handed-off excerpt explicitly gives a year or links a date to a dated record. The frozen full-history rubric still requires December 18, 2026. This boundary cannot supply that year, a year for January 15, or verified occurrence.

The offline evidence-availability upper bound is **6/6 decision facets**, with no source-backed year credit. The scorer measures the first target, public framing, replacement target, reduced scope, supersession and conditions against literal cited statements in released text. It does not infer semantics from arbitrary prose.

## Release controls

All drafts pass through the production Responses adapter, writer parser, statement release, citation validation, desktop persistence and citation reopen. The complete control chooses every available keyed statement up to the six-selection cap. The synthetic histories come from the earlier decision-retrieval study. Routine inventory lines were added ahead of both decisions to create competing statements without changing the decision or distractor text. [Decision histories](../decision_retrieval/histories.txt)

| Case | Source-backed facets | Baseline released | Candidate released | Offers baseline → candidate | Request bytes baseline → candidate |
| --- | ---: | ---: | ---: | ---: | ---: |
| HarborPulse | 6 | 1 | 6 | 18 → 46 | 13,411 → 17,690 |
| Maple launch | 4 | 1 | 4 | 29 → 38 | 13,040 → 14,294 |
| Cedar trial | 4 | 0 | 4 | 29 → 38 | 13,040 → 14,268 |
| Finch exercise | 4 | 1 | 4 | 30 → 38 | 13,136 → 14,256 |

- An unrelated calibration cancellation, delivery and purchase each received a valid citation and were released as irrelevant quotes. The conditional Finch fallback was also released verbatim with its condition. All score zero decision facets. Citation integrity does not establish relevance.
- An injected unsupported year and occurrence claim left the release byte-identical to the complete control in all eight case/arm pairs. Explicit years in the selected Maple and Finch originals survived. The yearless Cedar first target remained yearless.
- Empty evidence produced abstention with no saved citations in all eight pairs. A foreign statement ID failed with `unread_evidence` in all eight pairs.
- Production still appends the child’s decision-coverage caveat in these runs. The recorded child omitted `open_questions`, so the runtime supplies `decision_coverage` for the named investigation and the writer carries it through publication. The experiment preserves that behavior. The released text is a set of source quotes, with the change and its qualifications visible. [Per-control results](results.json)

## Cause and bounded experiment

The child-result cap is **8,000 characters**, including both excerpts, the child finding, citations and each offer’s JSON. The baseline handoff is 7,939 characters. The statement generator ranks recognized statuses and interleaves the two excerpts. The writer drops each next offer that would cross either the child-result or total-context limit. At 18 offers this is below the separate 48-offer ceiling. In a disposable export, the experiment passes **12,000** only at the desktop assistant invocation. The same request fields and originals survive normalization, with the offer list as the only content difference. The HarborPulse handoff grows to 11,938 characters. The 48-offer, 32,000-character context, six-selection and 60,000-byte provider bounds remain in force. The larger packet improves selection availability in these four histories and increases request size. It could still omit relevant statements in longer or more crowded handoffs. No production file was changed. [Offer budgeting](../../../packages/agp_agent/lib/src/assistant.dart) · [Statement ordering](../../../packages/agp_agent/lib/src/temporal_release.dart)

## Reproduce

Use Python 3.12+, Flutter, offline dependency caches, and the preserved private `ff23f01` run directory. Its `live/` must contain `original.txt`, `desktop/memory.sqlite`, `wire-06-input.json` and `wire-01-output.json` through `wire-05-output.json`. Raw requests remain in that private directory. The published redaction alone cannot reproduce the full request. The launcher creates disposable exports of `90550ee` and denies HTTP sockets during replay.

```bash
saved=/dev/shm/harborpulse-seeded-ff23f01.Kg2ODvdj
output=$(mktemp -d)/results.json
python3 eval/chronology/writer_boundary/run.py "$saved" "$output"
diff -u eval/chronology/writer_boundary/results.json "$output"
```

This tests availability and release under scripted selection using the advertised statement-ID protocol. The legacy replay-only temporal reply format is outside this evaluation. It does not measure live model selection, upstream retrieval or synthesis quality, live deadline behavior, provider receipt, or the full-history grading rubric.

## Isolated one-request path

The optional preflight takes only the exact request and the historical admission-guard source, checks both digests, and exercises one admission with sockets disabled. It does not stage any rubric, control selections, archive or scorer in the dispatch workspace. It reserved **$0.0148975** against the historical aggregate for the offline preflight. No provider was contacted.

```bash
python3 eval/chronology/writer_boundary/one_request.py \
  "$saved/live/wire-06-input.json" "$saved/adapter/historical_guard.dart"
```

For a separately authorized observation, a caller can stage the same digest-pinned wrapper and guard in an empty private directory and invoke `sendPinnedWriter` once. Authorization, a freshly reconciled aggregate reservation held against concurrent admissions, and a caller-supplied credential are prerequisites. The guard pins endpoint and profile, journals admission before transport, caps the phase at one POST, and validates the response meter. There are no follow-on calls or retries. Preserve an unverified outcome and its reservation if transport fails. A completed final assistant message from the guarded output can be evaluated offline with `run.py "$saved" NEW_RELEASE_JSON --writer-reply "$guarded_output"`. This mode rebinds recorded offer IDs only after verifying regenerated offers and captures the production release and reopened citations. It carries no control selections or scoring key and exits before grading. A reply requesting further tools leaves the one-request study without a final answer.

No live request, current spend reconciliation or credential access was performed for this evaluation.
