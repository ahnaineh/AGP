# AGP

AGP is a local meeting-memory assistant for Linux and Windows x64. Import a transcript or record a meeting on Linux or Windows, then ask questions across your archive and open the original text behind each citation. AGP stores recordings, transcripts, notes, and chat history on your machine. It runs the bundled E5 embedding model locally. Chat uses the model and provider you configure.

## Build and run

Use Flutter 3.47.6 with Dart 3.13.5, as pinned in CI. On Linux x64, install Clang, CMake, Ninja, pkg-config, and the GTK3, SQLite3, and libsecret development packages. Recording also requires PipeWire and its command-line tools.

```sh
cd apps/agp
flutter pub get --enforce-lockfile
flutter run -d linux

flutter build linux --release
./build/linux/x64/release/bundle/agp
```

On Windows x64, install Visual Studio with the **Desktop development with C++** workload and enable Developer Mode for Flutter plugin symlinks. Run these commands from the repository root in PowerShell:

```powershell
cd apps/agp
flutter doctor -v
flutter pub get --enforce-lockfile
flutter run -d windows
flutter build windows --release
.\build\windows\x64\runner\Release\agp.exe
```

The first build downloads and verifies the local E5 model and native libraries. To run a prebuilt copy, download **agp-windows-x64** from a successful **Desktop validation** workflow run, extract the whole ZIP, and open **agp.exe**. [Desktop validation builds](https://github.com/ahnaineh/AGP/actions/workflows/desktop.yml).

Keep the whole release bundle together. Import a transcript in **Meetings**, choose a chat model in **Settings**, then ask a question in **Chat**. See the [desktop guide](apps/agp/README.md) for setup and testing.

## How answering works

```text
question -> Genkit tool loop <-> search and read
                 |
                 v
           cited answer -> publish fence -> saved reply
```

The assistant decides when to list meetings, search transcripts, read original text, or use notes. Search ranks speaker-turn chunks with FTS5 BM25 and fuses those ranks with E5 semantic ranks when available. The host issues citation handles for evidence shown to the model. Before the desktop saves a reply, it checks the cited sources under the store's write lock. Withdrawn evidence blocks publication. Citations to superseded revisions are shown as historical.

Background synthesis uses a separate writer to maintain meeting summaries. The answering loop can read those summaries and lets the model use meeting-note and personal-memory tools when the desktop supplies them.

## Packages

| Package | Purpose |
| --- | --- |
| [apps/agp](apps/agp/README.md) | Flutter desktop app for recording, transcription, archive browsing, and chat. |
| [agp_agent](packages/agp_agent/README.md) | Genkit answering loop, model adapters, citation validation, and synthesis adapters. |
| [agp_chat](packages/agp_chat/README.md) | Durable chat journal, run state, and bounded prompt assembly. |
| [agp_memory](packages/agp_memory/README.md) | Drift/SQLite source revisions, chunk search, evidence checks, synthesis, and retrieval benchmarks. |
| [agp_local_embeddings](packages/agp_local_embeddings/README.md) | Verified Linux and Windows x64 E5 artifacts and local CPU inference. |
| [agp_memory_embeddings](packages/agp_memory_embeddings/README.md) | E5 encoder implementation for the memory index. |
| [agp_capture](packages/agp_capture/README.md) | Platform-neutral capture contract and meeting presence signals. |
| [agp_capture_linux](packages/agp_capture_linux/README.md) | PipeWire route discovery and audio capture. |
| [agp_transcription](packages/agp_transcription/README.md) | Timestamped transcription contracts and a local whisper.cpp adapter. |
| [agp_meeting_records](packages/agp_meeting_records/README.md) | Revisioned meeting organization, recording intervals, and speaker records. |
| [agp_media](packages/agp_media/README.md) | Local WAV segments, durable catalog, and recovery. |

See the [documentation index](docs/README.md) for architecture, product scope, and platform guides. Keep private transcripts, recordings, credentials, and runtime databases out of Git.
