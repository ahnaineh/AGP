# Windows Failure Matrix rerun and fresh-clone replay

Rerun date is 2026-12-05 in Asia/Beirut. The clean Windows checkout was `ce3e81ad94f4b3a34253ff39f8394f647ff5cbe3` on `main` when the run began. It took 24.7 seconds to clone and check out. Additional capture checks used the newer `main` at `2a0df774f3655f7c4ea5add8e9f47a82fd61237d`.

The live tests used GitHub's [Windows artifact at `0b5f937`](https://github.com/ahnaineh/AGP/actions/runs/47548868811/artifacts/15943744936). I checked the full diff to `ce3e81a`. The only intervening changes were the sealed AMI ES2009 benchmark files, so both commits have identical desktop app code. Building the checkout directly stopped when Flutter asked for Windows symlink support.

| Row | Date | Commit | Method and observed result |
| --- | --- | --- | --- |
| F2 | 2026-12-05 | `0b5f937` Windows artifact | **Pass on hardware.** Force-closed the test process while the capture timer was running after about a minute. Reopened Duo and selected the new meeting. The initial saved-audio check cleared automatically and showed **Recording saved** and **Open audio (3 clips)**. No refresh was needed. |
| F4 | 2026-12-05 | `ce3e81a` fixture and `2a0df77` live controller probe | **Pass with a live OpenRouter response.** In an empty test workspace, the controller submitted a fictional question with a deliberately invalid key. OpenRouter returned HTTP 401. The controller recorded `provider_auth`, displayed the rejected-key message in the turn state and allowed retry without saving an answer. One run took 640 ms from Send to the error. The existing simulated-provider test also verified that a replacement key took effect immediately. |
| F8 | 2026-12-05 | [`2a0df77` Windows artifact](https://github.com/ahnaineh/AGP/actions/runs/47559627473/artifacts/15949098665) and simulated runner | **Failed the expected muted-mic warning on hardware.** With the Windows Microphone Array explicitly muted, Duo showed its normal recording status, no microphone warning was visible at the sampled times, and Stop produced “Recording saved in Meetings.” Three mono WAVs contained 74.96 seconds at −96.70 dBFS RMS. The simulated runner also saved zero-valued microphone packets without a capture issue or gap, while a stream that sent no packets triggered `noAudio`. |
| F1 | 2026-12-05 | `2a0df77` simulated runner | **Pass in simulation.** A fake device-removal event preserved all received frames and saved a `deviceUnavailable` gap. A removable microphone was unavailable for a physical unplug and reconnect. |
| F5 | 2026-12-05 | `2a0df77` simulated provider | **Pass in simulation.** The Windows speech test verified reconnection, WAV preservation, and explicit batch recovery after a network gap. The earlier [Windows retest](https://github.com/ahnaineh/AGP/commit/197f729) recorded a physical Wi-Fi interruption and recovery after Retry transcription on an older build. |

The native Windows probe separately opened both the default microphone and system-playback route successfully. The Windows capture backend and capture host were identical between the packaged build and `2a0df77`.

The F4 live check exercised the chat controller on Windows. It forwarded only a fictional query with an invalid credential to OpenRouter and exercised the actual HTTP response. The stock Flutter window was outside the scope of that probe. The F8 packet probe used the Windows capture test runner, which provided five seconds of zero-valued mono PCM, then stopped the recording and checked its result and media catalog.

The F8 hardware rerun started at 21:49 Beirut time on December 5. I checked the app during startup, sampled its accessible status and warning text during capture, inspected the recording pop-out and timer at 01:03, and stopped through Duo. The muted mic's peak was one PCM count on the 16-bit scale. Three separate system audio clips were saved. Windows microphone input was restored to unmuted at its original volume of 28 after stopping.

## Fresh-clone reproduction

Windows 11 x64 with Dart 3.13.5, PowerShell 5.1, Git for Windows and system tar. The PowerShell and Git Bash runs used different output directories outside the checkout. Both replay saved exchanges without live provider keys. Dollar amounts printed by the replay are from the original recorded runs.

The README gives the path to the six-report PowerShell replay. A stock PowerShell session on this laptop did not have Dart on PATH, so I added the installed Dart bin directory for the test process. The documented replay exited 0 in 17 minutes 52 seconds and matched **660 question rows, six summaries and both UTF-8 comparison tables**. The PowerShell script checks the published Larkspur reports and includes strict replay checks for one agent and one single-retrieval run.

The wider `eval/reproduce.sh` path has two Windows setup issues:

1. Git Bash resolved `python3` to the Microsoft Store alias even though working Python 3.14.7 was installed. The first invocation exited 49 after 1.9 seconds.
2. After exposing the installed Python as `python3`, its path validator returned a Windows backslash path. Git Bash tar could not open the resulting destination and Setup failed after 5.8 seconds. A temporary wrapper outside the clone converted only those paths to Git Bash form. It left the checked-in script untouched.

With the wrapper, the broader replay ran for **20 minutes 31 seconds** and exited 1 with **4 passed, 1 failed, 0 skipped**.

| Check | Result |
| --- | --- |
| Larkspur comparison | Pass. All 660 rows and the comparison table matched. |
| Larkspur strict replay | Pass. Both 110-question strict runs matched exactly. |
| AMI ES2008 strict replay | Pass. All 44 question rows matched. BM25 retrieved complete evidence for 11 of 20 answerable questions at rank 10. |
| Larkspur d017 and compaction | Pass. The trace check and all 111 compaction rows matched. |
| Acceptance-threshold table | The raw comparison failed. Python wrote eight CRLF line endings on Windows, and the expected table used LF. A separate byte comparison confirmed the tables were identical after line-ending normalization. |

The broader script redirects detailed progress into output logs. During setup and the first Larkspur check, the terminal had no progress messages for several minutes. Neither replay runs the sealed AMI ES2009 benchmark.
