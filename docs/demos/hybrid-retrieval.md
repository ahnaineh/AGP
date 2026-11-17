# Durable hybrid retrieval checkpoint

These are historical v1 observations. The [v2 evaluation checkpoint](../evaluation-milestone-v2.md) separates ranked retrieval from answer citations. Read its reproduction instructions and raw report fields for current measurements; the old demo summary still uses v1 citation fields.

Implemented in `packages/agp_memory` on top of PR4 (`597d13c`). This checkpoint provides permanent source-index lifecycle and retrieval reference code, with a deliberately synthetic encoder for offline evaluation. It selects no real embedding model and makes no cloud/provider calls, credential reads or model downloads.

## Reproduce

From `packages/agp_memory`, choose a new output directory:

```sh
dart pub get --enforce-lockfile
dart run build_runner build
dart run drift_dev schema dump lib/src/database.dart drift_schemas/memory/drift_schema_v2.json
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/hybrid_retrieval_demo.dart --output ../../eval/runs/hybrid-UNIQUE --engine-revision YOUR_COMMIT_SHA
```

The demo refuses an existing output directory. It exports one complete replay report per mode and `summary.json`. CI runs it on Linux and Windows and uploads the reports. Each mode uses a fresh isolated SQLite store, the same ordered fixture and current-source scorer, and top-1 retrieval. Vector/hybrid build only currently replayed eligible originals before each checkpoint. No gold or future source text reaches the encoder or query adapter. The scorer remains separate.

The fixture is a development mechanics corpus: eight questions over four checkpoints, seven with labelled positive evidence. It includes a terminal/archive paraphrase, ORCHID-17, date evidence, a conditional postponement, a late-ingested earlier source, a corrected date revision and deletion of the rare-detail source. `example/synthetic_encoder.dart` maps a tiny fixed concept dictionary to six-dimensional vectors. The dictionary is deliberately weak on identifiers; its design is visible and **is not held-out semantic evaluation**.

## Observed offline results

On 2026-11-17, Dart 3.13.5 on Linux x64, all three variants completed all eight questions with no replay failures:

| Mode | Sufficient evidence at 1, labelled positives | Valid returned citations |
| --- | --- | --- |
| Token-overlap lexical reference | 5 / 7 | 5 / 5 |
| Exact cosine with synthetic vectors | 6 / 7 | 8 / 8 |
| Reciprocal-rank fusion, equal weights, constant 60 | 7 / 7 | 8 / 8 |

Fixture SHA-256: `00a0e9ebe1b245db874183981c5c704a29a608c412fe79a7b74648a3464fefae`.

Encoder profile SHA-256: `977d26f7468f89cd9fad81e1ec4a430340c3ee99b839b8f61c05d8e9abfdce84`.

The deleted ORCHID-17 source appears in no returned citation after deletion. Vector and hybrid still return unrelated eligible evidence for that query: there is no abstention threshold or negative-answer quality claim. Citation validity means current eligible evidence actually read through the gateway; it does not establish that the passage answers the question. A temporal query retrieving date evidence does not prove correct chronology or interpretation of the condition.

The example records per-question timings, whole-replay timings, runtime/OS/CPU count and one process RSS sample. These tiny sequential in-process runs are not a comparative speed benchmark, model memory measurement or target-hardware acceptance. No p95/throughput claim is made. All semantic statuses remain `ungraded`; zero provider calls and downloads follow from this example's dictionary implementation. Generic injected encoders/adapters remain externally accounted capabilities.

## Lifecycle and regression evidence

The memory suite passes **65 tests**, including ten new tests covering:

- Immutable profile identity, same-dimensional cross-model/config rejection, invalid vectors and normalization.
- Complete-coverage activation, source arrivals/corrections during staging, old-index continuity, retirement and run invalidation on activation.
- Exclusion/deletion fences and derived-vector removal across generations; no deleted hits after restart.
- Event-time/scope filtering before top-k, rare-detail lexical rescue, partial coverage and exact substring preservation.
- Gateway call budget/cancellation and source-read provenance.
- Bounded disk restart/resume, interrupted inference, correction during inference and policy change before persistence.
- Additive v1→v2 migration from the committed old schema, retaining pre-existing source text, sequence and receipts.
- Isolated lexical/vector/hybrid replay with valid current revisions and no retained source prose in exported reports.

The **84 existing agent tests**, static analysis and formatting pass. `scripted_demo.dart` verifies search and notebook updates; `delegation_demo.dart` verifies repeated search, a durable update receipt, expected `stale_context_retry` and a fresh read. `live_provider_demo.dart --help` runs without dispatch. The original launch-history CLI replay also completes; its unsupported synthesis/update operations remain explicit. No new live provider compatibility claim is made. There is no running Flutter shell for hot reload; these are fresh pure-Dart test/CLI executions.

The [index contract](../platform/embedding-index.md#implemented-checkpoint) documents the API, current-source reconciliation instead of a separate change-log worker, logical deletion and active-coverage lag. The existing Genkit `agp_find_sources` tool stays literal; opt-in hybrid retrieval is available through `MemoryRun.retrieve`. This checkpoint does not freeze a new public agent tool contract.

## Remaining acceptance

Select a same-machine runtime/model only after primary-source review of artifact, query/document encoding, tokenizer/preprocessing, normalization, license/distribution and hardware requirements. Then explicitly approve any sizeable download and run representative history-separated validation for paraphrases, identifiers, temporal qualifiers, multilingual/code-switched content, source/page distinctions, latency and resource use. Synthetic mechanics results cannot choose the default model or establish quality thresholds.

FTS5, ANN/vector extensions, page indexing, chunk expansion, reranking, temporal answer grading, semantic synthesis, model-process scheduling, free-space/disk-full recovery, managed model files, in-place migration UX, physical purge/backup policy and automatic retired-generation cleanup remain future work. The exact reference and durable lifecycle are intended to remain the correctness baseline when those are added.
