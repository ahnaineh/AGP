# Desktop storage and process lifecycle

Status: **Drift/SQLite and same-machine inference agreed; directory layout and recovery mechanisms proposed**. This is shared infrastructure for the whole application, not memory-only storage.

## File placement and database ownership

Flutter does not require a special file format. The host chooses platform-appropriate directories using `path_provider`, then passes explicit paths into the pure Dart engine. The CLI/evaluation host supplies temporary directories without Flutter. Drift's native database implementation supports Windows and Linux. [Drift platforms](https://drift.simonbinder.eu/platforms/), [path_provider](https://pub.dev/packages/path_provider).

Proposed storage layout:

- **Internal application data:** a private, durable application-support location for the managed SQLite database, migration state and internal configuration. Store sources/text, notebook revisions, chat events, jobs, references and media metadata in the database. This location is not a cache or backup guarantee.
- **Recording library:** user-generated media in an app-specific documents location or explicitly chosen library folder. Large audio stays in files, referenced by stable media IDs and relative paths under a registered root. Avoid hard-coded Windows/Linux paths and executable/repository directories. Keep exports distinct from managed originals.
- **Cache:** temporary conversions and genuinely rebuildable artifacts. Never put the only recording, transcript, chat history or notebook copy here. Deletion must reach caches and retained derived contexts.
- **Secrets:** a platform credential-store adapter, selected separately. File placement alone does not encrypt data; API keys do not belong in ordinary settings or notebook exports.

`path_provider` distinguishes support files from user-generated documents. Exact library UX, retention and encryption remain open. [Support directory](https://pub.dev/documentation/path_provider/latest/path_provider/getApplicationSupportDirectory.html), [documents directory](https://pub.dev/documentation/path_provider/latest/path_provider/getApplicationDocumentsDirectory.html).

Database commits and filesystem writes are not one atomic transaction. Proposed media workflow: create a pending record, write a temporary file, finalize within the same filesystem, then mark ready; reconcile interrupted writes on startup. Handle disk-full/permission failures and verify file integrity. Backups need a consistent database plus referenced media manifest; copying a live SQLite file while ignoring its WAL is insufficient. Library moves need verified copies and a recoverable root switch.

Keep database work off the UI isolate. Drift supports managed database isolates; independent instances on one file do not automatically synchronize reactive query notifications. Define connection ownership and communication, including any future background process. An isolate does not keep running after its process exits. [Drift isolates](https://drift.simonbinder.eu/isolates/), [SQLite WAL](https://www.sqlite.org/wal.html).

SQLite FTS5 is the lexical-search candidate; start with an exact-vector reference for evaluation. sqlite-vec remains a separate packaging/measurement decision. Drift does not select an embedding model or vector index. [Drift extensions](https://drift.simonbinder.eu/sql_api/extensions/), [sqlite-vec](https://github.com/asg017/sqlite-vec).


## Application lifecycle and resource ownership

Closing a window, remaining in the tray, stopping a recording, cancelling one agent run and exiting the process must have distinct behavior. Exact UI and OS service/autostart choices remain open. An app-managed inference helper may be a separate process on the same machine; app-owned code remains Dart. If a helper is used, design startup/readiness, local access, shutdown, crash recovery and orphan-process cleanup.

Local model files belong in a managed model-library location, separate from user recordings and rebuildable caches. Track artifact identity and integrity, available disk space and download state. Do not remove the active embedding model during a replacement-index build if queries still need it. Offline inference should work after required artifacts are available. No inference runtime or artifact format is yet selected.

Recording, transcription, foreground chat, embedding batches and synthesis may compete for CPU/GPU/RAM. Proposed scheduling prioritizes live capture and interactive work, bounds background batches, and supports pause/resume. Concrete limits require target-hardware measurements. Database isolation avoids UI blocking; it is not a substitute for inference resource scheduling.

See [embedding migration](embedding-index.md), [model platform](models-and-providers.md) and [data policy](data-policy.md).
