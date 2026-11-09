# Technology and package selection memo

Status: **research-backed candidates, not selected dependencies**. Checked 2026-11-09. The user explicitly noted that package/framework choices had not yet been discussed. This pack must not silently freeze them. No dependency lockfile or production code is included.

## Selection principle

Own the memory domain model, evidence history, contracts, evaluation data, and policy enforcement. A framework can orchestrate model/tool calls; it must not become the only representation of long-term memory. Keep framework checkpoints separate from the notebook and source archive.

## Proposed first comparison

Compare a thin typed Python loop with Pydantic AI on the same narrow memory-search/update task. Add LangGraph if durable branching/checkpoint behavior materially simplifies the implementation. Python is a proposed research runtime because it permits a small independent evaluation harness; desktop packaging and resource use must still be tested. A Dart or other-language engine remains possible if it meets the same contracts.

| Concern | Candidate | Why evaluate it | Selection evidence required |
| --- | --- | --- | --- |
| Validation | Pydantic / JSON Schema | Typed inputs and structured result validation. | Strict field handling, cross-field rules, adapter schema support, migration behavior. |
| Agent execution | Thin bounded loop + provider SDK adapters | Explicit budgets, few dependencies, transparent traces. | Avoid bespoke complexity in streaming, cancellation, repairs, and provider differences. |
| Agent execution | Pydantic AI | Model/tool abstractions and typed output facilities. | Provider/local-model capability tests, budget accounting, testability, package footprint. |
| Agent execution | LangGraph | Explicit workflow state and persistence/checkpoint facilities. | Demonstrable benefit for this engine over a simpler loop; cancellation and replay semantics. |
| Canonical storage | SQLite | Local transactional store suitable for a single-device prototype. | Transaction/locking, migrations, backups, deletion, and target-filesystem tests. |
| Lexical search | SQLite FTS5 | Built-in full-text indexing and ranking functions. | Exact identifiers, multilingual terms, corrected-source visibility, filtering. |
| Vector search | Exact-vector reference, then sqlite-vec candidate | Establish correctness before optimizing packaging and speed. | Recall/filter behavior, dimensions, rebuild, deletion, Linux/Windows binaries. |
| Model serving | Selected APIs; Ollama as a local-serving candidate | Decouple provider-specific protocols from memory logic. | Actual local versus cloud route, structured tools/output, context limits, cancellation, usage. |
| Test harness | pytest if Python selected | Fixture-based deterministic tests and parameterized scenarios. | No dependency on paid models for contract/recovery tests. |
| Job orchestration | Local durable job/outbox tables initially | Avoid requiring hosted infrastructure for a personal engine. | Restart, idempotency, priority, cancellation, budget and lease tests. |
| Desktop UI | Flutter candidate, later | User's stated interest; memory remains UI-independent. | Capture/process integration, packaging, tray/lifecycle, platform tests in separate research. |

SQLite provides FTS5 full-text search; WAL permits readers and a writer to overlap but does not remove the single-writer constraint or filesystem requirements. The runtime store must use a supported application-data location. [FTS5](https://www.sqlite.org/fts5.html), [WAL](https://www.sqlite.org/wal.html).

Pydantic AI offers typed agent/model/tool facilities; its durability integrations are an additional choice, not a substitute for transactional domain writes. [Overview](https://pydantic.dev/docs/ai/overview/), [durable execution](https://pydantic.dev/docs/ai/capabilities/durable_execution/overview/). Pydantic validation is separately usable without adopting an agent framework. [Validation documentation](https://docs.pydantic.dev/latest/).

LangGraph provides workflow orchestration and persistence mechanisms. That can help resume agent runs; application provenance and deletion semantics still require domain implementation. [Overview](https://docs.langchain.com/oss/python/langgraph/overview).

sqlite-vec is a candidate SQLite vector extension; availability is not proof of fitness for the intended corpus or supported platforms. Pin a tested version only after build/filter/migration tests. [Project repository](https://github.com/asg017/sqlite-vec).

Ollama's API supports local and cloud models. A localhost endpoint alone is not sufficient evidence that inference stays local; the selected model/route must be verified and allowed by policy. [API introduction](https://docs.ollama.com/api/introduction).

pytest supports fixture-driven testing; it is a candidate for deterministic evaluation infrastructure if Python is chosen. [Documentation](https://docs.pytest.org/en/stable/).

## Framework spike protocol

Implement identical tiny adapters only after documentation acceptance: one search run with multiple internal calls; one source-grounded update; one invalid structured result; cancellation; retry after a simulated timeout; and an optimistic-write conflict. Use the same domain contracts and deterministic fake tools. Compare trace clarity, code complexity, controllability, dependency footprint, and provider coverage. Then repeat selected cases with approved models under a bounded paid/local run configuration.

The decision must state what the framework owns and does not own. Do not run two orchestration frameworks merely because both were researched. Do not require a separate service per logical component. A graph database, vector server, Celery/Redis, and cloud workflow engine are not baseline requirements.

## Provider capability contract

Adapters declare tool calling, structured output, streaming, cancellation, context window, token counting, usage reporting, embedding dimensions, and locality. Unsupported capabilities either use an explicitly tested conversion or fail clearly. Model agnosticism means replaceable interfaces and measured behavior, not that every model performs equally well.

Normalize usage into input/output tokens where supplied, elapsed time, and actual/estimated/unknown monetary charge. Never label an estimate as invoice-confirmed cost. Record model/version, temperature or equivalent configuration, prompt hash, adapter version, and pricing snapshot if estimating.

## Decision gates

Do not freeze model IDs, package versions, production performance targets, or budgets in this research memo. Before implementation, select runtime/storage/agent baseline using the spike; before real recordings, select policy/security/hardware defaults; before scale optimizations, measure retrieval and synthesis bottlenecks using the isolated harness.
