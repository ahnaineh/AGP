See the [Yari Windows preview](../../docs/yari-windows-preview.md) for the new Windows runner and branding.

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

Keep the entire `bundle` directory together, including `data`, `lib` and
`licenses`. The bundle includes the Dart runtime and SQLite. Linux x64 needs
GTK3, libsecret and the usual Flutter Linux runtime libraries. Capture uses
PipeWire and its command-line tools.
Builds require Flutter 3.47.6, clang, CMake, Ninja, pkg-config and the development
packages for GTK3, SQLite3 and libsecret. To create the same archive layout as CI:

```sh
tar -C build/linux/x64/release/bundle -czf agp-linux-x64.tar.gz .
```

Linux x64 builds resolve the pinned E5 CPU bundle at build time and include
it under `data/embedding-models`. The installer verifies file sizes and SHA-256
digests. For an offline build with Flutter and pub dependencies already cached,
set `AGP_E5_PACKAGE_SOURCE` to the absolute path of an existing verified bundle
or its parent and run `flutter build linux --release --no-pub`. Model licenses
and dependency notices ship under `licenses/e5`.

On launch, a workspace without an embedding preference discovers the shipped
model beside the executable and indexes eligible transcripts locally. Use
**Settings → Local embeddings → Turn off** to persist an opt-out. The app
reopens the saved index on later launches and uses the bundled model from the
current app location. Exact transcript search is available while indexing.

## Windows validation

Windows headless speech, SQLite and citation checks are tracked in
[validation status](../../docs/validation-status.md). The real-audio acceptance
uses local models and a scripted answer transport; its measured coverage and
CPU cost are in the [audio-chain report](../../eval/speech/results/windows-audio-chain-2026-11-25.md).

The repository currently has no Windows desktop runner or native Windows audio
capture. Transcription controls and the bundled E5 provider still depend on the
Linux host. Passing headless tests does not provide a buildable Windows desktop
application. Linux remains required and has its own deferred validation list.

## First use

1. Choose **Import text**. Supply stable meeting/source IDs, meeting title, explicit start instant with UTC offset, and timezone label. Paste non-blank text or choose a UTF-8 `.txt` file. Each source revision accepts up to 256 KiB (262,144 UTF-8 bytes). The app saves the complete accepted text, including whitespace and line endings. Oversized inputs are rejected in full. Split larger transcripts into named sources under the same meeting. Timestamps inside text remain text.
2. In **Meetings**, the optional **synthetic example** is labelled throughout and contains no real meeting. It imports evidence only, never an answer. Provider answers require a request after Send. Explicit meeting-note actions run locally.
3. Open **Chat → Connect provider** or **Settings → Chat provider**. Choose **Session only** to enter an OpenAI or Gemini model ID and API key for this run, or **Add profile** to save the provider and model for later. A profile remembers its key only when you opt in, and then stores it in the desktop's default Secret Service keyring. Connect explicitly after each restart. Connect makes no provider request and uses only the key you enter or the key attached to the selected profile. If the keyring is locked, missing a key, or unavailable, you can enter a session key. After deleting or replacing a remembered key, use **Retry keyring cleanup** if the app reports that removal is pending.
4. Ask a specific question or follow up on an earlier turn. Choose **Send** or press **Ctrl+Enter**. Send permits remote processing of recent conversation context and relevant transcript evidence. The assistant can delegate to the existing read-only MemoryAgent. Requests use the selected adapter only, with no retry/fallback. Open citation chips to inspect the exact original revision. **Answer details** shows provider and operation counts.
5. A correction reuses the meeting/source identities, increments the source revision by one and requires a reason. Existing meeting metadata is immutable. Previous source revisions and saved answers remain inspectable. Opening an old citation warns if a newer head exists; unavailable sources cannot be opened as valid citations.

Ask a broad question like “What are these meetings about? What are the 10
main points?” in the chat. The assistant reviews the archive in batches of
three, newest first, and selects up to ten highlights with citations to current
originals. Questions about recent or named meetings, a time range, a topic, or
a specific decision use focused search.

