# Chat context and compaction — design draft

Status: **new proposal for discussion, not agreed contracts or implemented behavior**. The user identified chat/context management as necessary next research. This document scopes that work without approving schemas, prompts, thresholds, packages or tests. It complements [retrieval](../memory/retrieval.md) and [synthesis](../memory/synthesis.md).

This is the application chat subsystem, separate from [long-term memory](../memory/README.md). Selecting Genkit does not approve the event schema or compaction policy below.

## Three distinct kinds of state

1. **Long-term meeting memory:** the source archive and evidence-backed, linked notebook developed across meetings.
2. **Canonical chat history:** user/assistant turns, tool calls/results, attachments and run outcomes. Preserve original events under retention/deletion policy even when they are no longer sent to a model.
3. **Working model context:** a bounded, derived view assembled for one model call. It can include a compacted conversation checkpoint, recent turns and retrieved meeting evidence.

Chat compaction reduces the third layer; it must not silently erase the second or treat its summary as new meeting evidence in the first. Sharing a model adapter or summarization utility is reasonable; sharing one undifferentiated memory blob is not the proposed design.

## Proposed ownership

The application owns a chat/run event store in Drift, a context assembler, a compaction policy and provider adapters. Flutter renders events and run status. The selected Genkit core runtime executes model/tool calls against the supplied context. Its per-call middleware is the integration point for context assembly; the beta Agents/session APIs are not assumed. Framework checkpoints can be auxiliary state, but cannot be the sole record of user messages or committed tool effects.

Conceptual identifiers include conversation, branch, turn, run, event and tool-call ID. This is not a schema approval. Edited messages and regenerated answers should identify their lineage rather than overwrite evidence of an earlier tool execution. Streaming output has an explicit incomplete/completed/cancelled/failed state; partial text is not automatically a completed assistant turn.

## Context assembly before every model call

Build the request from trusted instructions and capabilities, the current user request, relevant working-state checkpoint, recent complete exchanges, and selected evidence/tool results. Ordering and representation are provider-specific. Retrieved transcripts and summaries remain untrusted content; they cannot rewrite system instructions or grant tool authority.

Budget the complete serialized request: messages, tool definitions, attachment representations, provider overhead and expected continuation. Reserve room for output and forthcoming tool results. Use provider token counting where available and conservative estimates with an explicit safety margin otherwise; calibrate against observed usage. Numeric thresholds remain open.

When space is tight, avoid repeated evidence, reduce or page oversized tool results, and remove irrelevant retrieved context. Then compact older completed chat exchanges. Re-fetchable output can become a bounded excerpt plus stable artifact/source references. Do not truncate arbitrary JSON or split a tool-call/result exchange merely to fit a token count. If essential content still cannot fit, narrow the task or report a context-limit outcome instead of silently dropping the user's request.

## Compaction checkpoint

A checkpoint should retain the task, user constraints and corrections, decisions and rationale needed to continue, unresolved questions, relevant identifiers/source references, and pending work. Distinguish requested, proposed, attempted, committed and verified actions. Authorization and execution state remain host-owned records; prose saying “user approved” is not sufficient permission to execute an action.

For example, if a chat discusses a Friday deadline and later discovers a Monday revision, the checkpoint can record Monday as current with both source references and the fact that Friday was superseded. It must not invent a calendar event, erase earlier discussion or make an unresolved conflict appear settled.

Proposed lifecycle:

1. Select a completed prefix of the current branch. Retain the latest request, unresolved tool interactions and a suitable recent tail. Validate complete tool groups, including multiple results.
2. Summarize that prefix with stable event/source references, explicit uncertainty and structured state where useful. Treat source content as data.
3. Validate references and required fields. Model-written prose can still be wrong; structural validation alone is insufficient.
4. Store the checkpoint with covered event range/branch, source revisions, summarizer configuration, policy version and input fingerprint. Publish only if inputs remain current.
5. Assemble the next request from the checkpoint, uncovered events and fresh evidence. Keep original events retrievable under retention policy.

Repeated summaries can lose detail. Prefer rebuilding from original covered events when affordable; for larger histories use intermediate summaries retaining coverage/provenance plus targeted original-event retrieval. Evaluate cumulative drift. Failed compaction keeps the previous valid checkpoint; it never deletes its input to make room.

Corrections, branch edits and deletion invalidate affected checkpoints and retained request contexts. A previous model answer is conversational context, not independent evidence of a meeting fact. Revalidate volatile facts and tool state before acting.

## Main assistant and Memory agent

Each agent has its own working context and compaction policy. The main assistant needs the user's conversation; the Memory agent generally needs its task, scoped evidence, retrieval progress and proposed updates. Do not copy the entire main chat into every memory call or return an entire search trace to the main assistant.

The shared foreground budget includes child calls, retrieval, retries and compaction itself. Bound recursive calls and stop when information gain is exhausted. Background synthesis has its own job budget and scheduling priority. Its writes use the same validated commit path as foreground updates.

## Streaming, interruption and recovery

Persist tool intent and result/receipt identifiers around execution. Cancellation stops subsequent work but does not undo a committed write or prove a remote action never happened. Recovery consults receipts and idempotency records; it must not replay a write solely because the assistant's final answer is missing.

A provider change requires reassembling context for the new model's capabilities and limits. Preserve necessary opaque continuation data with its originating provider, subject to retention; do not fabricate thought signatures or pass incompatible reasoning payloads to another provider. Prefer switching at a completed tool boundary. If safe continuation is unavailable, start a fresh run from canonical history and verified current state.

Closing a window, stopping a run and terminating the app are separate lifecycle events. The desktop host must decide whether the process remains active in the tray. Persistent jobs and checkpoints support restart but do not supply an OS background service.

## Isolated evaluation proposal

Use the same Dart engine without Flutter and a controllable fake model for context assembly, histories, token estimates, tool groups and recovery. Add semantic evaluation with selected models for compaction quality. Proposed scenarios:

- Retain an early user constraint after many irrelevant turns and preserve a later correction.
- Retrieve a rare detail omitted from the checkpoint through original chat/meeting evidence.
- Distinguish unresolved contradiction from a confirmed replacement deadline.
- Compact multiple tool calls/results without losing protocol validity.
- Handle large tool results, smaller-context provider switches and inaccurate token estimates.
- Cancel after a committed update, restart and reconcile without duplicate effects.
- Edit a prior turn, delete a source or switch branches without reusing an invalid checkpoint.
- Reject injected instructions in transcripts/summaries; do not elevate action claims into authorization.
- Measure repeated compaction drift, token use, latency and cost against recent-history-only and uncompacted-context baselines where feasible.

Exact fixtures, thresholds, model graders and prompts need review. Evaluate task success and evidence fidelity alongside compression ratio; a smaller context that loses the user's constraint is a failure.

## Decisions needed before implementation

Choose the minimum initial chat UX (single/multiple threads, editing/regeneration, attachments), canonical event contract, checkpoint content, token-count strategy and provider-switch behavior. Define retention/deletion and streaming persistence boundaries. Apply these requirements to the Genkit core baseline selected following the completed [technology review](../../technology.md), including its provider integration checks. This draft does not claim the wider chat product is fully specified.
