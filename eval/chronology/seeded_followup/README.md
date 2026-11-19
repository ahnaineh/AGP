# Seeded HarborPulse original-target follow-up

This case asks **“Was that the original target?”** through the desktop after
reopening a profile with one historical turn. The first question, **“When did
the HarborPulse demonstration happen?”**, is seeded once and never dispatched.
Run either seed independently. The existing three-turn chronology replay
continues to measure the first question, the reopened follow-up, and the
pre-retrospective control in sequence. Report this independent case under
`seeded_scripted_desktop`; reserve autonomous grades for a subsequent
autonomous run. [Frozen rubric](../README.md)

## Inputs and isolation

| Seed | Saved run under `eval/runs/` | Seeded state |
|---|---|---|
| `--failed` | `chronology-f3ded2d.m4jmoyvb` | Failed with `deadline`, no answer |
| `--completed` | `chronology-2744a41.1QPjgab2` | Succeeded with its saved first answer, which left the year unresolved |

Each run directory supplies `original.txt`, `live/full/memory.sqlite`, and
`live/full/chat.sqlite`. [The launcher](run.py) pins all three byte digests
per seed, verifies the checked-in compressed trace, and checks that the trace
binds the exact full archive and original. It reads the historical chat from
verified bytes in read-only memory, stops at the first terminal event, and
cross-checks the question, status, reason and full first answer against the
trace. Historical stores and evidence are inputs. The checkout at `5e4f437`
runs the case using the earlier supported revision-1 archive and account.

Each attempt gets a new process, private support directory, and chat database.
The launcher stages only the verified original and matching memory database
plus the filtered prior turn. For a completed turn it preserves the first
answer text and citation envelope and drops investigation checkpoints. It
copies no historical chat file, later turns, partial-passage records,
wire responses, or scoring material into the attempt. Normal archive-derived
notebook briefing remains enabled. The desktop probe checks that the writer
gets exactly one prior turn and that the investigator gets only its question
for conversation context. Neither receives continuation hints. [Desktop probe](../../../apps/agp/test/harborpulse_seeded_followup_test.dart)

## Offline demo and tests

Run from the checkout root with Python 3.11+ with SQLite deserialize support,
Flutter dependencies already resolved locally, and system SQLite.

```bash
python3 -B -m unittest discover -s eval/chronology/seeded_followup -v
python3 -B eval/chronology/seeded_followup/run.py \
  --failed eval/runs/chronology-f3ded2d.m4jmoyvb \
  --completed eval/runs/chronology-2744a41.1QPjgab2 \
  --output /tmp/harborpulse-seeded-followup.json
(cd apps/agp && dart analyze --fatal-infos test/harborpulse_seeded_followup_test.dart)
```

The output path must be new. Each selected seed runs twice by default. The
launcher checks equality of the prior wire context, passages, selected
statements, answer, citations and request accounting across the attempts.
Timing is recorded separately. The probe seeds with `ChatStore`, opens and
closes the real `DesktopController` over its normal persistent stores, calls
`ask` with the fixed question, then reopens again to read the saved answer and
resolve its citations through the desktop citation reader.

The offline responder uses the task's subject and current tool handles. It
asks for one three-hit search and expands the proposal and replacement
identified from the search results. It selects offered statement IDs using
wording cues from the delivered evidence. The transport checks the request
shape, tool allowlist, unique bodies, one configured investigation, at most
eight requests, 60,000 bytes per request and 2,048 output tokens. It responds in
process, denies HTTP client creation during `ask`, and checks the desktop
journal for one successful outcome per scripted dispatch. The demo requires
no provider credential, paid call, synthesis, or retry. The seed preparation
and `DesktopController.ask` client boundary can be reused for a separately
authorized autonomous attempt with its own admission and accounting guard.

## Gold and observed result

The launcher verifies the frozen rubric and scorer hashes. After the worker
exits, the scorer verifies original UTF-16 intervals separately for
retrieval, writer handoff and reopened citations. It requires complete ranges
for the original public proposal and its replacement at all three stages.
The gold requires the answer to identify December 18, 2026 as the tentative
public demonstration target and explain its supersession and the scope change
to a restricted site walk. Any occurrence claim needs retrospective support.
The report lists these semantic checks for review independently of citation
coverage.

Both scripted seeds used six model-shaped dispatches, four tool calls and
21 internal operations. The proposal `[5420, 7539)` and replacement
`[39600, 41720)` reached the writer and reopened verbatim. Both scripted
answers quoted the public proposal, supersession, and small site-walk
proposal. They omitted 2026 and did not meet the full semantic rubric. These
runs verify the seeded execution path and evidence delivery. Autonomous tool
choice, semantic performance and any provider deadline behavior remain
unmeasured.

## Timeout attribution

The frozen failed seed records a 90-second desktop turn deadline. The first
two dispatches returned verified responses. Dispatch 3 entered the guard
with three opened originals in a 12,699-byte investigator request. The
adapter recorded `cancelled`, the guard recorded `response_unverified`,
and the saved turn ended with `deadline`. This locates the cancellation
while a request was outstanding. The trace lacks per-request timestamps and
verified receipt or usage for dispatch 3. Local execution time, network time,
and provider processing time cannot be apportioned from that trace. [Frozen timeout report](../run-f3ded2d.md)

The offline report records monotonic microseconds from entry to `ask` for
each dispatch fence, local mock entry, mock reply readiness, and total
`ask` duration. Intervals between mock calls include local adapter, runtime,
tool and scheduling work. This instrumentation measures the current local
replay and supplies no retrospective estimate of provider latency.
