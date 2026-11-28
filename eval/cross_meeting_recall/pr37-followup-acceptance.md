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
