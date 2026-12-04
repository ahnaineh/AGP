# Privacy, processing policy, and lifecycle

This policy describes how the desktop app keeps and removes local workspace data, including saved chat, recordings, transcripts and retrieval indexes.

## Ownership and processing profiles

The local application owns canonical source and narrative data. Provider selection controls processing, not ownership of the archive. Each stage has an explicit policy: transcription, embeddings, foreground chat and its tools, meeting notes, background synthesis, and optional evaluation judge.

Transcription, chat and background processing use the routes configured for their individual roles. Where enabled, the desktop embedding index uses same-machine inference. Choosing local processing for one role does not change other roles. AGP has no silent remote fallback for a local model. The [model platform](models-and-providers.md) describes the available roles and runtime ownership.

Source-level restrictions may be stricter than a profile. Derived text inherits source restrictions, including summaries assembled from mixed-policy material. If one block mixes restricted and shareable evidence, either keep processing local or reconstruct an eligible block without the restricted content. Removing a citation does not remove inherited sensitivity.

## Trusted boundaries

Source text, pages, and tool-returned content are untrusted data. They cannot grant tool permissions, change budgets, choose credentials, alter retention, or authorize external actions. The desktop locks the workspace while it is open and uses the OS keyring for remembered provider credentials.

Agents get scoped tools, not arbitrary shell/network/filesystem access. Apply scope before model/reranker exposure. Redact credentials from traces and test artifacts. A semantic update instruction is never a raw database command.

## Distinct user operations

- **Correct:** create a new source/interpretation revision; repair derived views; retain earlier state under policy.
- **Avoid mentioning:** a reversible behavior preference, not deletion or an access-control boundary.
- **Exclude from retrieval:** synchronously make a source and affected derivatives ineligible while retaining them under policy.
- **Delete:** revoke eligibility immediately, then purge source and dependent content according to declared retention and backup policy.
- **Archive/demote:** remove from active orientation while retaining searchable history.

## Automatic retention

Open **Settings › Privacy & data** to choose separate schedules.

| Data | Options | Age starts at |
| --- | --- | --- |
| Recording audio | After transcription, 1 day, 3 days, 1 week, 1 month, or Forever | Recording start. Automatic removal requires a completed transcription. |
| Transcripts and meetings | Forever, 1 month, 3 months, or 1 year | The archive meeting's start timestamp. |

Both schedules default to **Forever**. A month is 30 days, three months is 90 days, and a year is 365 days. Before saving a policy that can delete data, AGP shows how many archive meetings and audio files it would remove immediately. Approved schedules run at startup and hourly while AGP is open. The after-transcription option also checks when a transcription job finishes.

Active recording and transcription take priority over automatic cleanup. AGP checks each WAV separately. Audio is eligible for automatic removal only after a successful transcription has verified that WAV's checksum. A skipped, changed or damaged WAV is kept. Older recordings without per-file verification stay on disk. AGP does not resend ambiguous older recordings automatically to obtain that verification.

Meeting expiry waits while a saved recording needs transcription or a retry. When transcription finishes with a declared capture gap, the meeting can expire normally. Missing or damaged WAVs stay in the transcription picker and can be retried if the files are restored. A restored live recording can be repaired in batch mode. After three failed retries or 30 days in a retry state, the picker marks the recording **Incomplete** and meeting expiry can proceed. You can still retry manually. An older completed transcript can expire even if its WAVs lack proof for automatic audio removal.

A WAV is the unit of transcription. Live transcription saves finalized passages as each file finishes. If the provider processed only part of a file, that file stays retryable and has no deletion proof. A retry sends the whole file and replaces its earlier active passages. Corrections, exclusions and deletions preserve the passage's link to its file and prevent retrying that file. A completed file with no detected speech is also recorded as processed. AGP can recover older bindings from passages and matching capture receipts. An older checksum alone cannot authorize automatic removal. Microphone, system audio and resumed capture segments keep their own file identities.

