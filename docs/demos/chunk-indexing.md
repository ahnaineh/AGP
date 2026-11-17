# Durable chunk indexing checkpoint

Run from `packages/agp_memory`:

```sh
dart pub get --enforce-lockfile
dart run build_runner build
dart run drift_dev schema dump lib/src/database.dart drift_schemas/memory/drift_schema_v3.json
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/chunk_index_demo.dart
```

Run `dart analyze --fatal-infos` and `dart test --reporter expanded` in `packages/agp_agent` for the integration regression check. No agent code is changed by this checkpoint.

## Observed synthetic demo

The demo uses a Unicode-scalar counter, bracket formatting and fixed two-dimensional vectors; these are fixtures, not a real model or a production tokenizer.

For full source `abc😀def! tail`, prepared capacity six includes two bracket tokens. The plan has four contiguous UTF-16 spans: `[0,5)`, `[5,9)`, `[9,13)`, `[13,14)`. The emoji's surrogate pair stays together. A first batch with one chunk and six prepared tokens reports:

```json
{"eligible":1,"indexed":0,"complete":false,"planned_sources":1,"unplanned_sources":0,"partial_sources":1,"planned_chunks":4,"indexed_chunks":1}
```

After explicit resumed batches, activation reports one indexed source and 4/4 chunks. Vector retrieval returns one hit containing **the entire original source**, score `1.0`, and three bounded matching records. The best is ordinal 1, span `[5,9)`. The full-source provenance ledger still requires `MemoryRun.finish()` before release.

## Verification boundaries

Local Linux verification against main after the parallel agent integration passed **87 memory tests** and **106 agent tests**, strict analysis and formatting in both packages, schema-v3 generation and the synthetic chunk demo. Hot reload could not run because this library/CLI workspace has no running DTD/debug app; fresh CLI/test processes verified the code. CI results are separate from these local checks.

Tests exercise deterministic full coverage, empty input, emoji/combining/Arabic text, prepared formatting overhead and capacity rejection, source/chunk/token dispatch budgets, partial/unplanned coverage, complete-only activation/serving, source-max aggregation before RRF candidate limiting, full-source provenance, preparation/encoding truncation, stale input identity, malformed spans, immutable duplicate vectors, restart/resume, source correction/exclusion/deletion, policy/cancellation races, all-generation artifact cleanup and preserved v1 profile hashes/behavior. Both v1 and v2 database upgrade paths are exercised, including serving pre-existing v2 legacy vectors after migration.

See [the implemented contract and exact limitations](../platform/embedding-index.md#implemented-checkpoint). Legacy coverage is a vector-row count, not proof that its encoder avoided truncation. Token/format identity and consumed-input acknowledgements are host assertions; no runtime/model capacity or semantic quality has been measured. The builder bounds admitted content bytes, planning preparation calls, planned chunks and inference dispatch separately. Default admission is 65,536 UTF-8 content bytes per source; planning allows 32,768 preparation calls and 8,192 chunks per batch. Admission/planning exhaustion raises an explicit error without a partial manifest; it does not imply indexing progress. A host must split the source or explicitly raise insufficient budgets. Resumes reuse complete persisted plans. Injected host-call duration is unbounded; packing splits scalars rather than sentences or grapheme clusters. Query preparation remains the legacy injected encoder contract. No credentials, real inference or model downloads are used.

## Performance reproduction after PR8 review

These are single local Linux synthetic runs, not timing assertions or production throughput guarantees. The baseline was PR8 `c78bb9660843aea9aaba9ec6591ea24694019e4a`. Build settings were 128,000 ASCII characters, `limit: 1`, `chunkLimit: 1`, `tokenLimit: 6`.

| Case | Baseline | Revised |
| --- | --- | --- |
| First build, original settings | 32,225 ms; 160,000 preparations; 32,000 planned, 1 encoded | 8 ms; 0 preparations; explicit admission error; 0 planned/encoded |
| Retry with default admission | Full replanning in baseline code | 1 ms; 0 preparations; same explicit admission error |
| First build, explicitly raised budgets | Same unbounded baseline first build above | 2,542 ms; 160,000 preparations; 32,000 planned, 1 encoded |
| Resume with explicitly raised budgets | Replans entire pending source in baseline code | 13 ms; 1 preparation; 32,000 planned, 2 encoded total |
| Retrieval, 8,000 complete chunks in one source, result limit 1 | 5,279 ms | 23 ms |

The raised-budget run used `maxSourceBytes: 200000`, `planningPreparationLimit: 200000`, `planningChunkLimit: 40000`. It demonstrates first-plan cost remains proportional to admitted scalar candidates, while resumes avoid replanning. Retrieval fixtures also require standalone `preparationLimit: 40000` to construct 8,000 chunks under the new explicit bounds. Revised retrieval at 1,000/2,000/4,000/8,000 chunks took 22/18/15/23 ms; warm-up and concurrent execution affect these samples.

Regression tests use preparation counts, source-read query counts, persisted restart progress and `EXPLAIN QUERY PLAN` with no correlated vector-completeness subquery. They also verify incomplete manifests stay invisible. Existing tests retain mutation/deletion/policy/cancellation fencing, eligible revision filtering and source-max aggregation before top-k/RRF. No timing threshold is used.