The chat shows how many eligible meetings the overview has visited. Under the
shared eight-request budget, a direct overview can visit up to 21 meetings in
one Send. A question that takes a model request to route can visit up to 18.
The same 90-second deadline and 100-operation cap apply. A meeting can contribute
up to three sampled windows and four account-guided passages. Coverage reports
which fraction of eligible meetings was visited and how many had partial or
missing transcript coverage. Visiting every meeting still leaves some transcript
text unread.

After reaching a limit or being interrupted, choose **Continue overview** or
type “Continue the overview” in the same chat. Progress is saved locally after
each completed batch and survives reopening the app. Only an explicit Send or
Continue authorizes more requests. Changes to the archive or processing policy
restart coverage against the current originals. The local checkpoint contains
the original question, coverage counts and a bounded set of cited highlights.

Open **Record** and use **Audio routes** to save a microphone, an app playback
stream, or both. Choose **Start meeting** to record. After stopping, open
**Saved media** from the same controls to inspect the local tracks. **Meetings**
contains **Transcribe**, **Meeting records**, and exact transcript search. See [Linux capture and tray controls](../../docs/subsystems/capture/desktop-tray.md)
for requirements and a private-graph verification run.

Use **Notes** in the recording overlay to save notes with the current audio
time. Notes entered while paused have no audio anchor. Open **Notes** from
the notebook after capture to review or add a note. To correct a saved note
from Chat, enter `Fix note "original wording" to corrected wording`.
The local action keeps the original audio anchor and links the updated note
from the saved turn.

**Settings → Personal memory** lets you review, edit, and forget saved
preferences. Learning and recall require a separate session opt-in after
connecting a chat provider. Personal memory and meeting notes have separate
controls and records.

Open **Settings** for the chat provider, local embeddings, recording controls,
and the workspace path. Background synthesis starts off each session. You can
review it during provider setup or under **Settings → Background synthesis**.
Enabling it is a separate step. It permits eligible queued and future transcripts
to be sent to the selected provider and may incur charges.

## Contracts and intermediate boundaries

