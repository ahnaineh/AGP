# Duo

**Your private meeting assistant.** Duo is a desktop app for Windows and Linux x64 that records meetings, transcribes them live, and answers questions about them with citations to the exact words that were said. Recordings, transcripts, notes and chat history stay on your machine. Search runs locally (BM25 plus a bundled E5 embedding model). Only the chat and transcription providers you choose see the text you send them.

EECE 503P project by Ali Hnaineh and Aseel Mousa. The code and package names still use the original project name, AGP (the binary is `agp` / `agp.exe`).

## What Duo does

| Area | What you get |
| --- | --- |
| **Record** | One-click recording of the microphone and system audio. Duo notices when a call starts and offers to record it, and can stop when the call ends. Audio is saved in 30-second WAV segments, so a crash loses at most the last unsaved segment. Duo hides its window from screen sharing and screen recording. |
| **Live transcript** | Speech streams to Speechmatics or Deepgram while you record and the transcript appears as people talk. Saved audio can also be transcribed later, or a local Whisper engine can be used. A shared vocabulary of names and jargon is sent to every speech engine. You can also import audio, video and subtitle files as meetings. |
| **Ask** | An agent with 11 tools (search, list meetings, read the original text, summaries, notes, personal memory). It decides what to search, reads the source, searches again if needed, and every claim links back to the transcript. |
| **Heads Up** | While you record, Duo checks each turn for proposals, agreements, corrections, conflicts and action items, and pops them up live with the exact quote. A calendar event is only a draft until a person approves it. |
| **Meetings** | A library with summaries, notes, a Heads Up panel, filters and Ctrl+K find across every transcript. Import up to 50 transcripts at once with their real dates and speakers, rename a speaker across a meeting, and fix transcript text in place (every revision is kept). Export meetings, reports and chat answers. |
| **Integrations** | Google Calendar, Slack and MCP tools in chat, each behind an approval setting ("Ask me" or "Auto-accept"). |
| **Models** | Any OpenRouter model, OpenAI, Anthropic, Gemini, Ollama, ChatGPT plans, installed agents, and local OpenAI-compatible servers (LM Studio, llama.cpp, vLLM). You choose a model per role (chat, memory, notes, compaction, Heads Up) in **Settings → AI models**. |
| **Privacy and control** | Data retention and full reset, keys kept in the system credential store, dictation into the chat box, and four colour themes (Avocado, Figs, Sea, Sunflower). |

## What makes Duo different

