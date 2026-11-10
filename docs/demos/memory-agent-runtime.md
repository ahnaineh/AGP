# Controlled Memory-agent runtime demo

Observed on Linux x64, Dart 3.13.5, 2026-11-10, using implementation commit `7e4838d`. This demo uses Genkit 1.0.1 core with an actually registered scripted model. The model emits tool requests; the host validates and executes them against the real Drift/SQLite memory store. It uses synthetic source text, no keys and no paid inference.

## Reproduce

From `packages/agp_agent`:

```sh
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/scripted_demo.dart
dart build cli --target example/scripted_demo.dart --output /tmp/agp-agent-native
/tmp/agp-agent-native/bundle/bin/scripted_demo
```

The final two commands are the observed Linux native build/run. `dart build cli` packages the SQLite native asset. The script fails unless both operations succeed and the stored page reads back with the expected revision and text. The store is in memory for this execution demo; persistence/reopen tests belong to the memory core.

## Observed result

| Operation | Model calls | Charged host/tool calls | Peak serialized context characters | Result |
| --- | ---: | ---: | ---: | --- |
| Search | 3 | 7 | 3228 | Answer cites source-1 revision 1 |
| Update | 5 | 11 | 5563 | Committed launch page revision 1 |

Search executes source search → exact source read → final answer. Update executes source search → exact source read → current page read → validated atomic page commit → final answer. Host/tool counts include model-dispatch checkpoints and current/exact citation revalidation.

The native executable emitted this receipt:

```json
{
  "operation_id": "demo-commit",
  "sequence": 2,
  "kind": "commit",
  "changed_revisions": {
    "launch": 1
  },
  "job_ids": [
    "0380fb60ed45d12b67810f9173b7e0f72fac32834315cef14a928d81a120002b"
  ]
}
```

The final readback verified `page_id=launch`, `revision=1`, and body `The launch is Friday.` There were no raw meeting inputs or private user data.

## Validation

- Memory core: 55 passing tests; strict analysis and formatting pass.
- Agent runtime: 34 passing tests; strict analysis and formatting pass.
- Both dependency lockfiles resolve with `--enforce-lockfile`.
- Native Linux demo builds and executes successfully.
- The runtime tests exercise cancellation/deadlines while the model remains pending, ignored late results/errors, receipt preservation after commit, shared budgets, protocol failures, concurrent histories, source/policy changes, notebook discovery, and explicit historical citations.
- The memory tests cover eligible notebook filtering before limits, provenance fences from discovered pages, negative searches and nonterminal checkpoints.

The scripted model supplies fixed usage values on tool turns and no usage on final turns. These are test inputs, not measured inference costs; absent usage stays null. Context size counts UTF-16 code units, not tokens.

CI runs both packages on Linux and Windows. Local Linux success alone does not establish Windows behavior; use PR checks for that evidence. This demo establishes tool execution and host boundaries, not semantic answer quality, a real local/API provider, the main assistant loop, embeddings, chat compaction or background synthesis. See the [execution contract](../platform/agent-execution.md) and [package guide](../../packages/agp_agent/README.md).
