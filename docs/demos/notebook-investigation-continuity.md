# Notebook context and investigation continuity

The desktop assistant keeps the existing two public delegation tools. Desktop chat grants read-only `memory_search`. Hosts must explicitly grant `memory_update`.

At the first model call, the main assistant receives a small orientation selected from supported current notebook pages. It can include up to two lexical matches and one recent page, with one complete block per page and a 1,400-byte JSON cap. Each delegated Memory search gets the exact user question and its own focus. Its initial notebook context includes up to four relevant pages and eight complete blocks, with scoped page links and handles for exact original citations. That JSON is capped at 5,000 bytes. Selection scans at most 128 supported pages with a 64 KiB payload limit per page. Notebook startup omits stale, removed, and superseded dependencies. Optional notebook context can be dropped to fit the model context budget.

The Memory agent also sees status counts for up to 20 recent synthesis jobs tied to active, current source revisions. Those counts describe known gaps in that sample. A limited scan, a missing match, or a clear queue cannot establish complete archive coverage. Role instructions live in the system message. Notebook text, prior conversation context, and investigation hints are untrusted data. The initial payloads do not load transcript bodies. The Memory agent must use an original-passage tool to obtain citation-eligible text, and the parent rechecks the passages before release.

## Continuing an investigation

- A fresh `memory_search` omits `investigation_id`. The tool returns a random opaque ID, the number of retained checked passages, and bounded open-question labels. A related search can explicitly supply that ID in the same assistant turn or from the available IDs shown for earlier turns after reopening chat.
- The runtime retains up to four exact checked spans with their source revisions and generations, plus up to four fixed open-question labels. It retains no excerpt, notebook prose, query, answer, tool transcript, or private reasoning in the checkpoint. Every resumed span is revalidated against the active current revision and generation, then offered as a lead. The new child must reopen a passage before it can cite it.
- Reopen is scoped to the local chat journal, branch, memory archive, and policy version. Only checkpoints published with a successful answer are durable. Availability is bounded by recent chat history, chat assembly bytes, and the four most recent available checkpoint IDs. The sidecar has a 4,096-byte per-turn limit. A host without durable chat context supports same-turn continuation only.
- Unknown, out-of-scope, or stale IDs return `investigation_unavailable` without dispatching a child or silently starting a new search. A change to a checked revision, source exclusion or deletion, policy change, or loss of the publishing turn can make an ID unavailable. Checkpoints without checked sources expire on any archive change. Starting fresh is a separate tool call.
- Startup reads and revalidation use the existing archive and chat fences, cancellation, deadline, and shared tool budget. Model locality and source permissions are evaluated by the existing host and runtime policies.

## Following up after a failed question

In the [65bd84f HarborPulse replay](../../eval/chronology/run-65bd84f.md), the child proposed offsets it had never opened. The first turn saved a failure and no checkpoint. After reopening, the main assistant saw the failed user question, but notebook startup used only “Was that the original target?” The main assistant received an installation milestone briefing and delegated an installation search. The child received that focus without the earlier question about the demonstration.

On bounded searches, short timing follow-ups such as “Was that the original target?” can use the immediately preceding visible failed user question when it fits within 512 UTF-8 bytes. The request already lives in the chat journal, so reopening requires no new record or migration. The main payload points to that request by its turn sequence. Both notebook startup queries use its text and the current question. The fresh child gets only those two questions for task scope. On this path the host omits the main model’s inferred search focus and referent labels, omits earlier investigation IDs and the update tool, and requires fresh original passages for a timeline answer. Failed answer drafts and passages from the failed run do not carry forward.

This rule recognizes a small set of English timing questions. A self-contained question, a missing or oversized prior request, or a different preceding turn status uses the normal search path. The same bounded branch history and freshness checks apply, including turn deletion. Notebook selection remains lexical and can surface irrelevant blocks. The host does not determine whether the earlier question identifies a unique event or whether the model follows the indicated scope.

## Offline replay

From `packages/agp_agent`, run:

```sh
dart run example/investigation_demo.dart
dart test test/src/investigation_test.dart
```

The demo publishes a synthetic notebook and then uses a scripted main model and Memory model to open an original and continue the same investigation. The desktop integration tests also close and reopen the stores, follow up with the returned ID through mocked OpenAI and Gemini transports, and verify renewed passage citations.

From `apps/agp`, run `flutter test --no-pub test/desktop_notebook_investigation_test.dart`. An independent maintenance fixture creates a citation failure, closes and reopens the desktop stores, and inspects both serialized model payloads. The controls cover a named unrelated question, deletion, and an oversized prior question. The fixture checks context propagation and fresh citations with scripted responses. Live model behavior on HarborPulse remains unverified.
