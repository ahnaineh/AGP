# Live meeting insights and action boundary

Status: **live insight direction agreed; detailed state/action contracts proposed**. This application subsystem consumes canonical transcript revisions and [memory](../memory/README.md) evidence. It is separate from memory synthesis and chat compaction.

This is an integration contract and research direction, not a finished notification/UI design. The memory engine can be tested with live transcript events and fake action adapters before capture or calendars exist.

## Live working state

Maintain a bounded rolling context, current discussion topic, provisional narrative, relevant retrieved historical context, and active suggestions through an explicit transcript frontier. Prioritize fresh text and exact reads; do not wait for background synthesis. After a meeting, reconcile the whole discussion and promote supported understanding into durable pages.

## Suggestion identity and lifecycle

Each suggestion has a stable ID, kind, subject, meeting, supporting source revisions, parameters, missing fields, version, evidence frontier, and explanatory text.

Suggested states: `tentative`, `ready`, `needs_details`, `withdrawn`, `dismissed`, `executed`. A ready suggestion can return to tentative or be withdrawn if discussion changes. A dismissed suggestion should not repeatedly reappear unchanged. Material new evidence may justify a revised proposal, visibly distinguished from the dismissal.

Example: Friday proposal -> Monday alternative -> Monday agreement conditional on tests -> wait for client confirmation. Revise one suggestion; do not generate four calendar events. Final meeting review can leave it unresolved. Debounce timing and confidence thresholds are evaluation parameters.

## Historical context insights

A live topic can trigger scoped memory retrieval. Present a note such as “Last week's agreement was Friday; this discussion appears to move it to Monday,” with evidence from both meetings. Do not label every changed plan an error. Possible conflict, deliberate supersession, and an uncertain match are distinct cases.

Limit interruption frequency. A useful suggestion needs relevance to the current discussion, sufficient evidence, and a material benefit. Measure false alerts and repeated notifications, not only detection recall.

## Action execution

Memory stores proposals; the host owns external execution. Default baseline requires a user action on the current proposal version. Approval records the exact parameters/version approved. Immediately before execution, revalidate source eligibility and proposal version. If it changed, do not execute stale approval.

Missing date, timezone, recipient, or event time stays missing. A deadline may be suitable for an all-day task rather than an invented meeting time; the product must offer an explicit choice. “Remind Sarah” does not itself authorize sending Sarah a message. Integration permissions and user intent are checked by the host.

`ActionExecution`: execution ID, suggestion ID/version, approved parameters, authorization provenance, connector, idempotency key, requested-at, status, external object ID, response receipt. States include `pending`, `succeeded`, `failed`, `unknown`. A timeout is unknown until reconciled with the provider, not an automatic retry with a fresh key.

Once executed, revised conversation produces an update/cancel proposal associated with the external object. The memory agent cannot silently undo or modify it. Deleting a meeting does not automatically delete an external calendar event; disclose and handle that through a separate authorized workflow.

## Isolated acceptance cases

Replay proposal/revision/agreement/withdrawal sequences; missing fields; speaker correction; false agreement; overlapping meetings; stale approval; connector timeout; successful action then changed deadline; deleted evidence; dismissal; repeated transcript events; and old-summary/new-live-text disagreement. Fake connectors record attempted actions and must show zero execution from memory synthesis alone.
