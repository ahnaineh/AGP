# Memory architecture

`MemoryStore` owns Drift/SQLite source revisions, source eligibility, searchable chunks, generated notebook pages, and synthesis job state. The [memory package](../../../../packages/agp_memory/README.md) exposes typed operations to hosts.

A foreground `AnswerRun` searches chunks or reads original windows and summaries. It tracks which source revisions were delivered. The [assistant](../../platform/agent-execution.md) assigns handles and returns a cited answer. The desktop publishes under the store's citation fence.

The `MemoryRun` writer maintains generated pages through a guarded snapshot and lease. A source change can invalidate older derived material and enqueue work. The worker reads current eligible sources, then validates the proposal and commits it with provenance. See the [data model](data-model.md) and [synthesis worker](bounded-synthesis-worker.md).
