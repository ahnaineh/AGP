# Guarded memory runs and isolated replay

Implemented in `packages/agp_memory` after the [durable foundation](durable-foundation.md). This checkpoint adds host-owned context tracking and a runnable retrieval evaluation harness. It does not connect Genkit, execute synthesis or grade the truth of generated answers. The original public schemas and seed gold assertions remain design artifacts; the implemented API is internal.

## Host-owned runs

`MemoryRun.start(store, runId: ..., maxCalls: ...)` captures a transactional store sequence and policy version. The run exposes source reads, bounded substring search, page reads, validated commits, cancellation and a final `finish` gate. It does not expose its store to the caller. Reuse one run across related tool invocations to share context and call limits. This is an application API boundary, not a sandbox for untrusted Dart code.

The run records every returned original revision, every current page (including an absent write target), pinned historical pages and their transitive primary-source dependencies. Original revisions actually consumed remain distinct from current-head optimistic fences. Reading an old transcript revision therefore preserves that exact provenance even when a new block is marked as inference rather than explicitly citing it.

Commit callers supply only the operation ID and proposed pages. The host fills source reads, exact original dependencies, page versions, policy and sequence. A page must have been read before the run can overwrite or create it. Explicit citations require the exact original revision to have been returned through the run. Reading a summary alone does not authorize citations to unseen original passages.

Every store mutation that advances the semantic sequence invalidates the run, including unrelated source additions. This conservative rule also fences negative lookups: “not found” cannot survive a new source arriving. A successful run's own commit advances its fence and keeps all prior context dependencies. More selective invalidation can be introduced later with equivalent race tests; this version makes no concurrent-throughput claim.

Reads capture content and fences inside one SQLite transaction and recheck before returning. Commits check the expected sequence under the writer lock. `finish()` rechecks state before the host releases a final result. These checks have a point-in-time guarantee, not a lock over subsequent network/UI delivery. The host must call `finish()` once, immediately before release; it must not treat an earlier successful read as perpetual authorization. Previously returned bytes cannot be recalled.

Operations share one call budget, including `finish`. Concurrent operations on one run reject with `run_busy`. Cancellation prevents later reads/results and finish; it cannot undo a commit that already occurred. A successful in-flight commit returns its actual receipt even if cancellation arrives while the database completes it. Final answer release still fails. Failed runs close rather than silently rebasing already-consumed context.

`readOnly: true` blocks commits and is used for evaluation queries. Metadata traces record operation, call number, status and error code; they omit query text, source prose, answer text and exception messages. IDs must remain opaque. There is no persistent chat/compaction state or cross-process run resume yet.

## Replay and scoring

The [v2 acceptance checkpoint](../../evaluation-milestone-v2.md) supersedes the original metric/configuration description below: ranked retrieval lives in `ReplayAnswer.retrieved`, answer citations remain separate, recorded-time scope is validated, and reports explicitly distinguish execution, retrieval and ungraded semantic acceptance. The built-in baselines return retrieved evidence with zero answer citations.

The replay fixture is parsed and validated before storage is opened. Its original bytes are hashed, and its parsed content is privately retained; callers receive defensive copies. Events become visible only when their ordered replay step runs. Corrections, deletion, exclusion and explicit clock advancement use the real store. Each replay owns a fresh in-memory SQLite database and disposes it on completion.

The adapter receives only the current question, a copy of its scope and a read-only run. It receives no fixture, gold, checkpoint label or future event list. Scoring is performed separately after the run passes its release gate. Adapters are trusted injected application code; isolation here is about data passed through the interface, not prevention of arbitrary filesystem/network access by custom code.

The included `literal-token-v1` baseline splits English/ASCII query terms, removes a fixed stop list, searches up to 20 terms with up to 100 source results each, filters `meeting_ids`, ranks by matching-term count and returns up to 20 source references. It generates no answer and makes no model calls. It is a declared retrieval baseline, not the eventual semantic-search algorithm. Scope filtering occurs after bounded retrieval and may reduce recall in larger corpora. Other scope keys are rejected rather than silently ignored.

Metrics are narrowly defined:

