# Bounded scripted synthesis checkpoint

Execution evidence only. The executor is `scripted-literal-v1`; semantic quality is **ungraded**. See the [implemented boundary](../subsystems/memory/bounded-synthesis-worker.md).

From `packages/agp_memory`:

```sh
dart run example/synthesis_demo.dart
```

The [captured JSON](results/synthesis-scripted.json) records two source-trigger deliveries for one synthetic meeting. The first commits `meeting-account:demo` revision 1 at sequence 3 with exact coverage of both current source heads. The second records a no-change receipt at sequence 3 with no changed pages or new jobs. The account stays at revision 1. Its reindex job remains pending and unclaimed. These are literal source copies, not model-generated summaries.

## Verification

Verified locally on Linux with Dart 3.13.5:

- Memory regression suite: 111 tests, including 18 worker tests.
- Agent regression suite: 106 tests.
- Strict analysis, package formatting and enforced offline lockfiles.
- Drift regeneration and version 4 schema export are reproducible; version 1/2/3 upgrade regressions pass, preserving sources, operation receipts, queued jobs and the authoritative sequence.

The worker tests cover complete manifest/no-top-k enumeration, corrected revisions versus distinct later evidence, no-change and reason-only revision stability, unsupported jobs remaining untouched, precommit executor failure, retry exhaustion including abandoned leases, lease takeover, foreground mutation, policy/deletion fences, cancellation including a nonreturning executor, timeout/late output, oversized/unfinished scopes, bookkeeping without semantic invalidation, purged-account refusal, lease expiration during publication, transaction rollback and committed-receipt recovery.

Two subprocess tests use `exit(71)` inside the executor before publication and `exit(72)` after the commit returns. Reopening the database after the first exit shows no page/receipt and permits a fresh fenced takeover after expiry. Reopening after the second exit recovers revision 1 and its completed-job receipt without republishing. A SQLite trigger aborts coverage insertion in another test and verifies rollback of the page, semantic sequence, reindex jobs, operation receipt, coverage and completion.

Windows execution, target-device resource limits and real synthesis/model quality were not tested. No live model calls or model downloads were made. The separate evaluation worker and desktop runtime remain outside this change.
