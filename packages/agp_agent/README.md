# AGP agent runtime

Native Dart package using **Genkit 1.0.1 core**. `MemoryAgent.search` and
`MemoryAgent.update` accept an injected Genkit instance, registered ModelRef,
trusted capability descriptor, fresh host-owned MemoryRun, and shared request
budget. There are no beta agents/sessions, recursive agents, external-action
tools, provider selection defaults, network calls in tests, or fallback models.

## Host contract

- Use an exclusive fresh `MemoryRun` per invocation. Search requires `readOnly`;
  update requires a writable run and a host-issued operation ID. The runtime
  owns its lifecycle through finish/cancel. Share `RequestBudget` across memory
  calls belonging to the same main-assistant request, including concurrent calls.
- Requires the parent-owned `MemoryRun.checkpoint()` capability. Each model turn
  checkpoints the source/policy snapshot before dispatch. Commit owns the atomic
  version/read-set checks. Final citations check the current head and exact revision; older revisions require
  an explicit `historical` flag. Then `finish()` is
  the final release fence. Store-wide semantic changes conservatively invalidate
  an active run, even when unrelated to its sources.
- Trust locality/tool support only from a verified provider adapter. `synthetic`
  is explicitly separate from same-machine inference. This package supplies no
  real local runtime or API provider integration. `transportCancellation`
  describes the adapter; it is not an abort guarantee supplied by this package.
- Genkit must be supplied without content-exporting instrumentation or middleware
  unless explicitly authorized by host policy. Genkit core has no instrumentation
  by default. This package configures none and emits only metadata in outcomes.
  Caller-added Genkit instrumentation/plugins can independently observe content.

## Execution and validation

Genkit generates one model turn with `returnToolRequests: true`. Stateless tool
schemas are registered once per agent construction; their automatic execution
functions fail closed. The host validates and dispatches actual tool requests,
then sends correlated Genkit tool responses on the next turn. Concurrent runs
have separate histories and ledgers. Reserve the `agp_*` registry namespace for
this package; do not mutate the injected registry during execution.

Internal tools search sources and current notebook prose, read sources/pages, and (update only) propose
one atomic set of typed PageDrafts. Proposals cannot supply operation IDs,
optimistic versions, policies or read sets. Page targets must have been read at their current head (including absence).
The whole tool batch is validated before execution. Proposals require evidence
and page targets delivered on earlier model turns; sibling reads in the same
batch cannot authorize a proposal.
Citations must reference exact original revisions actually delivered to this
invocation. Page-only context and reads from prior invocations do not authorize
citations. Unknown tools, duplicate/missing call IDs, malformed inputs, unsupported
parts, abnormal finish reasons and malformed final JSON all fail closed.

Final JSON is `{"text":"...","evidence":[{"id":"...","revision":1}]}`.
A nonempty answer requires evidence. This validates provenance and eligibility,
**not semantic entailment** of every generated claim. Source text stays in tool
messages and the system instruction labels it untrusted. Prompt injection cannot
expand the host tool permissions; semantic model resistance is not guaranteed.
Updates may explicitly mark unsupported interpretations as inference, matching
the memory contract. A successful investigation may choose not to commit;
receipts, never answer wording, establish committed work.

## Limits, cancellation and receipts

Every model dispatch reserves one model call. Every internal tool, checkpoint,
and final current/exact citation re-read reserves a shared tool call. MemoryRun separately
bounds its own calls, including commit and finish. No automatic retries occur.
The outcome counts attempted dispatches and preserves per-turn provider-reported
usage; absent usage remains null, never an estimated zero. Unknown billing for
an interrupted/failed call remains unknown. Provider custom usage payloads are
excluded to keep metadata free of arbitrary content.

The context cap measures UTF-16 code units in serialized canonical history plus
advertised tool names/descriptions/input schemas. It is **not a token count** or
an exact provider wire-size/context-window estimate. Adapters must choose a
conservative character cap for their model and separately enforce token limits
when required. Oversized input/model/tool results fail instead of truncating
or silently losing provenance. Full source reads can transiently allocate more
than this admitted-context cap; there is no byte-limited source-read API.

Cancellation/deadlines propagate a cooperative Genkit token, prevent subsequent
calls and gate final release. The host returns even if a provider ignores the token, and discards late results.
The provider may keep computing; this package cannot promise transport abort or
billing stop. Use the supplied cancellation token/deadline to interrupt a pending
model call; calling `MemoryRun.cancel()` alone is checked between awaited steps.
No raw streaming output is exposed. A commit already completed is retained in
`AgentOutcome.receipts` even if cancellation, budgets, malformed output or a
later failure suppresses the answer. This includes commits completed while a
stop races the host transaction. Failures cancel the run and expose stable codes,
not provider exception messages or content.

## Verification

From this directory:

```sh
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test
dart run example/scripted_demo.dart
```

The native demo uses an in-memory SQLite store and an actually registered
scripted Genkit model. It executes search → read → answer, and update → read
page → host commit → answer, then reads back the page to verify it. Printed JSON
contains mode, IDs, revisions, receipts, usage and call/context counts; it contains
no quality score. Fixed usage values are supplied by the synthetic model, not
measurements of a real inference engine. No keys or paid inference are involved.
