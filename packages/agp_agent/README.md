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
  real local runtime; explicitly configured remote chat adapters are described below. `transportCancellation`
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

In bounded desktop investigations, `agp_find_pages` ranks notebook blocks
against the question and returns `hits` with `matching_block_ids` plus a
`scan_limited` flag. `agp_read_page` can select a block by `block_id` and returns
bounded notebook context with citation handles. Pass a delivered handle to
`agp_expand_passage` to open the exact UTF-16 span on the current original.
`citation_unavailable` means that the stored span could not be opened within
the current revision and read limits. Whole-source citations have no exact
handle and need independent passage lookup. Only returned original text
authorizes a citation. Both the investigator and desktop assistant recheck
the exact excerpt and policy before release.

The offline notebook route demo runs from `apps/agp` with
`flutter test test/desktop_notebook_investigation_test.dart`. It exercises
the desktop controller and both agent loops with scripted model responses.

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
than this admitted-context cap. Bounded notebook search and page reads are capped at
6 KiB each. Exact citation reads use the existing 256 KiB original prefix cap
and return the entire referenced span only if it fits within 2,120 UTF-16 units.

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

## Main assistant delegation

`AssistantAgent<C, M>` receives `ai`, a registered main `model` and trusted
`capabilities`, plus an existing `MemoryAgent<M>`. Its `run` requires `query`,
`MemoryStore`, a host `DelegationIdentity` callback, explicit `allowUpdates`,
`allowedLocalities` and the shared `RequestBudget`. Optional cancellation,
deadline, `maxContextCharacters` (default 32000) and
`maxChildResultCharacters` (default 8000) bound the invocation. The callback
receives a zero-based child invocation index and returns fresh `DelegationIds`
containing run and operation IDs; reserve unique IDs across host requests.
The main runtime creates a fresh read-only search or writable update MemoryRun
per child and owns its lifecycle. Child run limits use MemoryRun's default 100
calls; the shared budget is the overall bound.

Semantic delegation names `memory.search` and `memory.update` map to the
provider-valid wire names **`memory_search`** and **`memory_update`**. Both require
`{"query":"nonempty task"}`. The update wire tool is advertised only when
explicitly permitted. The host validates the **entire** batch (names, unique
correlation IDs across turns, inputs and permissions) before any child starts.
A later malformed request or unauthorized update prevents all children in that
batch. Children expose only their existing `agp_*` tools, so they cannot recurse.
Do not replace registered tools or mutate registries during execution.

The bounded desktop assistant enables `structuredArchiveQueries`. Its
`memory_search` accepts an optional `record`, for example
`{"event":"Osprey handoff","fields":{"location":"operative","approver":"operative"}}`.
The event must appear in the user turn. Fields carry `operative`, `historical`,
or `options` intent. The first focused search fixes the request for the turn.
The investigator and writer receive the same fields. Release checks the
selected statements against the opened originals, carries independent facts
through partial answers, and discloses each unsupported field. A standalone
supporting statement can reopen as its own verified UTF-16 span. Existing
clients can omit `record`.

The main model receives successful child `text`, exact `evidence`,
`receipts` and optional structural retrieval coverage/limitations, bounded as serialized UTF-16 characters without truncation. It never
receives the child's hidden history or full retrieval trace. A failed child
terminates the parent with `child_<failure>`; it cannot become a successful tool
result. Receipts are copied immediately on child return, before any subsequent
cancellation, freshness, context or result-size check. The parent awaits child
execution, including host commits, instead of racing it and losing receipts.
Model and read-only query-encoding waits race cancellation. Late inference results cannot dispatch tools.

`AssistantOutcome` provides a typed `AssistantAnswer`, stable failure code,
receipts, usage and counts. The final wire JSON remains
`{"text":"reply","evidence":[{"id":"source","revision":1}]}`.
Unlike MemoryAgent, ordinary conversational replies may use empty evidence.
This does not verify claims in uncited prose. Invented references still fail.
Citations must exactly match a reference (including its historical flag) delivered
by a **successful child in this invocation**. Current heads and exact active
revisions are checked again, followed by an atomic snapshot release fence,
including for uncited replies. No provenance survives into another invocation.

For bounded investigations, the assistant also accepts a temporal reply
with an occurrence or history intent, a literal event label and exact
statements selected from delivered original excerpts. The host renders
attributed reports, keeps recording dates separate from event dates and
surfaces recognized disagreements before citation reopening and final release.
See the [temporal release contract and offline comparison](../../eval/chronology/diagnostic/temporal-release.md).

