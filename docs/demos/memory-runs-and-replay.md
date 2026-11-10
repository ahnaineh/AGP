# Memory runs and replay: observed demo

Recorded on Linux x64 with Dart 3.13.5. Engine commit: `175fe54ea543dd4d81fd6cb9b9c19727c48a95fd`. Inputs are the existing synthetic launch-history fixture; no model API or private meeting data was used.

## Reproduce

From `packages/agp_memory`, build the native CLI and run against a fresh output path:

```sh
dart build cli
build/cli/linux_x64/bundle/bin/agp_memory replay --fixture ../../eval/fixtures/launch-history.json --output ../../eval/runs/launch-175fe54.json --engine-revision 175fe54ea543dd4d81fd6cb9b9c19727c48a95fd
```

The recorded run used the same bundle built into `/tmp/agp-runs-build-final`; its command was launched from the repository root. Paths in the stdout below reflect that working directory. On Windows use the bundle's executable for that platform. `dart run agp_memory replay ...` is also available; its launcher may prepend build-hook messages.

Observed application stdout:

```json
{
  "status": "completed_with_limitations",
  "questions_completed": 20,
  "questions_failed": 0,
  "unsupported_steps": 9,
  "semantic_status": "ungraded",
  "report": "eval/runs/launch-175fe54.json"
}
```

## What the result establishes

All 10 checkpoints and all 20 query invocations executed. The runner correctly reports 9 unsupported synthesis/update steps instead of treating them as completed maintenance. The literal retrieval adapter returned 45 unique-per-question citations; all 45 were observed, current, eligible and in scope. This verifies reference validity, not support for an answer's claims.

One sufficient labelled evidence set was recovered for 12 of the 18 questions with evidence labels. Six did not recover a sufficient set. The two questions with no evidence groups receive null recall, not an automatic pass. All 20 semantic grades remain `ungraded`.

Concrete limitations are visible in the output: Q03 (latest agreement), Q10 (latest plan), and Q20 (speaker/time lookup) returned no references. Q04 and Q15 recovered only part of their required evidence set. Q14 returned eligible references but missed the required one. This is why the literal baseline is retained for comparison rather than claimed as a complete search implementation.

Selected scorer output, read directly from the generated report:

```json
[
  {
    "id": "Q02",
    "checkpoint": "after_friday",
    "citation_count": 1,
    "valid_citation_count": 1,
    "best_evidence_group_recall": 1.0,
    "sufficient_evidence": true,
    "semantic_status": "ungraded"
  },
  {
    "id": "Q03",
    "checkpoint": "monday_before_synthesis",
    "citation_count": 0,
    "valid_citation_count": 0,
    "best_evidence_group_recall": 0.0,
    "sufficient_evidence": false,
    "semantic_status": "ungraded"
  },
  {
    "id": "Q20",
    "checkpoint": "after_monday",
    "citation_count": 0,
    "valid_citation_count": 0,
    "best_evidence_group_recall": 0.0,
    "sufficient_evidence": false,
    "semantic_status": "ungraded"
  },
  {
    "id": "Q16",
    "checkpoint": "after_delete",
    "citation_count": 0,
    "valid_citation_count": 0,
    "best_evidence_group_recall": null,
    "sufficient_evidence": null,
    "semantic_status": "ungraded"
  }
]
```

## Context and lifecycle guards

`dart test --reporter expanded` completed with **50 passing tests**; `dart analyze --fatal-infos` reported no issues. The tests exercise the actual Drift/SQLite services, including:

- A correction arriving during a source read blocks result release.
- New evidence after an empty search invalidates the old negative result.
- A changed page or processing policy blocks stale runs.
- Exact historical originals remain dependencies of inference-only pages.
- Cancellation during a committed write preserves its real receipt while blocking final answer release.
- Query adapters cannot mutate the notebook; timed-out adapters lose further gateway access.
- Future sources and scorer-only data stay outside adapter input, and failed questions remain in the report.
- A second CLI export to the same path fails without changing the first report.

Generation matches the existing version-1 schema; no database migration is introduced. These are deterministic service/evaluation checks, not evidence that a model can correctly synthesize or answer the meetings.

Full synthetic reports are generated under ignored `eval/runs/`. CI uploads equivalent per-OS reports as `memory-replay-Linux` and `memory-replay-Windows` artifacts. The [checkpoint contract](../subsystems/memory/runs-and-replay.md) describes remaining limitations and the next model-integration boundary.

A final Sol medium review identified future-declaration scope contamination and duplicate gold-member weighting. Both were fixed with regression tests before this recorded run. No claim is made that review proves the absence of all defects.

## Review follow-up: exclusion followed by purge

The replay regression `excluded sources can be purged without reentering the eligible frontier` executes `ingest → checkpoint → exclude → checkpoint → delete → checkpoint` against the real store. Observed receipts advance through sequences 1, 2 and 3; the latter two are `excluded` and `deleted`. Both lookup and search return no source after exclusion and after deletion, and both checkpoint frontiers remain empty. A separate validation case confirms that merely declaring a source does not permit lifecycle operations before ingestion.

Reproduce from `packages/agp_memory`:

```sh
dart test test/src/evaluation_boundary_test.dart --plain-name "excluded sources can be purged without reentering the eligible frontier"
```

After this review fix, all **52 tests pass locally** and strict analysis is clean. The earlier native seed-run measurements above retain their recorded engine commit; this added lifecycle case is regression evidence for the follow-up change.
