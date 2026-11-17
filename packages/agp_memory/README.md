# AGP durable memory foundation

Pure Dart library shared by the eventual Flutter host and isolated evaluation tools. It implements durable source revisions and evidence-linked notebook commits in Drift/SQLite. It contains no model calls and requires no API keys.

The package now also provides guarded `MemoryRun` context tracking and an isolated retrieval replay runner. It is not a complete Memory agent or semantic evaluation system. The [implementation checkpoint](../../docs/subsystems/memory/durable-foundation.md) records guarantees, host obligations and remaining work. Existing top-level JSON schemas remain design drafts; this package's typed API is an internal implementation contract.

## Run checks

From this directory, using Dart 3.13.5 (the verified SDK and CI version):

```sh
dart pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded
```

`pubspec.lock`, generated Drift code and schema snapshots v1–v3 are committed. After changing the database definition:

```sh
dart run build_runner build
dart run drift_dev schema dump lib/src/database.dart drift_schemas/memory/drift_schema_v3.json
```

The version-1 export is the initial baseline. Once a database version ships, preserve that version's export, increment the schema version and add a tested migration. Unknown upgrades fail rather than silently discarding stored data.

## Source-only replay

From this directory, create a local directory and import the synthetic fixture:

```sh
mkdir -p ../../data
dart run agp_memory import-sources --database ../../data/memory.sqlite --fixture ../../eval/fixtures/launch-history.json
dart run agp_memory source --database ../../data/memory.sqlite --id s_reason
dart run agp_memory source --database ../../data/memory.sqlite --id s_reason --revision 1
dart run agp_memory jobs --database ../../data/memory.sqlite
```

On Windows, create the `data` directory using your shell's directory command. File paths are arguments; the library does not choose Flutter application directories. The future host supplies an application-support database path.

Import parses every input before opening the database, then commits each meeting/source independently in array order. A later storage conflict leaves earlier successful events committed; retrying the same fixture is safe. `imported` counts submitted source events, including idempotent retries. The fixture's gold answers, timeline commands, exclusions and scorer data are not executed. This command is **not** the semantic evaluation runner.

For a standalone native CLI, run `dart build cli` and retain the resulting `bundle/bin` and `bundle/lib` directories together. SQLite uses native build hooks, so `dart compile exe` is not the applicable build command. The `dart run` launcher may print build-hook status before application output; use the built executable for a pure JSON stdout stream.

All command results are JSON on stdout; errors go to stderr. Exit codes: 0 success, 64 invalid command/options, 65 malformed JSON/model input, 70 I/O or memory-operation failure. `--help` describes the commands. `commit --input PATH` accepts `ChangeSet.toJson()`; it does not accept the draft `memory.update` envelope or expose SQL/model instructions.

## Library use

```dart
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';

final store = MemoryStore.open(File(databasePath));
try {
  final snapshot = await store.readSource('source-id');
  // Ingestion, commits and reads use the same service as the CLI.
} finally {
  await store.close();
}
```

Use `MemoryStore.inMemory(clock: ...)` for deterministic tests. Disk databases run through Drift's background native executor. A host should own one store per library; concurrent connections are protected by SQLite transactions and optimistic revisions.

`findSources` is a bounded substring lookup over current eligible source text, ordered by event time. `findPages` searches current eligible notebook titles, headings and prose, ordered by page ID; historical snapshots and metadata are not search hits. Both are available through `MemoryRun`, where returned context acquires provenance and version fences. These inspection primitives stay independent of the source-only hybrid reference. `claimJob`, `finishJob` and lease-bearing commits persist work state; they do not launch a scheduler or generate summaries.

## Guarded runs and isolated evaluation

Use `MemoryRun.start(store, runId: ...)` for host-owned context tracking. Reads accumulate provenance; `commit(operationId: ..., pages: ...)` supplies optimistic fences automatically, and `finish()` gates final release. See the [run contract](../../docs/subsystems/memory/runs-and-replay.md) for budgets, cancellation and consistency boundaries.

```sh
dart run agp_memory replay --fixture ../../eval/fixtures/launch-history.json --output ../../eval/runs/launch-replay.json --engine-revision YOUR_COMMIT_SHA
```

Use a fresh output path. This executes the fixture's ordered source/lifecycle/checkpoint steps against a fresh isolated store. It measures the included literal retrieval baseline; synthesis/update steps are explicitly unsupported and semantic quality remains ungraded. Reports contain metadata and source references, not source or answer prose. Exit 0 means execution completed with limitations, not that every gold assertion passed. See the [observed demo](../../docs/demos/memory-runs-and-replay.md).

## Versioned embedding index and hybrid reference

Use `EmbeddingProfile` and a host-owned `EmbeddingEncoder`, create a named generation, call `buildEmbeddingBatch` until current coverage is complete, then `activateEmbeddingGeneration`. Builders resume completed items; source revisions/hashes and encoder profiles fence stale results. Current-source correction, exclusion and deletion invalidate vectors transactionally across all generations. The v1/v2→v3 schema migrations retain existing records and legacy vectors. Optional `ChunkingProfile` and `ChunkEmbeddingEncoder` add token-aware full-source manifests, resumable chunk inference budgets and bounded matching-span metadata while preserving source-level retrieval/citations. Legacy row coverage does not establish absence of truncation. See [the implemented chunk contract and limitations](../../docs/platform/embedding-index.md#implemented-checkpoint) and run `dart run example/chunk_index_demo.dart`.

`MemoryRun.retrieve(query, mode: RetrievalMode.hybrid, queryVector: ...)` merges token-overlap and exact-cosine candidates and records returned originals in the same provenance ledger as literal reads. Use `finish()` before release. Read `coverage` explicitly: a missing index has null coverage; a serving index can lag new writes. `activeEmbeddingCoverage` and `embeddingProfileForGeneration` expose persisted serving identity after restart. `findSources` still preserves exact substring lookup. The Genkit agent tools retain their existing literal behavior.

```sh
dart run example/hybrid_retrieval_demo.dart --output ../../eval/runs/hybrid-UNIQUE --engine-revision YOUR_COMMIT_SHA
```

See the [index contract](../../docs/platform/embedding-index.md#implemented-checkpoint) and [demo/results](../../docs/demos/hybrid-retrieval.md). The example dictionary is synthetic and untrained. No actual embedding model/runtime, download, cloud call, FTS5/ANN optimization, semantic grading or production scheduler is included.

## Bounded synthesis execution

`SynthesisWorker(store, executor).runOne()` processes at most one supported source-trigger job with a fresh lease-bound run and an exact short-meeting manifest. Publication, coverage and job completion are atomic; no-change deliveries do not churn revisions. Oversized/unfinished scopes and unavailable accounts remain explicitly blocked. See the [contract](../../docs/subsystems/memory/bounded-synthesis-worker.md) and [scripted demo](../../docs/demos/bounded-synthesis.md). This proves execution safety only; synthesis quality and model integration remain ungraded.
