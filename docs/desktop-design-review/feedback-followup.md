# Desktop feedback follow-up

Base is PR29 at `59b6b0a2dd29dd5ecdb8b0b6dcd2e5d466f416c4`. The comparison uses the same eight synthetic meetings and three saved answers, the ordinary desktop entrypoint, and 1440 × 900 X11 windows.

| PR29 | Follow-up |
| --- | --- |
| [Conversation](feedback-followup/01-pr29-conversation.png) | [Conversation and composer](feedback-followup/02-conversation.png) |

[Save an anchored assistant note](feedback-followup/03-save-note.png) · [Timed speaker segments](feedback-followup/04-segments.png) · [Revised segment](feedback-followup/05-transcript-revised.png) · [Withdrawn citation](feedback-followup/06-citation-unavailable.png) · [Meeting deletion scope](feedback-followup/07-delete-meeting.png)

## Behavior

- Chat has a single Send/Stop control. It cancels the active request and releases the composer when cancellation completes. Existing history paging, evidence, copying, and bookmarks remain available. A saved assistant note uses the answer text, assistant authorship, and the selected transcript span in the cited meeting.
- Background synthesis stores consent for an assigned connection, model, upstream, and credential. The app unlocks that route when the matching credential is available. A different credential leaves it waiting. Changing the assigned route requires consent again. Provider failures can pause the worker, and the account shows pending repair even with background synthesis off.
- The bundled E5 model indexes eligible material on-device. The first packaged launch migrates an old disabled preference to automatic indexing. Existing source exclusions and deletion tombstones continue to fence index entries.
- Deleting a meeting removes its managed recordings, transcript revisions, notes, heads-up summaries, and synthesized account. Audio assigned independently in the recording organizer stays available to those meetings. Existing chat remains readable, and affected citations become unavailable. The archive permanently reserves the deleted meeting ID. Restart retries local cleanup if the process stopped after the archive transaction.

## Publisher registration

The checked-in deployment configuration, build inputs, and GitHub repository variable and secret names exposed no publisher registrations for these apps. The package displays both integrations as unavailable. A publisher must provision the Google Desktop client ID and the PKCE-enabled Slack client ID before real account authorization can be tested. The desktop token exchanges use PKCE. [Release provisioning](../../apps/agp/README.md#release-provisioning-for-google-calendar-and-slack)

Native verification uses a synthetic workspace, an isolated PipeWire graph, and software rendering. The replay used a synthetic WAV finalized by the production media writer. Hardware capture, Wayland, real-account OAuth, and live cloud delivery remain unverified. Provider and backup copies are outside local meeting deletion.

## Build and checks

- Linux amd64 Debian package, 116,022,750 bytes. SHA-256 `a4bd4a5dcb56b6010a06a4692a6483eee290f33c0cd5d1d211e2e702c213dc14`. Built from runtime commit `38627c5d9674bf6af53c4737bb4162179486700b`. Subsequent commits contain tests, replay tooling, and documentation.
- The archive passed `sha256sum -c` and the extracted executable resolved all runtime libraries on the test host. The release used the existing build-volume source stage, cache, and pinned E5 bundle.
- Flutter analysis reported zero issues. The broad local run passed 142 cases and skipped four fixture-gated cases. Its four failing cases all passed in the subsequent eight-case targeted run after the test fixes. The media deletion and retained shared WAV test passed separately.
- GitHub Actions reported that jobs could not start because of account payment or spending-limit restrictions.
- The extracted app saved an assistant-authored note at the cited 43-second passage. It revised the text while retaining the speaker and time, then removed both revisions through Meetings. After deleting the source meeting and a saved recording through the same UI, a fresh packaged launch showed both tombstones, seven remaining meetings, three retained chat turns, and zero WAVs or index entries for the deleted material. [After restart](feedback-followup/08-after-restart.png)