The complete main history is pinned to the store sequence and policy observed
at entry. Charged snapshot fences run before every main model dispatch, before
and after child work, after main generation, and at final release. **Any semantic
store/policy mutation invalidates all accumulated main prose and evidence**.
This includes our own child commit: it returns `stale_context_retry`, preserves
its receipt, and never sends the old accumulated context to another model.
There is no automatic rebuild, retry or write replay. The host may explicitly
start a fresh read-only invocation after inspecting receipts. An update that
chooses not to commit can continue normally. A child detecting mutation first
may instead return a `child_context_conflict` or `child_policy_denied` failure.

Parent and child model turns share the model call budget. The tool budget caps
model tool dispatches and internal operations together. Outcomes count them
separately. Delegations count as model tool dispatches. Run creation, snapshot
fences, citation rechecks and MemoryAgent's final `finish()` count as internal
operations.
Assistant usage is ordered across main and child turns, with turn numbers
relative to this invocation's own model calls (including children); unknown usage stays null.
Peak context is the maximum admitted main/child serialized context size, not
simultaneous memory use. Child-result caps and context caps are **characters,
not tokens**. Oversized results fail rather than silently dropping evidence.

There is no chat persistence, compaction, autonomous recovery, automatic provider
selection or semantic entailment verification in this layer. Hybrid source retrieval is an explicit opt-in capability described below.
All locality and instrumentation responsibilities above still apply.

Run `dart run example/delegation_demo.dart` for repeated real scripted Genkit
search delegation, a real notebook update with retained receipt and conservative
retry outcome, then a fresh read-only final answer and stored-page verification.
Stdout is metadata only; no synthetic semantic scores or network inference.

## Opt-in hybrid source retrieval

Pass `hybridRetrieval: HybridRetrievalCapability(...)` to `MemoryAgent` to offer
`agp_retrieve_sources`. Without that binding the tool is neither advertised nor
dispatchable. Existing `agp_find_sources` stays literal, and `agp_read_source`
continues exact ID/revision lookup. The new tool accepts exactly a nonempty
`query` and optional `limit` (1..20, default 5). It searches current original
sources through `MemoryRun.retrieve`; page ranking and model-selected modes,
filters, encoders or profiles are outside this tool contract.

The host injects an `EmbeddingEncoder`, explicit active `generationId`, trusted
encoder `locality` and positive `maxQueryCharacters`. The capability captures the
encoder's immutable profile ID at construction. Its `timeout` defaults to 30
seconds and must be positive. Nothing here downloads, chooses, launches or
falls back to a model. Choose and verify a same-machine encoder independently
of the chat model. Host-installed adapter/plugin code remains trusted.

The shared `RequestBudget.maxEncodingCalls` defaults to **zero**; set an explicit
positive allowance to admit query inference. Attempted query encodings consume
this allowance even on failure/cancellation, separately from Genkit model calls.
`encodingCalls` is retained in child and assistant outcomes and metadata.
Index building remains a separate explicitly scheduled host operation.

```dart
final binding = HybridRetrievalCapability(
  encoder: hostEncoder, // Implements EmbeddingEncoder; host-selected runtime.
  generationId: activeGenerationId,
  locality: ModelLocality.sameMachine,
  maxQueryCharacters: 512,
  timeout: const Duration(seconds: 5),
);
// Inject binding as MemoryAgent(hybridRetrieval: binding, ...).
final budget = RequestBudget(
  maxModelCalls: 12, maxToolCalls: 60, maxEncodingCalls: 2,
);
// Permit sameMachine in allowedLocalities when invoking the assistant/agent.
```

Before encoding, the entire tool batch is validated, query length is checked,
and the encoder's locality must belong to the invocation's snapshotted
`allowedLocalities`. A charged `MemoryRun.activeEmbeddingCoverage()` call checks
policy/snapshot freshness and serving identity. A present index must match both
the bound generation and profile; a charged checkpoint runs immediately before
inference. The returned vector and encoder must still have that profile.
`MemoryRun.retrieve` then validates dimensions/values and rechecks the snapshot.
Any correction, deletion, policy change, activation or serving catch-up during
encoding suppresses the result. No retry, encoder switch or lexical recovery
hides an encoding/profile failure.

If no index is active, the tool deliberately skips inference and performs the
store's lexical hybrid fallback, reporting null coverage. Partial active indexes
still serve eligible vectors plus lexical matches. Tool results include full
eligible source snapshots, coverage and explicit limitations. Coverage describes
the whole eligible library (the tool has no scope filters), not semantic recall.
It is also retained in `AgentOutcome.retrievalCoverage` and passed to the main
assistant with the bounded child result. An empty list means no hybrid retrieval
completed; a null entry means no semantic index was active for that call.
Structural completeness never proves absence or semantic completeness.

