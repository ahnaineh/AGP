# Opt-in hybrid Memory-agent delegation

Observed 2026-11-17 on Linux x64 with Dart 3.13.5 and Genkit 1.0.1,
starting from merged PR5 (`9040df91cd003517e4f174ba7eec5982a846cc14`).
The [recorded result](results/hybrid-memory-agent.json) is metadata from this
implementation's offline demo. No credentials, network inference, paid calls or
model downloads were used.

## Reproduce

From `packages/agp_agent`:

```sh
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/hybrid_delegation_demo.dart
```

The executable asserts the result and exits unsuccessfully on any discrepancy.
Its registered main model calls `memory_search`; the registered Memory model
calls `agp_retrieve_sources` with `shipment`, which has no literal match in the
store. The host validates input/locality and the active generation/profile,
reserves a query encoding, invokes the injected `EmbeddingEncoder.encodeQuery`,
then calls `MemoryRun.retrieve`. The Memory model derives its citation from the
actual retrieved source snapshot. Both agent layers independently gate citations
and freshness before returning the answer. The main model receives only the
bounded child answer, evidence, receipts and structural coverage/limitations.

The fixture builds one synthetic source vector, activates the generation and
then ingests another source without indexing it. This deliberately tests partial
serving coverage rather than implying that activation guarantees ongoing recall.
The fixed encoder returns `[1, 0]`; it is a dispatch/provenance fixture, not a
trained model, realistic relevance baseline or semantic quality measurement.

## Observed result

The demo passed with one query encoding, four scripted Genkit model calls and
21 charged host/tool calls. Peak serialized context was 3,521 UTF-16 characters.
The result cited `source-1` revision 1. Coverage reported generation
`fixture-generation`, eligible 2, indexed 1, `complete:false`. No notebook writes
occurred. Fixed synthetic token usage appears only where supplied by the script;
other usage is null. Query-encoder usage/cost is not inferred from chat usage.

The agent suite passed **106 tests**, including **22 new hybrid cases**. The
memory suite passed **68 tests**. Both packages passed formatting and analysis.
The existing scripted search/update and assistant-delegation demos also passed;
the live-provider CLI was invoked with `--help` only. CI now runs the hybrid demo
on its existing Linux/Windows matrix; Windows execution was not observed locally.

Hybrid cases cover the full assistant-to-memory-to-encoding-to-retrieval citation
path, partial/missing index coverage, preserved literal lookup, absent capability,
input/limit/locality/budget rejection before inference, mismatched generation or
active profile, invalid returned profile/vector, provider failure, policy/source
changes during inference, policy changes before dispatch, whole-batch validation,
activation during inference, shared encoding budgets, pending cancellation,
encoding timeout and bounded child output.

## Acceptance limits

This is an opt-in application building block. The default tool surface remains
literal/exact, and query inference defaults to zero allowed calls. The host must
inject a verified encoder and explicitly admit its locality, generation/profile,
query length, wait duration and shared encoding allowance. Encoding failures do
not trigger another encoder or cloud fallback. With no active index, retrieval
explicitly reports lexical-only coverage without encoding.

Real same-machine embedding packaging/inference, relevance/resource measurements,
page ranking, scoped tool filters, chunk expansion, reranking and semantic
entailment remain open. Structural coverage does not prove a conceptual absence
or that the answer follows from its citation. A typed insufficient-evidence final
answer remains future work; the current Memory protocol permits an empty answer
with empty evidence. Cancellation/timeout suppresses late results but cannot
abort arbitrary injected encoder compute. These checks do not establish physical
memory limits, real-provider cancellation or production-scale retrieval latency.
See the [host capability contract](../../packages/agp_agent/README.md#opt-in-hybrid-source-retrieval).
