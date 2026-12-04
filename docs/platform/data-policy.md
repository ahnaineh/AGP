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

Active recording and transcription take priority over automatic cleanup. AGP checks each WAV separately. Audio is eligible for automatic removal only after a successful transcription has verified that WAV's checksum. A skipped, changed or damaged WAV is kept. Older recordings with unknown per-file completion stay until AGP can verify the individual WAVs through transcription.

Meeting expiry waits while a saved recording needs transcription, verification or a retry. A successful transcription with permanent capture gaps is complete with gaps and can expire. If you delete audio that was deferring a meeting's expiration, the meeting and its transcript get seven more days before they can expire. After a restart or interrupted cleanup, AGP rechecks each queued deletion against the current policy and recording state.

Meeting expiry removes transcripts, derived index data and embeddings, assistant notes and Heads Up items. Your notes are kept as standalone notes in Memory under the original meeting name and date. Chat threads keep their saved turns and show **This source was deleted by retention** when opening an expired citation. An unrelated answer can finish while a meeting expires. Delete chat history to remove saved answers as well.

While AGP is running, a forward wall-clock jump greater than one day beyond elapsed monotonic time skips that cleanup pass. Later sweeps use monotonic-based time until the clocks agree again. After a restart, AGP has no monotonic time for the period it was closed and cannot distinguish a wrong clock from a machine that was simply off.

## Reset local data

Open **Settings › Privacy & data › Reset** to see disk usage by category. Confirmation shows the affected records and files AGP can count, the size of files being removed, and the on-disk size of the affected stores. A shared database may retain allocated space after rows are removed.

| Action | Local data removed |
| --- | --- |
| Delete all audio recordings | Managed WAVs and partials, the media catalog, and temporary batch audio. This explicit reset also deletes recordings with incomplete or failed transcription. Transcripts and notes remain. |
| Delete all meetings and transcripts | Archive meetings, transcripts, retrieval data, linked notes, Heads Up items, and organized meeting records. Audio and chat turns remain. Retained recordings can be transcribed into a new meeting. |
| Delete chat history | Saved conversations, bookmarks, chat context, and chat and compaction request logs. |
| Delete assistant notes and preferences | Assistant-authored meeting notes, suggestion history, and personal memory entries. User-authored notes remain. |
| Clear integrations | Session credentials and grants, extension installs, and local action receipts. AGP requests revocation for connected accounts when possible. |
| Reset settings to defaults | Appearance, capture preferences and routes, retention, Heads Up settings, provider profiles and keyring entries, and model and synthesis settings. Downloaded model files remain. |
| Erase everything | All the previous categories and remaining workspace files, including downloaded models. Confirm by typing `erase`. |

Passage languages are stored with archive sources and in the retrieval index. Deleting a transcript also removes its language data. Search-query translations are cached only in memory for the current chat turn. Chat reset clears saved turns and request logs while keeping archive sources and their language data.

The app reopens the workspace after a confirmed reset, ending session-only connections. It records pending work before modifying data and resumes an interrupted reset on the next open. Meetings reset, Erase and startup clear temporary local transcription files left by interrupted runs. Minimal source and meeting identifiers may remain after selective deletion to reject stale writes and explain unavailable citations. An erase clears these identifiers along with the rest of the workspace.

These controls apply to the app-managed local workspace. Previously exported copies, provider-side data, externally executed actions, and backups follow their own lifecycle. Filesystem and SQLite deletion provide no forensic-erasure guarantee.

## Evaluation data

Use synthetic data by default. Real meeting datasets remain outside Git, require permission for use and chosen providers, and use separate development/held-out histories. Provider judges receive only policy-eligible content. Evaluation output can contain sensitive text and must follow the same restrictions as application data.
