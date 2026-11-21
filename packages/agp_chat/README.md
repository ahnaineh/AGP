# AGP durable chat

`agp_chat` is a pure Dart/Drift chat journal with transactional projections in a
**separate SQLite file**. It has no dependency on `agp_memory` or `agp_agent`.
Appending chat progress cannot advance a memory semantic sequence. This implements
a bounded persistence foundation from the [chat design proposal](../../docs/subsystems/chat/context-and-compaction.md);
it does not turn the rest of that proposal into a contract.

## Implemented scope

- Multiple conversations, each created with one initial branch. The branch is
  the history scope. Forking, editing, regeneration and retention scheduling are
  outside this package's current scope.
- Sealed, typed event payloads covering conversation creation, atomic user
  submission/queued run, run status, assistant text chunk, tool intent, dispatch
  state, tool receipt, turn deletion, redacted tool receipt and meeting activity.
  `submissionId` is the user-turn identity. `runId` identifies its response. Text chunks
  remain partial unless the run succeeds.
- Global SQLite AUTOINCREMENT replay cursor; branch-filtered, ascending pages of
  1–1000 events. Gaps are permitted. Conversation/branch heads contain the latest
  sequence and an event-count version. Every event advances both heads in the
  same transaction as its projection. This cursor is unrelated to memory order.
- `submit` compares the expected branch version and atomically persists the user
  turn plus its queued run. A duplicate `(branchId, submissionId)` with identical
  run ID/text returns the original run, even with an old version; changed content
  conflicts. IDs are caller-supplied and must be stable across submission retries.
  Only one queued/running/cancelling run is permitted per branch. Progress writes
  use the exclusive writer fence instead of a separate expected head version.
- One durable attempt per run (number 1), recorded on start; no retry/resume API.
  Attempt and run statuses are updated atomically. Queued cancellation creates no
  attempt. Cancel on a terminal run is an idempotent no-op.
- A persistent database identity and owner epoch fence every mutation, including
  dedupe paths. `acquireWriter` explicitly replaces the owner; it is not a lease
  or a liveness detector. Tokens can be used across connections to the same DB.
  Another DB with the same owner/epoch rejects them. Takeover must be coordinated
  by the host. It cannot fence an external side effect already in flight.
- Tool intent has a globally unique operation ID and a unique `(runId, callId)`.
  Exact active-run intent retries dedupe. A dispatch reservation can be granted
  only once. An operation retains its reservation after cancellation/failure.
  Receipts require matching run/operation IDs, a prior reservation, a globally
  unique receipt ID, an outcome and bounded result JSON. Exact receipt retries
  dedupe; conflicting receipts fail. Receipts can reconcile terminated runs and
  do not change the run's terminal status.

Expected lifecycle conflicts throw `ChatConflict`; malformed inputs throw
`ArgumentError`. SQLite uniqueness/constraint and I/O errors propagate. A caller
must not interpret an exception from a dispatch reservation as permission to
perform the effect.

## Startup, cancellation and dispatch protocol

1. Open a dedicated chat path; acquire a writer only when this host owns startup
   or intentionally takes over. Opening/closing alone does not change run state.
2. Explicitly call `recoverInterrupted(writer)` **before scheduling work**. Older
   running/cancel-requested runs and attempts become `interrupted`; queued runs
   remain queued. Pending cancellation is retained. Older/terminal unresolved
   reservations become `unknown`. Current-owner active work is untouched.
3. Report `reconciliationOperationIds` to the user/host. Repeating recovery adds
   no events once statuses are current, but still returns unresolved IDs. Never
   retry those operations or interrupted runs automatically.
4. Start a queued run. Persist assistant chunks at host-chosen bounded boundaries.
   Persist `ToolIntended`, then **await successful `reserveDispatch` commit before
   dispatch**. Only that first success is a local dispatch permit. The external
   adapter must carry the operation ID to its idempotency/receipt system.
5. Record a correlated `ToolReceipted` from verified adapter evidence. If transport
   outcome is ambiguous, call `markDispatchUnknown`. Reconcile through the backend
   or require manual investigation with the operation ID. This package neither
   queries backends nor verifies receipts nor clears reservations for retry.
6. Cancellation immediately blocks starting further chunks/intents/reservations.
   Running work becomes `cancelRequested`; the host stops execution and finishes
   as `cancelled`. Already reserved work can still complete: cancellation and
   writer takeover cannot retract the local permit or undo a committed effect.
   Even an intent without a reservation cannot dispatch after cancellation.
   A successful terminal run requires receipts for all its tool intents.

There is deliberately no distributed transaction with meeting memory or external
tools, and **no exactly-once memory-effect guarantee**. A crash after reservation
but before dispatch is conservatively ambiguous, just like a crash after the
effect but before receipt. Both retain the operation ID. Recovery must not infer
an effect from assistant prose or the absence of a final answer.

## Storage and payload contract

