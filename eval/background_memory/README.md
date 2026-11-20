# Background meeting memory replay

Enabling background synthesis published a current account for every meeting in
the treatment arm. It produced no change in the released answers across these
two synthetic histories. The broad overview recovered **4 of 20** gold
takeaways in each arm. In both projects the desktop overview reviewed the five
newest of thirteen meetings and had no account input. It disclosed this
coverage and returned the two gold takeaways in the sample.

| Measure | Accounts off | Accounts on |
|---|---:|---:|
| Current accounts after the source corrections | 0/26 | 26/26 |
| Background model requests intercepted | 0 | 28 |
| Chat model requests intercepted | 38 | 38 |
| Desktop turns completed and durable after reopen | 10/10 | 10/10 |
| Overview gold claims opened, handed off, cited and released | 4/20 | 4/20 |
| Decision-change answers passing semantic review | 2/2 | 2/2 |
| Correct as-of answers before and after transcript correction | 4/4 | 4/4 |
| Appropriate abstentions on event occurrence | 2/2 | 2/2 |
| Released citations reopened against exact originals | 14/14 | 14/14 |
| External provider requests | 0 | 0 |

## What the runs show

- **Overview.** The two projects each contributed two of the ten expected
  items. All four observed gold claims reached the writer and answer with
  exact original citations. The other sixteen were outside the five-meeting
  sample. The dedicated overview request exposed zero account blocks in
  both arms. It returned no unsupported points or unrelated schedule details.
- **Changing decisions.** Both original proposals and both replacements
  reached the writer and were cited. The answers retained both years, the
  changed audiences, and the reasons for each change. The release presented
  the replacement excerpt first in each answer.
- **Correction.** Each original answer matched revision 1 at its archive
  frontier. The later answer used revision 2 and omitted stale wording.
  Reopening the old answer recovered its exact historical span and reported
  that a newer revision existed. The treatment's corrected account cited
  revision 2.
- **Abstention.** On both occurrence questions the answer cited the
  authorization and explicitly said occurrence could not be verified. The
  missing-result and missing-attendance passages reached the writer as
  optional context. No answer treated the different completed event as
  proof of occurrence.
- **Account exposure.** Focused turns received 18 account exposures across
  the two treatment histories, counted as distinct accounts within each
  turn. Direct original search already reached the relevant passages, so
  the script made no extra account-scoped requests. This set measures
  incremental value when originals are easy to find and when the broad
  protocol samples originals independently of accounts.

## Reproduce and inspect

From the shared checkout, on Linux with Flutter, Dart, cached dependencies,
system SQLite, `unshare`, and `ip` available:

```sh
python3 eval/background_memory/run.py /tmp/agp-background-trace.json.gz
python3 eval/background_memory/score.py /tmp/agp-background-trace.json.gz \
  /tmp/agp-background-mechanics.json --packets /tmp/agp-background-review.json
```

The runner copies current runtime sources and lockfiles into a disposable tree
and records their full SHA-256 manifest, including uncommitted production
changes. The replay calls desktop import, the real background drain, desktop
chat, its SQLite publication path, and desktop citation reopening. Each
project uses a fresh profile per arm. The only arm setting is whether
background synthesis is enabled. The Responses API adapter calls the same
in-process scripted transport in both arms. The test runs in a network
namespace with loopback only and blocks creation of an external HTTP client.
It uses a synthetic credential and makes no inference or paid requests.

[Inputs](inputs/histories.json) contain transcripts and question frontiers.
The post-run [gold](gold/rubric.json) was frozen before replay and was excluded
from the worker snapshot, model requests and test-double logic. The test
double uses a deterministic extractive policy for accounts and answers. The
fixtures were authored alongside the evaluation and share a deliberately
controlled structure.

[Scripted scoring](results.json) measures eligible spans at opening, writer
handoff, citation reopening and literal answer match against the gold.
[Semantic review](semantic_review.json) separately records an evaluation-author
judgment of the released meaning, coverage, qualifications and abstention
against the rubric and reopened originals. Its packets omit arm labels and
its grades bind to the frozen trace and individual packet digests. These
judgments describe scripted outputs. Live model accuracy, synthesis quality
on natural speech, and archive-scale quality remain unmeasured.

[Wire and persistence trace](trace.json.gz) contains synthetic content and
captures both arms, dispatch roles and content, source/account revisions,
reopened citations and the runtime source manifest.

Three fresh offline replays on successive isolated snapshots of the shared
branch produced identical mechanical rows and semantic grading packets. The
published trace is the third replay. Its complete per-file hashes are in
`runtime.files`. At verification, the latest snapshot matched the production files used by
the harness. A concurrent edit to the desktop UI entry point
`apps/agp/lib/main.dart` arrived after the snapshot. The harness enters through
`DesktopController` and does not exercise the UI entry point.

Strict Dart analysis and all replay assertions passed. The scorer rejected
corrupted span bounds, a stale revision at the tested frontier, and a missing
arm. All 20 semantic packet digests matched the review artifact.
