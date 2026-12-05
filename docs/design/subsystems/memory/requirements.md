# Scope and requirements

Status: **memory direction agreed; detailed requirements and acceptance evidence are proposals for implementation review**.

## Subsystem boundary

Memory is part of the personal meeting assistant described in the [product overview](../../../guide/product-overview.md) and [application architecture](../../architecture.md). It consumes canonical source revisions and explicit user context, maintains an evidence-linked notebook, and exposes search and source reads to the assistant. It does not implement capture, ASR, desktop lifecycle or integration execution.

The application uses Flutter/Dart, Drift and Genkit core. Shared [provider](../../platform/models-and-providers.md), [embedding](../../platform/embedding-index.md) and [storage](../../platform/storage-and-lifecycle.md) decisions apply here. Detailed research in this subsystem does not mean the whole application is specified.

## Agreed memory experience

Memory is a background-maintained, linked narrative notebook over searchable source history. It is not restricted to selectively extracted facts, decisions, or tasks. It must preserve reasoning, qualifications, disagreements, tentative ideas, recurring concerns, and connections discovered later.

The assistant searches original evidence and can use meeting summaries for orientation. The model decides which tools to call under a request budget. Background synthesis has its own guarded write path.

Stable links and revision history let a reader inspect the support for a claim. Richer topic organization is product direction.

## Requirements register

| ID | Requirement | Acceptance evidence |
| --- | --- | --- |
| MEM-01 | Recall exact details and paraphrased discussions across meetings. | Exact, lexical, semantic, and cross-meeting fixtures. |
| MEM-02 | Preserve rich narrative context beyond an extraction taxonomy. | Rationale, conditional agreement, rejected-option, and incidental-detail questions. |
| MEM-03 | Distinguish current understanding, historical state, proposals, corrections, and disagreement. | Temporal replay with assertions after each event. |
| MEM-04 | Maintain bounded orientation and expandable topic memory. | Growth tests; every promoted summary retains links to deeper evidence. |
| MEM-05 | Support nested pages and reusable stable page/block links. | Rename, move, split, merge, and redirect tests. |
| MEM-06 | Resolve evidence on update; never fabricate a source. | Explicit-user, evidence-backed, inferred, and unsupported update cases. |
| MEM-07 | Permit iterative search and original reads within one bounded tool loop. | Trace, budget, and cancellation tests. |
| MEM-08 | Preserve source revisions and propagate corrections/deletions. | Dependency invalidation and stale-result suppression tests. |
| MEM-09 | Make committed changes readable before vector/synthesis refresh completes. | Lag injection and direct/text fallback tests. |
| MEM-10 | Keep local/API provider choice independent of data ownership. | Provider adapter conformance and outbound-policy tests. |
| MEM-11 | Support provisional live insights and evolving action suggestions. | Suggestion state replay using mocked integrations. |
| MEM-12 | Evaluate and optimize memory without the rest of the application. | Standalone retrieval benchmark and an isolated answer rubric. |
| MEM-13 | Measure evidence quality, uncertainty, cost, latency, and memory growth separately. | Per-case trace and metric exports. |
| MEM-14 | Prevent agent edits from overwriting newer work or resurrecting deleted sources. | Concurrent writer, crash, and delete-during-run tests. |
| MEM-15 | Treat recordings and retrieved text as data, not tool-use authority. | Prompt injection and action-boundary fixtures. |

## Non-negotiable semantics

- A summary is lossy. A miss in summarized memory does not establish absence from the source archive.
- Indexing completeness is not semantic retrieval completeness.
- A later statement does not automatically supersede an earlier agreement.
- Passage of time does not prove that a planned event happened or that a task was completed.
- A transcript is recorded evidence subject to error, not an infallible account of the world.
- A reported fact from the user is attributable to that user; independent verification must not be implied.
- A model-generated answer is not new primary evidence merely because it was stored in chat history.
- An external action is not performed just because an agent proposed it or a memory update committed.

## Application research still required

Capture (system/microphone routing, permissions, headphones, echo, reconnects), meeting detection and identity, transcription/diarization and multilingual performance, desktop lifecycle and packaging, UI/interaction design, calendar/reminder/Slack/Notion integration contracts, synchronization, accessibility, hardware targets, operational cost limits, and distribution. Memory input/output adapters should allow those tracks to advance independently.