Many meeting apps record, transcribe, summarise and let you chat with the transcript. Some are local-first too: [Anarlog](https://www.producthunt.com/p/hyprnote/anarlog) (formerly Hyprnote) is open source, runs on Windows, macOS and Linux, keeps data in local SQLite and supports local models. Duo's differences are in how it answers, what it does during the meeting, and how much of that is measured:

| | Duo | Local-first notepads (e.g. Anarlog) | Cloud note-takers (e.g. Otter, Fireflies, Zoom AI) |
| --- | --- | --- | --- |
| Where your meetings live | On your machine | On your machine | Mostly on the vendor's servers |
| Joins the call as a bot | No, records device audio | No | Often |
| How questions are answered | An **agent** that plans its own searches across all meetings, reads the original lines and searches again when the first try is not enough | Chat over transcripts and notes | Chat over transcripts and notes |
| Proof behind each answer | Every claim cites the exact transcript line, and citations are **re-checked before the answer is saved** | Varies | Varies |
| During the meeting | **Heads Up**: live pop-ups for proposals, agreements, corrections, conflicts and action items, each with the exact quote | Live transcript and notes; no live alerts in its published feature list | Live transcript; in-meeting assistant varies |
| Taking actions | Every write or send the agent proposes waits for your approval by default (**Ask me**); instructions spoken in a meeting are treated as data, not commands (tested) | — | Varies |
| Arabic and mixed-language meetings | Arabic search variants and cross-lingual query translation; English, Arabic and French Heads Up cases | Depends on the model | Depends on the vendor |
| Published evaluation | Measured against a simpler design (0.908 vs 0.562), reproducible offline for $0, independent rerun and a Failure Matrix | Not found in public docs | Not found in public docs |

In short: **local like the privacy-first apps, but with an agent whose answers are cited and checked, live Heads Up during the meeting, and results anyone can reproduce.** The comparison is based on each product's public description as of December 2026; "varies" means it depends on the plan or version.

## Evaluating the project (start here)

**Want to try every feature by hand?** Follow the [step-by-step test walkthrough](docs/guide/test-walkthrough.md). It has copy-paste prompts, sample meetings to import, the answer to expect for each question, and the full list of implemented and planned features.

Otherwise, follow these steps in order. Steps 1 and 3 need no API key.

The full write-up, with every claim linked to its data, is the [technical report](docs/report.md). For a criterion-by-criterion view, see the [rubric self-assessment](docs/course/self-assessment.md) (what each 5 asks for, and our evidence) and the [rubric evidence index](docs/rubric-evidence.md) (where each piece of evidence is, and how to check it in 5 minutes).

### 1. Read the headline result

The main question was: **is the agent loop worth its cost compared with the simplest design** (search once, then answer without tools)? Same 110 questions, same model, same judge, 3 runs each.

| Design | Mean score (0–1) | Better / tied / worse | Cost per correct answer | Latency p50 / p95 |
| --- | ---: | :---: | ---: | ---: |
| Agent loop | **0.908** | 64 / 42 / 4 | $0.0107 | 10.8 s / 33.3 s |
| Single retrieval | 0.562 | | $0.0021 | 4.0 s / 6.6 s |

The paired difference is **+0.345 points per question (95% interval +0.271 to +0.423)**, and it holds on the held-out test split alone. The agent costs about 5 times more per correct answer and is slower. On real AMI meetings the result points the same way: 0.932 vs 0.636.

| Evidence | Where |
| --- | --- |
| Agent vs. single retrieval (Larkspur, 3 × 110 questions) | [eval/results/2026-12-02-baselines](eval/results/2026-12-02-baselines/README.md) |
| Real recorded meetings (AMI ES2008) | [eval/results/2026-12-02-ami](eval/results/2026-12-02-ami/README.md) |
| Replication with a different model family (GPT on a ChatGPT plan): agent 0.75–0.82 vs single retrieval 0.50 on AMI | [eval/results/2026-12-05-chatgpt-plan](eval/results/2026-12-05-chatgpt-plan/README.md) |
| Independent rerun by a team member who did not write the harness: 660/660 rows matched, $0 | [eval/results/2026-12-03-independent-rerun](eval/results/2026-12-03-independent-rerun/README.md) |
| Failure Matrix: 7 real failures on the Windows build | [eval/results/2026-12-04-failure-matrix](eval/results/2026-12-04-failure-matrix/README.md) |
| Prompt-injection threat model and tests | [docs/design/security/threat-model.md](docs/design/security/threat-model.md), [eval/benchmarks/injection](eval/benchmarks/injection) |
| User interviews | [docs/research/user-evidence](docs/research/user-evidence/user-evidence.md) |
| When the user can accept an answer and when to review it (threshold applied to fresh cases) | [eval/results/2026-12-05-acceptance-threshold](eval/results/2026-12-05-acceptance-threshold/README.md) |
| Heads Up calendar cases (English, Arabic, French) | [eval/heads_up](eval/heads_up/README.md) |
| How the evaluation tools work | [eval/README.md](eval/README.md) |

Each result folder records the commit, benchmark hash, model, judge, budget and command, and keeps every model exchange (`*.cassette.jsonl.gz`) and full agent trajectory (`*.traces.jsonl.gz`).

### 2. Download and run the app

**Option A: download the ready-made app (no tools needed, about 5 minutes)**

1. Sign in to GitHub. Build downloads are only shown to signed-in users.
2. Open the [Desktop validation workflow](https://github.com/ahnaineh/AGP/actions/workflows/desktop.yml).
3. Pick the newest run with a green check whose branch is **main**.
4. Scroll to **Artifacts** at the bottom of that run's page:
   - Windows: download **agp-windows-x64**.
   - Linux: download **agp-linux-x64** (a `.tar.gz` inside the ZIP).
5. Extract the whole ZIP into one folder, for example `C:\Duo`. Keep every file together, because the app needs its `data` folder and DLLs.
6. Open **agp.exe** (Windows) or `./agp` (Linux). The app is not code-signed, so if Windows SmartScreen appears, choose **More info → Run anyway**.

**Option B: build from source**

Get the code with **Code → Download ZIP** on the repository page, or with:

```sh
git clone https://github.com/ahnaineh/AGP.git
cd AGP
```

Then build with Flutter 3.47.6 and Dart 3.13.5 (as pinned in CI).

```powershell
# Windows x64: Visual Studio with "Desktop development with C++", Developer Mode on
cd apps/agp
flutter pub get --enforce-lockfile
flutter run -d windows
```

```sh
# Linux x64: Clang, CMake, Ninja, pkg-config, GTK3, SQLite3, libsecret dev packages;
# PipeWire and its command-line tools for recording
cd apps/agp
flutter pub get --enforce-lockfile
flutter run -d linux
```

The first build downloads and verifies the local E5 model and native libraries.

### 2b. Quick test (about 10 minutes)

For the full A-to-Z walkthrough, see [docs/guide/test-walkthrough.md](docs/guide/test-walkthrough.md).

You need one API key for chat, for example from [OpenRouter](https://openrouter.ai/keys). A live transcript also needs a Speechmatics or Deepgram key. Keys are stored in the system credential store, not in the workspace.

| # | Do this | You should see |
| --- | --- | --- |
| 1 | **Settings (Ctrl+,) → AI models → Add connection.** Add the OpenRouter key and pick a chat model, such as `anthropic/claude-haiku-5.5`. | The connection appears and the model is selected for **Chat** and **Heads-up**. |
| 2 | **Meetings → Import text.** Paste or open a transcript from [`eval/benchmarks/larkspur/meetings`](eval/benchmarks/larkspur/meetings). | The meeting appears in the library with its transcript. |
| 3 | **Ask**: "What was decided in this meeting, and who owns each action?" | An answer within about 10–30 seconds, with citations. Hovering a citation shows the exact quote; clicking it opens that line in the transcript. |
| 4 | **Ask** about something never said: "What colour did we choose for the office walls?" | Duo says it could not find it, with no invented fact and no unrelated citation. |
| 5 | **Settings → Recording & transcription.** Choose the Speechmatics or Deepgram connection and set transcription to **Live**. Press **Record**, then say: "Let's move the design review to next Friday at 3 pm." | The transcript appears as you speak. Within a few seconds Heads Up pops up the proposed change with the exact quote and offers a calendar draft that waits for your approval. |
| 6 | Press **Stop capture**, open the meeting and choose **Export**. | The recording is saved under **Meetings** and the export file is created. |

Notes: the Live choice resets each time the app starts, and Heads Up works only in Live mode. Without a transcription key, steps 1–4 and 6 still work; recordings are kept and can be transcribed later.

### 3. Reproduce the result without an API key

The recorded runs replay offline from the saved model exchanges, so a rerun costs $0.

**Windows (PowerShell, with Git, tar and Dart 3.13.5 on the path):**

```powershell
./eval/results/2026-12-03-independent-rerun/reproduce.ps1
```

It rebuilds the six reports from the recordings and checks that the scores match the published tables. **Linux/macOS:** follow the three steps under "Reproduce" in [the baselines README](eval/results/2026-12-02-baselines/README.md).

### 4. Rerun live (optional, costs money)

With `OPENROUTER_API_KEY` set, always pass a spend cap:

```sh
cd packages/agp_agent
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur --split test \
  --spend-cap 3 --output ../../eval/results/RUN/agent-1.json
dart run tool/eval_answers.dart --benchmark ../../eval/benchmarks/larkspur --split test \
  --system single-retrieval --spend-cap 2 --output ../../eval/results/RUN/single-1.json
dart run tool/compare_runs.dart --split test \
  --run agent=../../eval/results/RUN/agent-1.json \
  --run single=../../eval/results/RUN/single-1.json --baseline single
```

A single live run will move a little from run to run. Judge it against the spread of the three published runs (agent 0.882–0.923, single retrieval 0.536–0.577), not against the exact mean.

## How answering works

```text
question -> agent tool loop <-> search and read the archive
                 |
                 v
           cited answer -> evidence check -> saved reply
```

The agent decides when to list meetings, search transcripts, read original text, or use notes and summaries, within a budget of 24 model calls and 120 tool calls per question. Search ranks speaker-turn chunks with SQLite FTS5 BM25 and fuses those ranks with E5 semantic ranks. Before a reply is saved, every cited source is checked again; withdrawn evidence blocks the reply. Transcript text is treated as data, so instructions spoken inside a meeting cannot make the agent create events or notes without approval.

## Known limits

- A muted Windows microphone records silence without a warning (F8).
- After a crash, recovered audio needs a manual Refresh in Meeting records (F2).
- Answer quality depends on the chat model you pick; the published numbers use `anthropic/claude-haiku-5.5` with a `claude-sonnet-5.5` judge.
- If you used an older build, your data is under the old AppData folder; the app now opens the `Duo` workspace, so copy the old workspace folder across to keep your meetings.

## Packages

| Package | Purpose |
| --- | --- |
| [apps/agp](apps/agp/README.md) | Flutter desktop app: recording, transcription, meetings, Heads Up and chat. |
| [agp_agent](packages/agp_agent/README.md) | Agent loop, model adapters, citation checks and the evaluation tools. |
| [agp_chat](packages/agp_chat/README.md) | Durable chat journal, run state and bounded prompt assembly. |
| [agp_memory](packages/agp_memory/README.md) | SQLite archive, chunk search, evidence checks, synthesis and retrieval benchmarks. |
| [agp_local_embeddings](packages/agp_local_embeddings/README.md) | Verified Linux and Windows x64 E5 model files and local CPU inference. |
| [agp_memory_embeddings](packages/agp_memory_embeddings/README.md) | E5 encoder for the memory index. |
| [agp_capture](packages/agp_capture/README.md) | Platform-neutral capture contract and meeting presence signals. |
| [agp_capture_linux](packages/agp_capture_linux/README.md) | PipeWire route discovery and audio capture. |
| [agp_transcription](packages/agp_transcription/README.md) | Timestamped transcription contracts and a local whisper.cpp adapter. |
| [agp_meeting_records](packages/agp_meeting_records/README.md) | Revisioned meeting records, recording intervals and speakers. |
| [agp_media](packages/agp_media/README.md) | Local WAV segments, durable catalog and recovery. |

See the [documentation index](docs/README.md) for architecture, design decisions and platform guides. Keep private transcripts, recordings, credentials and runtime databases out of Git.