Context caps apply as each tool result is appended; oversized results fail closed.
The parent result cap includes coverage/limitations. Sources and adapter-returned
vectors may transiently allocate beyond the admitted context size. Query input,
call count and wait duration are bounded; this is not a process/RAM sandbox.
Cancellation, invocation deadline and capability timeout stop waiting and discard
late results. `EmbeddingEncoder` has no transport-abort contract: an adapter may
continue computing after the host stops waiting. The host must choose a bounded
runtime and isolate uncooperative synchronous compute when needed.

Reproduce the offline delegation and partial-coverage check:

```sh
dart run example/hybrid_delegation_demo.dart
dart test test/src/hybrid_retrieval_test.dart --reporter expanded
```

The [demo/results](../../docs/demos/hybrid-memory-agent.md) use synthetic fixed
vectors only. They establish dispatch, fusion, provenance and failure mechanics,
not real local inference, semantic quality or production-scale performance.

## Explicit live-provider adapters

`LiveModelRegistration` registers an explicitly supplied OpenAI model through Responses or
Gemini model through GenerateContent. `modelName` is required; there is no model default or discovery. The host injects a
`ProviderCredential`, `RequestJournal`, optional test `http.Client`, and limits.
Both profiles declare remote locality; there is no fallback or ambient credential
lookup in the registration. Endpoints are fixed; explicit model IDs are bounded and path-safe. OpenAI uses
`store:false` and Standard service treatment, without forcing a model-specific reasoning effort.
Model access, tool compatibility and pricing require separate verification.

The adapters preserve complete provider-issued continuation items in model-message
metadata: encrypted OpenAI reasoning and Gemini thought signatures/correlation.
They reject substituted or cross-provider continuations and unsupported protocol
parts. This is not portable chat history; switching provider requires a fresh
invocation. Only normalized usage and stable status codes enter the journal;
credentials, source text, opaque continuation and provider error bodies do not.

Each registration shares its HTTP request cap across the main/child agents.
Defaults are eight requests, 2,048 output tokens, 60,000 serialized request bytes,
an estimated input ceiling of 84,576 tokens and a 90-second transport timeout.
Byte-based admission includes protocol and prior-output allowances; it is a
conservative estimate, not provider token counting. The scenario also has a
90-second overall deadline. A synchronously flushed admission precedes each HTTP
request. Unknown/failed requests retain their reservations; no automatic retry or
redirect is allowed. Owned HTTP clients close on cancellation/timeout; injected
clients must honor the supplied abort trigger.

Legacy bookkeeping rates are $2.50/M input and $7.50/M output for either provider,
explicitly labelled unverified rather than assumed to bound charges for arbitrary models.
The request/token caps are enforced; the dollar estimate is not a spending limit. **The CLI does not implement an account-wide or
cross-process spending cap:** the host must admit each run against the aggregate
budget and retain prior/unknown reservations. A fresh output path is not a fresh
spending authorization. See the [first-batch policy](../../docs/platform/live-providers.md).

With the selected key already injected into the process environment, run:

```sh
dart run example/live_provider_demo.dart --provider openai --mode search --output /absolute/fresh/result.json --model YOUR_EXPLICIT_MODEL_ID
```

Use `--provider gemini` for Google, and `--mode update` or `--mode assistant` for
the other scenarios. Only this CLI reads `OPENAI_API_KEY` or `GEMINI_API_KEY`.
The output and its `.journal.jsonl` sibling must be new files. The runner reports
host-verified citations/commits, per-attempt usage and retained reservations;
it does not grade semantic quality. Failed transport details are in the journal;
Genkit may surface the enclosing agent result as `model_protocol`.

CI uses injected offline HTTP fixtures and runs `--help`; it makes no live model
calls. The [live results](../../docs/demos/live-providers.md) distinguish observed
successes from provider failures and unknown billing.

The desktop host requires explicit provider/model/key configuration. The adapter now accepts bounded model IDs, derives the fixed Gemini endpoint from that ID, and accepts OpenAI exact IDs or their dated snapshots. It does not force a model-specific reasoning effort. Existing offline fixture model strings are synthetic test identities, not recommendations or access claims. The CLI also requires `--model`. Dollar journal rates are unverified bookkeeping estimates rather than a billing cap. See the [desktop contract](../../apps/agp/README.md) and [official OpenAI documentation](https://developers.openai.com/api/docs/guides/reasoning#preserve-reasoning-without-stored-responses) for stateless encrypted continuation handling.
