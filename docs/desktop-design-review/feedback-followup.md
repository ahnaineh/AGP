# Desktop feedback follow-up

Base is PR29 at `59b6b0a2dd29dd5ecdb8b0b6dcd2e5d466f416c4`. The comparison uses the same eight synthetic meetings and three saved answers, the ordinary desktop entrypoint, and 1440 × 900 X11 windows.

| PR29 | Follow-up |
| --- | --- |
| [Conversation](feedback-followup/01-pr29-conversation.png) | [Conversation and composer](feedback-followup/02-conversation.png) |

[Save an anchored assistant note](feedback-followup/03-save-note.png) · [Timed speaker segments](feedback-followup/04-segments.png)

## Behavior

- Chat has a single Send/Stop control. It cancels the active request and releases the composer when cancellation completes. Existing history paging, evidence, copying, and bookmarks remain available. A saved assistant note uses the answer text, assistant authorship, and the selected transcript span in the cited meeting.
- Background synthesis stores consent for an assigned connection, model, upstream, and credential. The app unlocks that route when the matching credential is available. A different credential leaves it waiting. Changing the assigned route requires consent again. Provider failures can pause the worker, and the account shows pending repair even with background synthesis off.
- The bundled E5 model indexes eligible material on-device. The first packaged launch migrates an old disabled preference to automatic indexing. Existing source exclusions and deletion tombstones continue to fence index entries.
- Deleting a meeting removes its managed recordings, transcript revisions, notes, heads-up summaries, and synthesized account. Audio assigned independently in the recording organizer stays available to those meetings. Existing chat remains readable, and affected citations become unavailable. The archive permanently reserves the deleted meeting ID. Restart retries local cleanup if the process stopped after the archive transaction.

## Publisher registration

The checked-in deployment configuration, build inputs, and GitHub repository variable and secret names exposed no publisher registrations for these apps. The package displays both integrations as unavailable. A publisher must provision the Google Desktop client ID and the PKCE-enabled Slack client ID before real account authorization can be tested. The desktop token exchanges use PKCE. [Release provisioning](../../apps/agp/README.md#release-provisioning-for-google-calendar-and-slack)

Native verification uses a local fixture, an isolated PipeWire graph, and software rendering. It covers the packaged X11 build and does not establish Wayland, real-account OAuth, or cloud provider delivery. An external provider can retain audio or text already sent to it. AGP cannot erase external copies or backups.