- Platform `getApplicationSupportDirectory()/workspace-v1` owns separate `memory.sqlite`, `chat.sqlite`, an OS writer lock, per-investigation metadata journals, and the latest in-progress overview checkpoint. Linux workspace permissions are restricted to the owner. The desktop checks the schema of an existing memory database in read-only mode before opening it for migrations. The selected text file is only read; canonical imported text lives in SQLite. No repository-relative runtime data or source manifest is created. There is no at-rest encryption/backup/deletion UI yet.
- Meeting plus source ingestion is transactional in `MemoryStore`. Canonical IDs, revision ordering, correction reasons and immutable meeting metadata are validated. Lexical search uses the actual current eligible source text, with a visible 100-result limit. The [Meeting account action](../../docs/subsystems/memory/desktop-synthesis.md) can synthesize one eligible short meeting on demand.
- Chat submission/start, terminal outcome and successful answer/citations are durable in `ChatStore`. Completed answer envelopes are split at Unicode scalar boundaries into bounded events. Interrupted/running work is explicitly recovered on startup; queued work is cancelled rather than replayed. Partial answers never render as completed. A native OS lock prevents another desktop process taking over the workspace writer.
- Each Send starts a fresh assistant run with bounded context assembled from the durable journal, including after reopening the app. Earlier questions and eligible cited answers are conversation context. A correction can invalidate the reuse of an earlier answer without removing it from the visible journal. Uncited answers and answers with any unavailable citation are omitted from the prompt. Final citations must come from evidence collected in the new run. The app compacts eligible older context into a local continuation note as history grows, and reuses it after restart. Branching, editing, regeneration, and provider-managed continuations remain separate work.
- MemoryAgent search is read-only. Explicit meeting synthesis publishes only through the bounded, lease-bound worker. Read-only internal tools do not create external effects; no durable effect-dispatch/receipt integration is claimed. Effectful execution needs the planned hooks and correlated authoritative receipts before it can be enabled.
- Every question shares at most 8 model calls and 100 operations across parent and children. Saved answers show the model tool calls and internal operations charged to that combined limit. Investigations have a 90-second deadline and a 32,000-character context bound. The adapter caps each HTTP request at a 60,000-byte body and 2,048 output tokens. Cancellation aborts the owned HTTP client and can stop answer publication up to the SQLite commit. Provider-side completion and charges may still occur. Journals contain metadata only. Dollar estimates in the journal are unverified bookkeeping. The enforced limits are based on requests and tokens.
- The transport checks chat and archive freshness before each provider request. Publication holds the archive sequence/policy fence while the chat transaction checks the current run and journal head. Saved answers are explicitly historical outputs. Empty-citation conversational replies are marked as unverified meeting evidence. Valid citation provenance does not establish that every model claim is true.
- OpenAI Responses and Gemini GenerateContent remain narrow adapters. Explicit model IDs do not guarantee model access or compatibility. OpenAI aliases may resolve to their dated snapshot; foreign model identities fail closed. Unsupported output/protocols surface as clear failures, not invented answers. No model-quality claim or live-provider validation was made during this implementation.
- Linux capture uses explicitly saved PipeWire routes and writes independent WAV tracks to the workspace media catalog. Native playback presence can offer capture. After stopping capture, **Transcribe** opens the [local Whisper.cpp workflow](../../docs/subsystems/transcription/README.md#desktop-workflow) and saves timestamped evidence for notebook search.

## Offline validation

```sh
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter build linux --release
# Native debug shell with temporary labelled synthetic evidence; no provider:
flutter run -d linux --target tool/native_smoke.dart
```

The integration tests inject HTTP transports through the same controller/agent/adapters used by Send. They exercise both providers, delegation/search/read/citations, restart durability, source correction/conflict, cancellation, HTTP auth failure, shared budgets, stale release suppression and in-flight exit. Tests never read a credential or contact a provider. See [native evidence and acceptance](../../docs/demos/linux-desktop.md).

To reproduce the overview in the Linux window with a scripted transport and
13 synthetic meetings, build the offline target and give it a fresh workspace.

```sh
flutter build linux --debug --target tool/native_overview.dart
overview_workspace="$(mktemp -d)"
./build/linux/x64/debug/bundle/agp "$overview_workspace"
```

Enter `what are these meetings about what are the 10 main points`. To check
restart, launch with a second fresh workspace and add `--interrupt`. Once
progress reaches six meetings, terminate that fixture process and reopen the
same workspace without `--interrupt`. Click **Continue overview**. The fixture
prints batch numbers and request counts to stdout.

Set `AGP_TRANSCRIPT_FIXTURE` to an absolute path to a private UTF-8 transcript to include it in the byte-for-byte reopen test. The synthetic long-transcript test runs by default.

### Release provisioning for Google Calendar and Slack

Build the Linux bundle with `bash tool/build_linux_release.sh`. The publisher
sets public client IDs in the build environment or the matching GitHub Actions
repository variables.

| Build variable | Publisher registration |
| --- | --- |
| `AGP_GOOGLE_DESKTOP_CLIENT_ID` | A Google Cloud OAuth **Desktop app** client. Enable Calendar API and configure the consent screen and test users or production verification. AGP uses a dynamic IPv4 loopback port and S256 PKCE. [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app) |
| `AGP_SLACK_DESKTOP_CLIENT_ID` | A Slack app with PKCE enabled and the exact redirect `http://localhost:42813/agp/oauth`. Configure its user scopes for channel history. Workspace installation approval may apply. [Slack desktop PKCE](https://docs.slack.dev/authentication/using-pkce/) |

Set `AGP_GOOGLE_DESKTOP_WRITE=true` or `AGP_SLACK_DESKTOP_WRITE=true` to
offer access for reviewed event creation or reviewed Slack posts. The
publisher must configure the corresponding scopes. The person connecting
still chooses the access and approves individual workspace destinations
and writes in AGP.

The build accepts public IDs and permission flags. Both token exchanges use
PKCE. Keep OAuth client secrets, service-account keys, and access tokens out
of the build inputs. An absent ID disables the corresponding connection
row and shows “Unavailable in this build.”
