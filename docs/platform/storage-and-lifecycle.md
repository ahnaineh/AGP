# Desktop storage and process lifecycle

The Flutter host opens `workspace-v1` under the platform application-support directory. The workspace holds separate `memory.sqlite`, `chat.sqlite`, and `personal-memory.sqlite` databases along with local media, meeting records, preferences, and request metadata. The host owns an OS-level workspace writer lock. Library and test hosts can supply their own paths.

The memory database uses schema version 1. Source revisions and their eligibility are canonical. The search and embedding indexes are derived. The chat database journals submissions, execution status, and completed answers. The desktop saves references to original revisions, so a citation can be reopened after restart.

The media library writes audio into WAV files and records their timing and recovery state in its catalog. It reconciles interrupted writes on reopen. See [media recovery](../../packages/agp_media/README.md) and [capture and tray controls](../subsystems/capture/desktop-tray.md).

Opting to remember a provider key uses the desktop keyring. A backup must account for the SQLite stores and referenced media. Retention settings, encryption, and backup/restore policy are tracked in the [data policy](data-policy.md).
