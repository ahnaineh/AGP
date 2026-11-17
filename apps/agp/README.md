# AGP Linux desktop checkpoint

This is the application host for the existing pure-Dart AGP services, not a mock dashboard. It supports explicit transcript import, a canonical meeting/evidence browser, lexical search and user-triggered remote-provider investigations with durable results. The full application roadmap remains in force; this adds an integration track, not a reduced product scope.

## Run

From the repository root:

```sh
cd apps/agp
/home/ahnaineh/flutter/bin/flutter pub get --enforce-lockfile
/home/ahnaineh/flutter/bin/flutter run -d linux
```

For the release bundle:

```sh
cd apps/agp
/home/ahnaineh/flutter/bin/flutter build linux --release
./build/linux/x64/release/bundle/agp
```

Keep the entire `bundle` directory together, including `data` and `lib`. The executable includes the Dart runtime; end users do not need Flutter, Dart, Python or a repository checkout. It targets Linux x64 with GTK3, system SQLite3 and the usual Flutter Linux graphics/runtime libraries. It has been built and launched on this Linux host; portability to another distribution has not been tested. Build dependencies: Flutter 3.47.6/Dart 3.13.5, clang, CMake, Ninja, pkg-config, GTK3 development files and SQLite3. A distributable OS package/installer is a later packaging task.

## First use

1. Choose **Import text**. Supply stable meeting/source IDs, meeting title, explicit start instant with UTC offset, and timezone label. Paste text or choose a UTF-8 `.txt` file. Each source accepts up to 12,000 Unicode scalars and 48,000 UTF-8 bytes. Combining marks count separately. Oversized inputs are rejected in full. Split larger transcripts into named sources under the same meeting. Timestamps inside text remain text; no diarization or temporal passage alignment is invented.
2. The optional **synthetic example** is labelled throughout and contains no real meeting. It imports evidence only, never an answer. All answers require an actual provider invocation after Send.
3. Choose **Connect provider**, select OpenAI or Gemini, enter an exact provider model ID supporting the adapter's tool protocol, and enter your API key. There is no default model, credential discovery or connectivity/model call on Connect. The key is obscured and stays in process memory only; Disconnect/exit drops the app's references. The desktop does not use environment credentials or existing key files.
4. Ask a specific, independent question. Send permits remote processing of relevant transcript evidence. The assistant can delegate to the existing read-only MemoryAgent. Requests use the selected adapter only, with no retry/fallback. Open citation chips to inspect the exact original revision.
5. A correction reuses the meeting/source identities, increments the source revision by one and requires a reason. Existing meeting metadata is immutable. Previous source revisions and saved answers remain inspectable. Opening an old citation warns if a newer head exists; unavailable sources cannot be opened as valid citations.

## Contracts and intermediate boundaries

- Platform `getApplicationSupportDirectory()/workspace-v1` owns separate `memory.sqlite`, `chat.sqlite`, an OS writer lock and per-investigation metadata journals. Linux workspace permissions are restricted to the owner. The desktop checks the schema of an existing memory database in read-only mode before opening it for migrations. The selected text file is only read; canonical imported text lives in SQLite. No repository-relative runtime data or source manifest is created. There is no at-rest encryption/backup/deletion UI yet.
- Meeting plus source ingestion is transactional in `MemoryStore`. Canonical IDs, revision ordering, correction reasons and immutable meeting metadata are validated. Lexical search uses the actual current eligible source text, with a visible 100-result limit. Embeddings and memory synthesis are not connected in the desktop.
- Chat submission/start, terminal outcome and successful answer/citations are durable in `ChatStore`. Completed answer envelopes are split at Unicode scalar boundaries into bounded events. Interrupted/running work is explicitly recovered on startup; queued work is cancelled rather than replayed. Partial answers never render as completed. A native OS lock prevents another desktop process taking over the workspace writer.
- **Cross-turn context is incomplete.** Each Send invokes a fresh AssistantAgent run; persisted previous messages are not replayed as context. No cross-turn source provenance, compaction, branch/edit/regeneration or opaque continuation support is claimed. The agent's within-investigation tool/model loop and its provider continuations are supported and tested. This milestone remains open rather than treating saved single-turn results as completed conversation support.
- MemoryAgent search is read-only. Memory synthesis/update and external actions are unavailable in this UI. Read-only internal tools do not create external effects; no durable effect-dispatch/receipt integration is claimed. Effectful execution needs the planned hooks and correlated authoritative receipts before it can be enabled.
- Every question shares at most 8 model calls and 100 tool calls across parent/children, a 90-second deadline, 32,000-character context bound and the existing adapter body/output bounds (60,000-byte body, 2,048 output tokens per HTTP request). Cancellation aborts the owned HTTP client and can stop answer publication up to the SQLite commit; provider-side completion/charging cannot be undone. Journals contain metadata only, never keys/prompts/transcripts/answers. Dollar estimates in the existing journal are unverified bookkeeping, **not** a spending cap or invoice. Request/token limits are the enforced budget.
- Live evidence release retains the existing semantic-sequence/policy and exact revision fences. A concurrent evidence mutation fails the investigation rather than publishing stale text. Saved answers are explicitly historical outputs. Empty-citation conversational replies are marked as unverified meeting evidence. Valid citation provenance does not establish that every model claim is true.
- OpenAI Responses and Gemini GenerateContent remain narrow adapters. Explicit model IDs do not guarantee model access or compatibility. OpenAI aliases may resolve to their dated snapshot; foreign model identities fail closed. Unsupported output/protocols surface as clear failures, not invented answers. No model-quality claim or live-provider validation was made during this implementation.
- PR9 media storage is present on the base, but recording/capture/transcription are not connected. No microphone is opened. Local inference, continuous synthesis, insights/actions, full context management and the rest of the roadmap remain separate unfinished milestones.

## Offline validation

```sh
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter build linux --release
# Native debug shell with temporary labelled synthetic evidence; no provider:
flutter run -d linux --target tool/native_smoke.dart
```

The integration tests inject HTTP transports through the same controller/agent/adapters used by Send. They exercise both providers, delegation/search/read/citations, restart durability, source correction/conflict, cancellation, HTTP auth failure, shared budgets, stale release suppression and in-flight exit. Tests never read a credential or contact a provider. See [native evidence and acceptance](../../docs/demos/linux-desktop.md).
