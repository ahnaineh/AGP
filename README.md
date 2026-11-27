# Yari

A personal, context-aware meeting assistant in development. Yari is the product name; AGP remains the repository and internal package identifier.

The goal is to capture meetings, transcribe them, maintain evidence-linked memory over time, and answer questions about what was discussed, agreed, changed or left unresolved. The planned desktop application uses Flutter, with reusable application logic in Dart.

**[Documentation](docs/README.md)** · [Architecture](docs/architecture.md) · [Roadmap](docs/roadmap.md) · [Decisions](docs/decisions.md)

## Linux desktop checkpoint

The [native desktop app](apps/agp/README.md) now supports transcript import, meeting/evidence browsing, lexical search and bounded, user-triggered OpenAI/Gemini investigations with durable answers and citations. Model IDs and keys are explicit; no live API call is made until Send. Cross-turn context, capture and synthesis remain unfinished. See [actual native evidence and acceptance](docs/demos/linux-desktop.md).

## What works today

- Durable source revisions and narrative notebook pages in Drift/SQLite.
- Atomic, evidence-linked updates with conflict detection and exclusion/deletion propagation.
- Host-owned context tracking, bounded memory runs and guarded result release.
- A controlled Genkit Memory-agent loop with source/notebook search, evidence reads and validated page updates.
- Main-assistant delegation through repeated memory calls, with shared call budgets, bounded context, cancellation and retained commit receipts.
- An isolated replay runner for measuring retrieval against synthetic meeting histories.

The desktop UI, meeting capture, transcription and model-driven synthesis are still under development. The current replay baseline measures retrieval references; it does not establish semantic answer quality. See the [agent demo](docs/demos/memory-agent-runtime.md), [replay demo](docs/demos/memory-runs-and-replay.md) and [implementation handoff](docs/review-and-handoff.md).

## Run the memory core

Use Dart **3.13.5**, the SDK pinned in CI. No API keys are needed for the deterministic tests or synthetic replay.

```sh
cd packages/agp_memory
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test
```

Run the synthetic history against a fresh isolated database:

```sh
dart run agp_memory replay --fixture ../../eval/fixtures/launch-history.json --output ../../eval/runs/local-replay.json
```

Use a new output path for each run. The report distinguishes execution failures, retrieval scores, unsupported synthesis steps and ungraded semantic quality. For native CLI builds and source imports, see the [package guide](packages/agp_memory/README.md).

## Run the agent runtime

From the repository root:

```sh
cd packages/agp_agent
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test
dart run example/scripted_demo.dart
dart run example/delegation_demo.dart
```

The demos register scripted models with Genkit and verify tool calls and real notebook commits. See the [delegation demo](docs/demos/assistant-delegation.md), including the explicit fresh-request boundary after an update. They need no keys or inference service. OpenAI search, updates and delegation have passed [live compatibility checks](docs/demos/live-providers.md). Gemini live calls returned HTTP 503; same-machine inference, semantic evaluation and background synthesis remain separate integration work. See the [runtime contract](packages/agp_agent/README.md).

## Repository layout

- `packages/agp_memory/` — durable memory services, guarded runs, replay runner and tests.
- `packages/agp_agent/` — Genkit execution, controlled memory tools and scripted runtime demo.
- `docs/` — product plans, architecture, decisions, subsystem designs and observed demos.
- `contracts/` — draft wire schemas and examples; not automatically approved public APIs.
- `eval/` — synthetic fixtures and proposed experiment profiles; generated reports go in ignored `eval/runs/`.

## Development direction

The selected stack is Flutter/Dart, Drift/SQLite and Genkit Dart core. Provider independence and inference on the same machine remain requirements. Embedding models are selected independently from chat models; switching embeddings requires a versioned index rebuild. The [source-only index and hybrid retrieval reference](docs/platform/embedding-index.md#implemented-checkpoint) now implements staged builds and exact cosine/lexical fusion. The [retrieval demo](docs/demos/hybrid-retrieval.md) and [opt-in Memory-agent delegation demo](docs/demos/hybrid-memory-agent.md) use synthetic vectors and do not validate a real local model.

Keep real recordings, private transcripts, credentials and generated runtime databases out of Git. Implementation and evaluation status belongs in the docs and PR demos; a passing storage test is not a claim that meeting synthesis is correct.