SQLite schema version 4 and event payload version 1 are separate. The private
Drift `GeneratedDatabase` uses explicit SQL migrations, no generated schema or
build-runner step. The v1 migration preserves journal contents and adds the
deletion flag and indexes for bounded context reads. Schema v3 adds the
continuation projection and indexes for meeting activity. Schema v4 adds
context withholding for private turns. `PRAGMA application_id=0x41475043`
identifies this database.
Foreign nonempty/versioned databases and unsupported schema versions fail closed;
unknown event types/versions fail replay. Future schema changes require explicit
migrations; none are silently inferred. Tests check that rejecting a foreign
memory-shaped DB preserves its data and schema version.

Mutations begin by locking/checking the persisted writer fence, then commit event,
projection and head changes in one SQLite transaction. Foreign keys, a 5-second
busy timeout and `synchronous=FULL` are enabled. SQLite's default rollback journal
is used; no distributed filesystem or power-loss fault injection is claimed.
Independent file connections are tested; separate operating-system processes and
Windows execution await CI/host verification. There is no timestamp ordering,
reactive watch API, projector rebuild API or background scheduler in this version.

Payloads are canonical JSON: at most 64 KiB UTF-8 per complete event, depth 16,
4096 nodes, 256 keys/object, 1024 items/array, 128 characters/key and 32768
characters/string. NUL, nonfinite numbers, cycles and unsupported Dart values are
rejected before insertion. IDs use 1–128 ASCII letters/digits plus `_.:/-` (first
character alphanumeric). Text fields must be nonblank except terminal reasons.
Tool input/results are deep immutable snapshots. Unknown payload fields are
rejected during decoding. Bounds apply per event, not to total database size;
hosts must chunk streams and choose retention/artifact storage separately.

The package selects installed system SQLite via the sqlite3 hook, avoiding binary
downloads for local checks. A consuming application controls its own root hook
configuration and must supply/package a compatible SQLite library for its target.

## Offline verification and demo

From this directory, with Dart 3.13.5 and cached dependencies:

```sh
dart pub get --offline
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/durable_chat_demo.dart
dart run example/context_assembly_demo.dart
```

The demo uses a temporary file and closes/reopens twice. It submits the same turn
twice, persists progress/intent/reservation, restarts without the receipt, explicitly
recovers, proves redispatch is blocked, then records a **synthetic** receipt and
reopens to check durability. It verifies results with runtime checks, not disabled
Dart assertions. The temp directory is cleaned on completion. See the concrete
[demo output](example/demo-result.json). No model, credentials, downloads, memory
writes or external dispatch are involved.

Tests cover submission concurrency/dedupe, injected journal failure rollback,
head conflicts, invalid payload bounds, replay pagination, attempts/terminal
transitions, cancellation, cross-connection and cross-database fences, explicit
recovery/reopen, immutable correlated receipts and unknown reservation retention.

The second demo reopens the journal after interruption, assembles a follow-up,
replaces a synthetic source revision and deletes a turn. It checks that context
assembled before either change is rejected. The demo uses a fake archive and
prints verification metadata. Tests also cover v1 migration, branch ordering,
byte limits, evidence checks, cancellation during assembly, deletion and receipt
reconciliation. CI runs formatting, fatal-info analysis, tests and the original
durability demo on Linux.

## Context assembly and desktop handoff

- Start the submitted run under the active chat writer. Construct
  `ChatContextAssembler(chat, decodeAnswer: HistoricalAnswer.decodeInvestigation,
  evidenceReader: archiveReader)` and call `assemble(writer: writer, branchId:
  branchId, runId: runId, isCancelled: …)`. The decoder accepts the cited v1/v2
  PR14 answer shape. It omits unrecognized and uncited saved answers. A custom
  decoder may admit reference-free text only when its format guarantees that the
  text can be reused without archive validation.
- Use `current` for the complete current request and `history` for ordered,
  untrusted conversation data. Interrupted, failed and cancelled turns supply
  their user request and terminal status. Prior assistant text is a lead for the
  conversation. Use the memory gateway to obtain and register evidence for the
  current investigation and its citations. Never infer a completed tool action
  from an old answer or a terminal chat status.
- The archive adapter implements `ContextEvidenceReader`. Its `version()` can use
  `MemoryStore.sequence` on an archive whose policy and source changes advance
  that sequence. For ordinary references, check that the active head revision
  equals the reference revision. For explicit historical references, verify
  that historical reads are allowed and that the active source exposes that
  exact revision. Return false for missing, excluded or ineligible sources.
  Every reference on a prior answer must pass before its prose is included.
- For the normal PR14 runtime search flow, leave `freshEvidenceRefs` empty and let
  the runtime retrieve and register evidence. If a host has already selected
  evidence, pass ordered exact references and load bounded excerpts through
  `readExcerpt` after eligibility. The assembler returns these excerpts in
  `freshEvidence`. Context can include bounded operation and receipt statuses
  with compaction enabled. Tool payload bodies and opaque provider state stay
  outside the working context.