- **Citation validity:** unique returned references that were actually read, are current and eligible at that checkpoint, and match meeting scope, divided by unique returned references. No citations gives null, not perfect validity. Historical citations are unsupported by this current-source scorer.
- **Best evidence-group recall:** maximum fraction recovered within any acceptable evidence group. Groups are alternative sufficient sets; all members of one group are needed for `sufficient_evidence: true`.
- **No labelled evidence groups:** recall and sufficiency are null. This does not establish that a negative answer is correct.
- **Semantic status:** always `ungraded`. Propositions, conditions, attribution, uncertainty, prompt-injection resistance and synthesis drift are not assessed by matching citation IDs.

Background and update steps are recorded as `unsupported`, with no fabricated notebook changes or completed jobs. Unknown actions and invalid replay order are rejected. A timeline execution failure stops the timeline and marks remaining questions failed. Adapter failures stay in the report. Adapter timeouts cancel the gateway; they do not forcibly terminate a custom adapter's own networking or computation.

Run configuration currently supports `max_calls` (default 100, including finish) and `query_timeout_ms` (default 30000). Resolved configuration and fixture hashes, adapter/scorer versions, supplied engine revision, runtime/platform, timings, receipts, checkpoint frontiers and per-question metadata are exported. The built-in adapter reports zero provider calls; custom adapter usage remains unknown. No unsupported usage estimate is reported as measured.

Reports omit question/answer/source prose, gold text and arbitrary exception messages, so later deletion does not leave those copies in the exported run history. Source IDs and historical checkpoint membership remain for audit. This is not complete application-wide deletion compliance or physical erasure. Timing is observed wall time; deterministic replay refers to state transitions and scores, not identical timestamps or stochastic model behavior.

## Run it

From `packages/agp_memory`:

```sh
dart run agp_memory replay --fixture ../../eval/fixtures/launch-history.json --output ../../eval/runs/launch-replay.json --engine-revision YOUR_COMMIT_SHA
```

The destination must not exist; the CLI creates it exclusively and refuses to overwrite old results or input data. A failed export can leave an incomplete artifact; only a successful exit and parseable complete report establish export success. Exit 0 means execution completed with declared limitations, 1 means recorded evaluation failures, 64 invalid options, 65 malformed fixture, and 70 I/O or runner failure. Full JSON goes to the artifact; stdout contains a concise execution summary. The `dart run` launcher may prepend build-hook messages; the native CLI built with `dart build cli` produces application JSON directly.

CI runs this command on the synthetic seed and uploads per-OS reports as artifacts. The [demo](../../demos/memory-runs-and-replay.md) records actual results and reproducible commands.

## Next integration

Connect Genkit core through application-owned adapters and tool bindings, preserving this context ledger and commit path. Add budgeted synthesis/update execution to replay, and a separately versioned semantic grading protocol before claiming memory-quality gains. Root model budgets, provider cancellation/accounting, chat compaction, local inference runtime selection and background scheduling remain separate implementation work; the source-only embedding reference is described below.

## Hybrid reference extension

`MemoryRun.retrieve` now exposes source-only lexical, exact-vector and reciprocal-rank fusion retrieval with the same read ledger, budgets and release fence. Existing literal methods and the `literal-token-v1` CLI baseline remain unchanged. See the [index contract](../../platform/embedding-index.md#implemented-checkpoint).

`ReplayRunner(encoder: ...)` accepts an explicit host encoder. At each checkpoint it builds a separate staged generation from only currently eligible originals, catches up bounded batches and activates before querying. The encoder receives text only; it receives no gold, questions, future events or complete fixture. `retrievalReplayAdapter` encodes only the current query after a gateway policy checkpoint, retrieves through `MemoryRun`, and returns current source references to the existing deterministic scorer. Indexing failures abort the replay; query failures remain explicit. Custom encoders are trusted application code, not a sandbox or automatic authorization to use providers.

Reports add profile payload/hash and per-checkpoint coverage. Provider accounting for injected encoders/adapters is declared as externally managed/unknown rather than falsely reporting zero. The included [synthetic demo](../../demos/hybrid-retrieval.md) separately establishes zero provider calls for its dictionary implementation. There is no semantic answer grading, abstention scoring or local-model validation. Automatic checkpoint builds are an evaluation mode, not a production background scheduler.
