# Scope and requirements

## Product boundary

A personal desktop assistant should capture online or in-person meetings, transcribe them, answer questions about conversations, retain useful understanding across meetings, and eventually suggest actions or consult other applications. The user accepts Windows or Linux as a first platform. Flutter is a candidate UI technology, not a final framework selection. Local and API processing are both allowed according to explicitly selected processing policy.

This pack specifies the **memory subsystem and its integration boundaries**. It does not establish a complete recording strategy, ASR/diarization model selection, desktop distribution plan, integration authorization flow, or commercial product design. Personal use is the initial scope; shared team knowledge, organizational tenancy, and multi-device synchronization are deferred.

## Agreed memory experience

Memory is a background-maintained, linked narrative notebook over searchable source history. It is not restricted to selectively extracted facts, decisions, or tasks. It must preserve reasoning, qualifications, disagreements, tentative ideas, recurring concerns, and connections discovered later.

The main assistant has two semantic tools: `memory.search` and `memory.update`. Each may invoke a specialized Memory agent capable of multiple lower-level calls. The main assistant can also make multiple memory calls for a broader request. Background synthesis is separately scheduled but uses the same maintenance and commit machinery.

Nested pages, cross-links, references to stable sections, and direct source retrieval are supported. Pages are interpretations; original sources remain available under retention policy. Structured decisions and action proposals complement narrative memory, especially when precise dates or external actions are involved.

## Requirements register

| ID | Requirement | Acceptance evidence |
| --- | --- | --- |
| MEM-01 | Recall exact details and paraphrased discussions across meetings. | Exact, lexical, semantic, and cross-meeting fixtures. |
| MEM-02 | Preserve rich narrative context beyond an extraction taxonomy. | Rationale, conditional agreement, rejected-option, and incidental-detail questions. |
| MEM-03 | Distinguish current understanding, historical state, proposals, corrections, and disagreement. | Temporal replay with assertions after each event. |
| MEM-04 | Maintain bounded orientation and expandable topic memory. | Growth tests; every promoted summary retains links to deeper evidence. |
| MEM-05 | Support nested pages and reusable stable page/block links. | Rename, move, split, merge, and redirect tests. |
| MEM-06 | Resolve evidence on update; never fabricate a source. | Explicit-user, evidence-backed, inferred, and unsupported update cases. |
| MEM-07 | Permit iterative investigation at both agent levels within a shared budget. | Trace checks, duplicate-query suppression, cancellation tests. |
| MEM-08 | Preserve source revisions and propagate corrections/deletions. | Dependency invalidation and stale-result suppression tests. |
| MEM-09 | Make committed changes readable before vector/synthesis refresh completes. | Lag injection and direct/text fallback tests. |
| MEM-10 | Keep local/API provider choice independent of data ownership. | Provider adapter conformance and outbound-policy tests. |
| MEM-11 | Support provisional live insights and evolving action suggestions. | Suggestion state replay using mocked integrations. |
| MEM-12 | Evaluate and optimize memory without the rest of the application. | Standalone replay runner, no capture/UI dependency. |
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