- Without a host compactor, the default limits are 16,384 UTF-8 JSON bytes,
  eight previous submissions,
  up to 65,536 bytes and 128 events to read a completed answer, 32 distinct
  eligibility checks and four fresh candidates. The assembler preserves the
  current request or fails with `requestTooLarge`. It takes explicit fresh
  evidence first and then considers prior turns newest first, returning them in
  submission order. Omission markers and `historyTruncated` reveal dropped
  material. Reserve provider-specific space for system instructions, tools,
  attachments and output separately.
- Call `ensureCurrent` at the dispatch boundary after intervening awaits.
  For durable publication, pass `basedOn: context` to `completeText` with the
  same cancellation check and `beforeCommit: () =>
  assembler.ensureEvidenceCurrent(context, isCancelled: …)`. The chat head,
  run and writer checks are in the answer transaction. Archive version checks
  and the chat commit span separate databases. The host controls dispatch
  cancellation and must preserve the runtime's own evidence policy and finish
  checks. Any branch head advance invalidates the snapshot, including persisted
  progress. Assemble again at a new call boundary when the host has advanced it.
  Failures perform no retry. Cancellation is cooperative across host reads.
- `deleteTurn(writer, branchId: …, runId: …)` removes a terminal turn's request,
  answer, reasons, and tool input/result bodies from the chat database. It leaves
  a `TurnDeleted` event, IDs, statuses, and receipt digests for idempotency and
  reconciliation. Late reconciliation records a `ToolReceiptRedacted` event with
  identifiers and outcome. A projection that uses incremental replay must evict
  a deleted turn when it sees the tombstone. Copies already exported, separate
  archive content and request journals are host-owned. This is chat database
  deletion, with no secure erasure claim for backups or filesystem snapshots.

Desktop Send uses these boundaries for follow-ups. It checks chat and archive
freshness before provider dispatch and holds the archive mutation fence during
the chat publication transaction. The synthetic
[context demo](example/context_assembly_demo.dart) exercises the chat handoff
without the desktop host.

## Rolling continuation and meeting activity

Desktop Send passes a `ChatCompaction` to `ChatContextAssembler.assemble`. The
selected model registration sets the portable-context and summary-input budgets
from its app context capability and its request-body and input admission limits.
Desktop considers up to 16 recent requests and reserves space for the active
request, eligible event notices and continuation. When older requests would
fall out of that window, the compactor takes bounded pages of terminal turns
from the oldest uncovered submission forward. On overflow it can compact a
few additional turns so adjacent Sends can reuse the result.

The host supplies `summarize(input, ensureCurrent)` and calls the freshness
check at dispatch. The batch contains original user requests and run statuses,
bounded structured operation and receipt metadata, and recognized answers
whose complete source references remain eligible. Large answers can be omitted
with a reason. An oversized legacy request is represented by a marked excerpt
when it would otherwise block the entire prefix. The journal keeps all
original content under its existing deletion policy. The consumer sees the
summary and raw recent turns as untrusted dialogue context. Archive claims
still require fresh evidence. Desktop keeps a bare “No, I meant the other
meeting” in the conversation even when personal learning is enabled. The
continuation carries the corrected referent when the prior dialogue resolves
it. That clarification alone starts no personal extraction or note action.

The saved continuation is a versioned SQLite projection of one branch's
prefix, identified by the inclusive last submission sequence. A snapshot
revalidates its source references before reuse. Saving compares the active
writer, run, head and prior checkpoint. Desktop holds the archive publication
fence while the checkpoint commits. A covered late receipt or dispatch-state
change invalidates the checkpoint, and deletion or retroactive withholding
purges it. On reopen a valid checkpoint is reusable. An unusable model output
keeps the last valid checkpoint and reports any uncovered history through
`historyTruncated`. For large legacy backlogs, the bounded work can span
multiple user Sends. No background compaction or retry runs on startup.

Desktop uses the explicitly selected registration for at most two summary
calls per Send, under the same absolute deadline and request journal as the
normal answer. The existing eight-call answer allowance is preserved. A
summary is portable text and can cross a provider switch. OpenAI and Gemini
opaque reasoning items apply to a single registration's live exchange. The
checkpoint uses neither an opaque continuation nor a provider-side stored
conversation.

A producer calls `ChatStore.recordMeetingActivity(writer, branchId: …,
activity: …)` **after** committing the relevant source or recording action.
Use the original stable event ID, timestamp and revision across retries.
Identical duplicates are harmless. The branch cursor is updated on first
append. Transcript imports and revisions use the committed archive event ID
to derive this identity. The transcription controller calls
`DesktopController.recordSavedTranscriptWindow(sourceId, revision)` using the
first stable source ID from each committed nonempty window. Replaying the
window can fill a missed notice. Manual import and chat append are separate
transactions. A process exit between them can leave a saved source without a
notice.

Assembly reads a bounded recent page of transcript activity and revalidates
the exact source revision before including meeting ID, event kind, time and
revision. Source IDs, transcript bodies and locally stored recording notes
stay out of the notice payload. Recording lifecycle events use the same
journal API and replay cursor for local timeline consumers. Notices are
navigation context and are kept out of saved continuation summaries.
