# Desktop Send synthesis ablation

The baseline is PR43 at `c0ffa2e053bfcfcfcfd7f50b68ac6a2f39928488`. The
[paired replay](../../apps/agp/test/desktop_synthesis_ablation_test.dart)
freezes the inputs and response policy at `20809a1`. Each arm uses fresh
SQLite storage and clicks **Send** once per prompt. The script selects a
statement only when the corrected original reaches the writer. It reports an
evidence gap otherwise. The Personal Memory script uses only the scoped values
supplied to the current turn. The synthetic fixtures and outputs contain no
private workspace data. The transport is intercepted at the Desktop provider
adapter. This measures application behavior under fixed model actions.

| Snapshot | Both synthesis features | First archive Send complete | Corrected original opened and reopened | First personal Sends complete |
| --- | --- | ---: | ---: | ---: |
| PR43 | Off | 0/1 | 0/1 | 0/3 |
| PR43 | On | 0/1 | 0/1 | 2/3 |
| Candidate | Off | 0/1 | 0/1 | 0/3 |
| Candidate | On | 1/1 | 1/1 | 2/3 |

The archive question asks why the heat exchanger shut down. The identification
transcript uses the equipment name. The corrected cause says “The unit went dark
because the intake valve jammed.” The unassisted search finds
`identification@1` in every arm. Candidate with synthesis on also finds
`decision@2` in the same search. The writer selects its exact original
statement, and the saved reference reopens the same source revision and UTF-16
range from a fresh Desktop controller. The older battery explanation is absent
from the released answer.

The Personal Memory prompts switch to Nacre North and back to Nacre after
restart, then ask what the user preferred before. The first two recall the
current green and amber values with appropriate scope and without the other
values in the supplied recall context. The adjacent history question misses on
both heads. Local storage has a Nacre slot with a superseded violet value and a
current amber value connected by a replacement ID, plus an independent current
green slot for Nacre North. The replay resolves each entry's source pointer and
exact quote against its canonical chat submission. The first Nacre North
learning request also sees one Nacre candidate because the longer label is
still new to the store. That candidate doesn't become the new entry. This shows
an evolving collection of scoped slots and source history. The app builds its
recall context from those slots for each turn.

## Request and usage measurements

Each arm performs seven Sends including the three personal teaching prompts.
The archive investigation takes four foreground requests. Each remaining turn
takes one. Background counts include both the initial meeting synthesis and the
refresh after correction. Personal learning runs after the answer is published
and still occupies the Send session. In the enabled arm only three of its six
calls commit a personal entry.

| Snapshot and mode | Foreground requests / bytes | Meeting background requests / bytes | Personal learning requests / bytes | Synthetic usage totals, foreground / background / personal |
| --- | ---: | ---: | ---: | ---: |
| Both snapshots, off | 10 / 84,647 | 0 / 0 | 0 / 0 | 100 / 0 / 0 |
| PR43, on | 10 / 94,804 | 2 / 4,194 | 6 / 24,221 | 100 / 40 / 180 |
| Candidate, on | 10 / 95,879 | 2 / 4,194 | 6 / 24,221 | 100 / 40 / 180 |

Bytes are serialized outgoing request bodies. The candidate adds 1,075
foreground bytes in the enabled arm. The intercepted responses use fixed
usage values of 10, 20 and 30 tokens per response to exercise provider usage
handling. Live provider selection, latency, token use and charges are
unmeasured. The latest retained [Terra billing
receipt](../writer_replay/pr40-evidence-contract.md) reports
`billing_not_active`. Funding restoration was unverified, so this run made
zero live dispatches and consumed zero additional pilot budget.

## Write, refresh, consent and evidence

- **Meeting accounts.** Desktop imports a finalized source through the source
  batch boundary. Import and correction enqueue synthesis. For a connected
  session, the user can authorize one meeting or enable background processing
  for the selected Memory route and credential. Saved connections bind
  background consent to the connection, provider, model, upstream and
  credential proof. If the provider stops admitting work, the background
  worker pauses. The lease and source frontier fence publication. Corrections
  invalidate stale accounts and a refresh can publish a supported new account.
- **Desktop retrieval.** The assistant sees notebook orientation, and the
  Memory investigator can follow summary leads. PR43 short synthesis stores a
  source ID and revision, whereas passage discovery previously required
  explicit offsets. The candidate gives a matching meeting account one
  opportunity to contribute a complete, active whole-source original that
  fits within 720 UTF-16 code units. It uses the existing last-slot and
  lexical-coverage rules. Long source leads need bounded spans or direct
  search. Search observes the original under the run fence, and the writer
  selects only statements offered from opened originals. The saved citation
  records exact offsets and can be reopened independently of the synthesis.
- **Personal Memory.** The toggle is session consent for the active Memory
  route. Reopen and reconnect require opting in again. Successful eligible
  user turns can be proposed once per canonical submission. The host checks
  exact quotes and scope, then applies the proposal against the observed
  profile revision. Current matching slots can enter Send. A scoped history
  lookup requires an eligible prior anchor. The store has separate paths
  for edit, conflict resolution, Forget, and reconciliation of deleted
  submissions. Personal values carry local attribution and source pointers.
  The archive citation protocol is reserved for meeting originals.
- **Remaining relevance and usage gaps.** Opening orientation can still carry
  an unrelated recent meeting account. Personal learning can dispatch when a
  turn has no new durable claim. The frozen history wording and longer new
  project candidate are additional Personal Memory follow-ups.

## Reproduction

Run the candidate from `apps/agp`:

```sh
flutter test --no-pub -j 1 --reporter expanded test/desktop_synthesis_ablation_test.dart
```

For the baseline, apply only the frozen fixture commit to PR43 and add
`--dart-define=agp.pr43Baseline=true`. Both arms print the score and usage
counters. The memory passage suite also checks Unicode offsets, length and byte
bounds, a corrected source before account refresh, and withdrawal.

Candidate verification used Flutter 3.47.6 and Dart 3.13.5. Desktop passed 386
tests with 12 skips in the serial suite, followed by all seven embedding tests
with the pinned native E5 bundle enabled. Memory passed 160 tests with two
skips, and Agent passed 343 with eight skips. Desktop and Memory analysis
were clean. The isolated Linux desktop built and hot-restarted using the
verified local E5 bundle. Temporary checkouts and build products stayed in
tmpfs.
