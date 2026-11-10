# Assistant delegation: observed native demo

Observed on Linux x64 with Dart 3.13.5 on 2026-11-10, implementation commit `14b9f2b`. Two registered scripted Genkit models execute the main assistant and Memory-agent loops against the actual Drift/SQLite store. No model API or local inference service is used.

From `packages/agp_agent`:

```sh
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/delegation_demo.dart
dart build cli --target example/delegation_demo.dart --output /tmp/agp-delegation-native
/tmp/agp-delegation-native/bundle/bin/delegation_demo
```

The last two commands are the observed Linux native build/run. The executable checks each expected outcome and the stored page before emitting metadata-only JSON. The in-memory database tests execution here; disk persistence belongs to the memory-core tests.

## Results

- `search`: `ok`, 9 model calls and 36 charged host/tool calls. Failure code: `None`.
- `update`: `failed`, 6 model calls and 20 charged host/tool calls. Failure code: `stale_context_retry`.
- `fresh_read`: `ok`, 9 model calls and 36 charged host/tool calls. Failure code: `None`.

The first request makes two Memory-agent searches and releases a source-backed answer. The update creates notebook page `launch` revision 1. That write invalidates the main request's earlier snapshot, so the runtime suppresses its final answer and retains the commit receipt. The demo then explicitly starts a fresh read-only request, which succeeds; it never retries the write.

Observed update receipt:

```json
{
  "operation_id": "operation-3",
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

The final direct read verifies `launch` at revision 1. This is an implemented conservative boundary: every semantic store mutation, including an own write, requires a fresh main invocation. It is not automatic context rebuilding or a seamless post-update chat flow.

## Verification and limits

The agent package has 57 passing tests (34 existing Memory-agent cases and 23 delegation cases). Strict analysis, formatting and the enforced dependency lockfile pass locally. The new cases cover repeated child calls, main/child shared limits, concurrent accounting, whole-batch validation, permissions, context invalidation, historical references, cancellation/deadlines, bounded child results and receipt retention. The native executable builds and runs successfully.

Synthetic usage values are test inputs, not measured inference costs. Missing usage remains null. Context caps count serialized UTF-16 characters, not model tokens. This establishes execution and provenance boundaries, not semantic entailment, working real providers, chat persistence/compaction, or background synthesis. CI runs the package and both demos on Linux and Windows; local results alone do not establish Windows behavior.

See the [delegation contract](../platform/assistant-delegation.md) and [package guide](../../packages/agp_agent/README.md).
