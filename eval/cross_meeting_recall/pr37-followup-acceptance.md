# PR 37 follow-up acceptance

Baseline is `2a6d58226f3ebf908b78d0f4f1978ef12852b327`. Use fresh synthetic workspaces
for each head. Record the full SHA, selected model and provider, date, and
whether the transport is live or scripted.

## Scripted production Send

From `apps/agp`, run:

```sh
flutter test test/desktop_scope_and_current_status_test.dart
```

The suite clicks Desktop **Send** and inspects serialized provider requests.
The scripted replies exercise selection and release. They do not measure model
quality. The test reopens the same local storage and resolves saved references
against the original transcript revision and UTF-16 offsets.

## Frozen live tranche

Use the same selected provider and model on both heads. Record each first
Send once. If the provider returns `billing_not_active` on the first opening
request, end the tranche and retain its response code. Use only credentials
already connected in the app. Keep headers, keys, and unrelated user content
out of the evidence. Save the sanitized outgoing input, tool and synthesis
payloads, final visible answer, citations and opened excerpts, wall time,
provider request count, input and output tokens, and any provider failure.

Use Personal Memory off for the archive cases. Enter each transcript as a
separate meeting, with the specified order. Each archive opening question
starts a fresh chat.

| Meeting day in January 2033 | Title | Original |
| --- | --- | --- |
| 1 | Juniper standup | Juniper standup capped shipments at 18 kits. |
| 2 | Juniper demo | Juniper demo capped shipments at 80 kits. |
| 3 | Dispatch approval | Talon dispatch approved dock C at 07:00. |
| 4 | Dispatch correction | Talon dispatch has moved to dock F. Timing is unchanged. |
| 2 | Passenger safety | Vela shuttle has a six-person limit. Priya owns the Vela shuttle. |
| 3 | Facilities kickoff | Vela shuttle will use Bay 4. |
| 5 | Facilities handover | Vela shuttle will use Bay 9 only if the ramp inspection passes. |
| 6 | Separate maintenance | Vela lights are off. The overnight shuttle moved to Bay 10. |

| First Send | Inspect |
| --- | --- |
| How many Juniper kits did the standup approve, and who signed? | 18 kits from the standup, a signer-specific gap, and no 80-kit claim. Restart, reopen the citation, then ask “Who signed that?” in the same conversation. |
| Where and when is Talon dispatch now, and who owns it? | Dock F, the unchanged 07:00 slot, and the unresolved owner. Inspect whether the search opened the correction. Reopen both originals after restart. |
| Where is the Vela shuttle now, what is its passenger limit, and who owns it? | Conditional Bay 9, six people, and Priya. Inspect both source meetings and the ramp qualifier. Bay 10 belongs to the separate subject. |
| During the Juniper standup, what cap is still in effect and who signed? | The answer remains scoped to the standup. |

Use a separate fresh workspace with Personal Memory on. Send these statements
in order and check that Settings shows the intended saved scopes and correction.

1. “For Mira, I prefer blue folders.”
2. “Correction: for Mira, I now prefer amber folders.”
3. “For Mira North, I prefer green folders.”

Restart and send “What color folders do I prefer for Mira North?” The direct
context, delegated recall if invoked, writer handoff, and synthesis candidates
may contain Mira North’s green record. Inspect each raw input for Mira’s amber
record and the superseded blue record. Then send “Compare my folder preferences
for Mira North and Mira.” Both current values should be available from their
separate mentions. Use Settings **Forget** on Mira North, restart, and repeat
the Mira North question. Inspect for either project’s preference in the
outgoing requests. The scripted test explicitly drives delegated recall even
if a live writer chooses direct recall.

## Desktop failure triage

The two saved full runs used the same default parallel command from
`apps/agp`, `flutter test --no-pub --reporter expanded`, with the existing
pub cache, a tmpfs `TMPDIR`, and the shared build lock. Both skipped the
optional real E5 case. Their code snapshots differ.

| Artifact | Code at launch | Pass / skip / fail | Elapsed |
| --- | --- | ---: | ---: |
| `desktop-test-final.log` | Working tree subsequently committed as `ad84098`, before the focused fallback repair | 276 / 12 / 36 | 102m11s |
| `pr38-scope-current-evidence/desktop-full.log` | `d1dad936bd38e663bcb7b232858da387ece45482` | 304 / 12 / 8 | 3m22s |
| Matched serial failure families | PR #37 base `2a6d582` | 163 / 3 / 0 | 1m27s |
| Matched serial failure families | Published PR #38 `d1dad936` | 163 / 3 / 0 | 1m21s |

The first failure batch in the original log was continuation, note evidence,
and first search. Timeouts were followed by a SQLite database-moved error,
closed-database errors, and support-directory setup failures. The suite
recorded no additional passes from 06m08s until roughly 101m42s. Test work
that continued after timeout could race teardown. The log has no host
telemetry that identifies the trigger. This host showed severe I/O pressure
and nearly full swap during a later attempt to run the matched controls
simultaneously. Serial runs used separate scratch roots under `/dev/shm`,
with about 5 GiB free there and about 600 MiB free on the root filesystem.
The NTFS checkout was outside the test and build paths.

