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

See [the implemented contract and exact limitations](../platform/embedding-index.md#implemented-checkpoint). Legacy coverage is a vector-row count, not proof that its encoder avoided truncation. Token/format identity and consumed-input acknowledgements are host assertions; no runtime/model capacity or semantic quality has been measured. The builder bounds inference dispatch, not total planning/tokenizer work, and splits scalars rather than sentences or grapheme clusters. Query preparation remains the legacy injected encoder contract. No credentials, real inference or model downloads are used.
