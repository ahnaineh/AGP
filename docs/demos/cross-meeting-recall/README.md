# Cross-meeting recall and desktop memory

AGP retrieves original passages across meetings and reopens citations at the exact source revision and text range. The desktop remembers a long conversation across restart and provider changes. Recording notes can be corrected from chat, and session opt-in gives users control over personal memory and its source evidence.

## Packaged Linux screenshots

These captures are from the same relocated Linux x64 archive using synthetic data in disposable workspaces. The personal-memory smoke used a local scripted provider.

| Reopened note correction | Personal memory conflict | Original transcript search |
| --- | --- | --- |
| ![Chat showing the local note correction receipt after restart](screens/notes-reopened.png) | ![Personal memory showing two conflicting synthetic project preferences](screens/personal-memory.png) | ![Meetings library showing an exact search hit in a synthetic transcript](screens/meeting-search.png) |

## Exact build and verification

- **Source.** The archive was built from `0cafad901a8f748666bbb40301f178d38fc30037` plus the integrated source. All 274 entries of the [packaged source manifest](packaged-source.sha256) match commit `b4af9e5cf69aaef3507fdfef811f02a28b4ff620`. The follow-up capture commit updates verifier tooling. The application and model inputs still match the manifest.
- **Archive.** SHA-256 `e7ac7f9396ad2accee4c211503fb0e94d2fac461615ca397808343f467aaccae`, 109,218,406 bytes. All 28 packaged files matched the build and relocated extraction. The fresh package opened on Ubuntu 26.04 x64, used bundled SQLite and E5, and retained the search opt-out after restart. The package's SQLite uses glibc symbols through 2.38.
- **Tests.** The packaged source passed **779 tests**, with **13 skipped** and **0 failed**, across the desktop and nine packages. Optional private or archived fixtures account for the skips. Ten analyzers, desktop formatting, one separate rollover test, and two separate scripted current-decision cases also passed. The latter reopen both exact citation ranges and answers after restart. [Suite counts](suite-results.tsv) · [Scripted decision cases](../../../apps/agp/test/support/desktop_current_decisions.dart)
- **Extended synthetic capture.** The same archive passed a private PipeWire replay with a 440 Hz mono microphone and 660/990 Hz stereo playback. The audit checked 14 channel windows and five finalized 48 kHz PCM16 WAVs. Restart restored both routes. Playback loss stopped both recorders and exposed the interrupted track. A replacement with the same label required explicit reselection. The note reopened at microphone frame 106,496 (2,218 ms), and tray Quit finalized both reselected tracks. The verifier, private graph and audit are reproducible from the repo. Physical hardware and real conferencing are untested. [Signal audit](signal-audit.json) · [Replay command](../../../apps/agp/tool/replay_desktop_capture.sh)
- **Personal memory.** The exact archive passed a separate synthetic UI smoke covering disconnected behavior, session opt-in, conflict resolution, evidence, edit and forget. The packaged note correction preserved the original note ID and 2,000 ms anchor across restart.
- **Conversation continuity.** A scripted desktop test preserved all **61 turns** after reopening and switching provider adapters. The final request kept an early label, the recent release-gate correction and the corrected meeting referent. The last request was **9,724 UTF-8 bytes**, compared with **24,930 bytes** for the preceding questions alone. The test verifies context assembly, persistence and consent boundaries. Summary quality with a real model remains unmeasured. [Fixture and measurements](../../../eval/chat_compaction/README.md)

## Retrieval and real-model results

Six independent synthetic questions produced seven expected evidence anchors per mode. The rerun compares merged main with the packaged application source. Both used the same search and handoff budgets. E5 ran locally and generation was scripted.

| Mode | Exact anchors opened | Exact anchors handed to writer | Anchors quoted and cited |
| --- | ---: | ---: | ---: |
| Lexical, before → after | 5/7 → 6/7 | 5/7 → 6/7 | 4/7 → 5/7 |
| E5 hybrid, before → after | 6/7 → 7/7 | 5/7 → 7/7 | 5/7 → 6/7 |

All 14 integrated citations reopened at the exact revision and UTF-16 range. [Frozen fixtures, rerun and scores](../../../eval/cross_meeting_recall/README.md)

| Frozen local Qwen evaluation | Result |
| --- | --- |
| Same 32 final-writer packets | **20/32** fully grounded with local Qwen vs **15/32** scripted. Paraphrases improved from 0/12 to 6/12, while literal controls fell from 10/12 to 9/12. Qwen had two timeouts and three replies with unoffered IDs. Median writer wall time across all attempts was 49.73 s. |
| 18 paired current-decision cases | Nine request bodies changed. **17/18** protocol-valid releases in each arm. Exact emitted citations were 21/21 before and 22/22 after. With both pantry accounts, the new reply reported no walk-ins and the 11:30 cutoff. With the proposal alone, it reported that the final decision could not be verified. It still inferred an unsupported causal link in a crowded correction case. |
| Desktop with real Qwen | The autonomous probe failed to find sufficient evidence. With three scripted upstream replies and the real writer constrained to offered IDs, the app released the green-door correction at the exact revision-1 range [0, 161) and preserved it on reopen. |

These results measure one model configuration on synthetic questions. Exact citations establish provenance. Semantic support and autonomous retrieval still require separate evaluation. Physical audio hardware, other Linux distributions, live provider quality and actual Whisper inference were outside this verification. [Requests, repro steps and grades](../../../eval/writer_replay/README.md)

## Repeat the desktop checks

From `apps/agp`, with Flutter dependencies installed:

```sh
flutter test --no-pub test/desktop_chat_compaction_test.dart test/support/desktop_current_decisions.dart
bash tool/replay_desktop_capture.sh /path/to/extracted/agp /path/to/new-output-directory
```

The capture replay uses Linux PipeWire and its CLI tools, D-Bus, Xvfb, X11 utilities, Tesseract, and system Python with Pillow and PyGObject. Output includes generated WAVs, catalog and graph records, screenshots, and the signal audit. Use a dedicated output directory for each run.

## Follow-up local model checks

Six frozen synthetic questions went through desktop Send with local Qwen choosing its own searches and drafting its answers. The earlier build passed zero of six for both correctness and citation support. The updated path passed four of six, including a reversed decision and a proposal that was never adopted. All seven saved citation spans reopened. One answer contradicted a market-specific exception. On a missing fact, the writer returned malformed JSON and the app failed to save an abstention.

In a separate personal-memory replay, the model tried to cite a preference as meeting evidence. A single retry returned the correct preference with no archive citations. After forgetting that preference, the next Send and a Send after reopening both abstained. Across four post-forget requests, the original quote, value and earlier answer were absent from both model inputs and outputs. Earlier paraphrase, conflict and topic-recall cases still had misses. Fourteen desktop regressions passed across the combined run and focused rerun. The follow-up agent suites passed 61 tests using system SQLite. The packaged results above describe the earlier release snapshot.