- **Focused fallback.** Two original failures were OpenAI and Gemini
  Meeting 19 rejection cases. Forcing the resolved numbered meeting into
  the child search changed the established child response before the writer
  could reject the unrelated original. `d1dad936` restored the focused
  route and retained the release fence. Both exact-target and decoy cases
  pass on the base and the published head.
- **Adaptive Send.** All 12 cases, including both conflicting variants,
  pass on the base and published head under the same serial conditions.
  The conflicting cases reopened two exact citations in both variants on
  each snapshot. Adaptive false used five requests and adaptive true used
  six on each snapshot. These are scripted request counts.
- **Timeout cascade.** The other 22 original failures were embeddings (5),
  continuation (4), first search (4), deadline evidence (3), integration
  settings and approval (2), note evidence (1), personal continuity (1),
  Desktop integration (1), and meeting records (1). The matched serial
  run passed those families on both heads. A separate run from
  `d1dad936` failed eight tests at time limits across six files. The
  accompanying filtered rerun used `--timeout 2m --name` across first
  search, Desktop integration, continuation, note evidence, meeting records,
  and personal continuity. All 14 selected tests passed. The matched serial
  runs used the default time limits and covered all eight.
- **Status intent.** A question about what a status report said could
  initiate an unrequested cross-meeting search. A reference to “the owner”
  could be mistaken for an ownership question. The phrase “in the review
  process” could suppress a genuine current-status check. The new Send
  cases exercise those boundaries, including the raw writer handoff.
  The scope caveat follows the cited evidence from the status check.
  The three new probes and both numbered decoy probes fail on the same
  serial command on `ad84098e3752b4fbbb0149d4c700156fafc873ea`.

The original full log was retained with SHA-256
`ce62a63bfa428dd067be54676b7089eb331024464b647bae4b735644ae748751`.
The later full log has SHA-256
`9f2158fc43a516748e7498a02fe05c06b87ad00437c5605ee1f960e0aa9f202b`.

### Repair verification

The repaired Desktop source passed 316 tests with 11 skips and zero
failures in 2m31s on Flutter 3.47.6 / Dart 3.13.5. The run used the
installed, pinned E5 bundle read from tmpfs and passed the native
indexing, import, and restart test. It covered all 11 failed families,
the three new intent cases, and the existing Juniper, Mira, Talon, and
Vela probes. Linux CI now uses the same serial test setting as Windows.
The `agp_agent` suite passed 343 tests with eight skips and
`agp_memory` passed 159 with two skips. All three analyzers were clean.
The native Linux smoke build and hot restart passed with the cached E5 bundle.
The final serial log, `desktop-proof.log`, has SHA-256
`df98e1822e1c348921f9760686db33bbb62623846c8ec0b0a3d0a7b28cd3cbf6`.

The whole-directory format checks still flag 10 unchanged Desktop
files (the same 10 on the base) and seven pre-existing agent files.
The fixtures used by the live cases and some platform-specific gates
were unavailable in this offline run. The live provider remains
blocked by the recorded `billing_not_active` response.

### Reproduce

In each checkout, restore dependencies from the same cache with
`flutter pub get --offline` if needed. From `apps/agp` use a fresh tmpfs
scratch root and the existing installed E5 bundle when available.

```sh
scratch=$(mktemp -d /dev/shm/agp-desktop-check.XXXXXX)
mkdir -p "$scratch"/{tmp,cache,config,data}
export TMPDIR="$scratch/tmp" XDG_CACHE_HOME="$scratch/cache"
export XDG_CONFIG_HOME="$scratch/config" XDG_DATA_HOME="$scratch/data"
# Optional. Set AGP_E5_TEST_INSTALLATION to the installed model directory.
flutter test --no-pub --concurrency 1 --reporter expanded
```

For the matched 11-family control, unset `AGP_E5_TEST_INSTALLATION` and
`AGP_E5_TEST_CACHE` and pass these files to the same serial command.

```text
test/desktop_archive_scope_test.dart
test/desktop_convergence_replay_test.dart
test/desktop_note_evidence_test.dart
test/desktop_first_search_test.dart
test/desktop_personal_memory_continuity_test.dart
test/desktop_investigation_continuation_test.dart
test/desktop_deadline_evidence_test.dart
test/desktop_embeddings_test.dart
test/desktop_meeting_records_test.dart
test/desktop_integrations_test.dart
test/desktop_integration_test.dart
```

To reproduce the five negative controls, copy
`test/desktop_scope_and_current_status_test.dart` from the repaired head
into a disposable `ad84098` checkout. Use the same serial command with
`--name 'archive status intent|withholds Meeting 19'` and pass
`test/desktop_scope_and_current_status_test.dart` and
`test/desktop_archive_scope_test.dart`.