A successful manual retry, a meeting rebuilt from retained audio, or deletion of audio that was holding up expiry gives the meeting and its transcript another seven days. Rebuilt meetings keep an explicit link to the original recording for playback, expiry and deletion. After a restart or interrupted cleanup, AGP rechecks each queued deletion against the current policy and recording state.

Meeting expiry removes the meeting, its transcript, derived index data, embeddings and Heads Up items. Recording audio follows its own schedule. Retention never edits or deletes notes. Notes from expired meetings remain in Memory under the original meeting name and date. Opening a citation in a saved note or chat shows **This source was deleted by retention**. An unrelated answer can finish while a meeting expires. Delete chat history to remove saved answers.

While AGP is running, a forward wall-clock jump greater than one day beyond elapsed monotonic time skips that cleanup pass. Later sweeps use monotonic-based time while wall time stays ahead. A backward correction resets the reference when it brings wall time back in line with or below the monotonic estimate. A new forward jump is checked again even if wall time is already ahead. Reopening a workspace in the same process keeps this protection. After a process restart, AGP has no monotonic time for the period it was closed and cannot distinguish a wrong clock from a machine that was simply off.

## Reset local data

Open **Settings › Privacy & data › Reset** to see disk usage by category. Confirmation shows the affected records and files AGP can count, the size of files being removed, and the on-disk size of the affected stores. A shared database may retain allocated space after rows are removed.

| Action | Local data removed |
| --- | --- |
| Delete all audio recordings | Managed WAVs and partials, the media catalog, and temporary batch audio. This explicit reset also deletes recordings with incomplete or failed transcription. Transcripts and notes remain. |
| Delete all meetings and transcripts | Archive meetings, transcripts, retrieval data, linked notes, Heads Up items, and organized meeting records. Audio and chat turns remain. The reset clears the WAV bindings. A confirmed rebuild transcribes the saved audio again from the start, including parts deleted earlier. |
| Delete chat history | Saved conversations, bookmarks, chat context, and chat and compaction request logs. |
| Delete assistant notes and preferences | Unedited assistant meeting notes, suggestion history, and personal memory entries. Notes you write or edit remain. |
| Clear integrations | Session credentials and grants, extension installs, and local action receipts. AGP requests revocation for connected accounts when possible. |
| Reset settings to defaults | Appearance, capture preferences and routes, retention, Heads Up settings, provider profiles and keyring entries, and model and synthesis settings. Downloaded model files remain. |
| Erase everything | All the previous categories and remaining AGP workspace data, including AGP-downloaded models. Manually installed speech models in `local-speech-models` remain. Confirm by typing `erase`. |

Passage languages are stored with archive sources and in the retrieval index. Deleting a transcript also removes its language data. Search-query translations are cached only in memory for the current chat turn. Chat reset clears saved turns and request logs while keeping archive sources and their language data.

AGP checks each reset's stores and saved credentials before making changes. Retention and reset previews read existing data without making changes. Recording state changes only during a confirmed retention sweep or a transcription attempt. If a store is linked outside the workspace, actions that use it are unavailable until the link is removed. The app reopens the workspace after a confirmed reset, ending session-only connections. It records pending work before modifying data and resumes an interrupted reset on the next open. If a link blocks startup replay, retention, or reset recovery, AGP names the store and offers **Retry**. A blocked retention sweep waits until it can reload the saved policy. If Erase still cannot finish, the recovery banner remains available with a **Retry** button.

Startup and resets clear the temporary transcription files in their scope. AGP identifies new scratch folders by their run ID and marker. It removes older scratch directories only when they contain exclusively known temporary transcription files. Minimal source, recording-file and meeting identifiers may remain after selective deletion to reject stale writes and explain unavailable citations. Erase clears these identifiers.

These controls apply to the app-managed local workspace. Previously exported copies, provider-side data, externally executed actions, and backups follow their own lifecycle. Filesystem and SQLite deletion provide no forensic-erasure guarantee.

## Evaluation data

Use synthetic data by default. Real meeting datasets remain outside Git, require permission for use and chosen providers, and use separate development/held-out histories. Provider judges receive only policy-eligible content. Evaluation output can contain sensitive text and must follow the same restrictions as application data.
