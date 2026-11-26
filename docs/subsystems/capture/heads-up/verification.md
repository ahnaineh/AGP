# Live heads-up verification

The Linux debug runner used an isolated X11 desktop and PipeWire graph, a synthetic microphone, a scripted Deepgram WebSocket, and a scripted OpenAI Responses transport. The test drove the shipped Flutter shell and GTK overlay with mouse and keyboard events.

| Scenario | Observed result |
| --- | --- |
| Proposal → agreement → correction → conflict | The proposal kept the overlay quiet. Agreement displayed a count without opening a review. The same venue item survived correction and retained both conflicting accounts with timestamped speaker quotes. |
| Explicit commitment | The agenda action received its own stable ID. Its edited title survived restart. Dismissal persisted on a later restart and was visible with **Show dismissed**. |
| Chatter and speech filtering | One neutral final turn produced a quiet check. Interim and unattributed text reached no detector request. Capture archived six transcript passages. |
| Scripted latency | Six checks, five published and one quiet. Median 3.25 s, range 3.06–3.32 s, from the oldest new final turn to the SQLite write. This includes the three-second coalescing interval. |

[Machine-readable results](evidence/native-results.json) · [Quiet overlay](evidence/quiet-overlay.png) · [Agreement](evidence/agreement.png) · [Correction](evidence/correction.png) · [Postmeeting evidence](evidence/reopened.png) · [Dismissal after restart](evidence/dismissed-after-restart.png)

Flutter analysis was clean. The branch passed 24 heads-up, capture and speech tests. A local merge with open PR22 at `285da574` passed analysis and 29 targeted tests. The Windows process-tree test was skipped on Linux. The Calendar UI test verified required fields, end-after-start and the stable ID at the approved draft callback. A rollback test verified that metrics never count a publication whose item transaction failed.

The scripted checks establish host behavior. Live Terra accuracy and latency, physical meeting audio, Windows UI and the receiving Calendar integration remain open. GitHub Actions reported failures before executing any steps. Some debug X11 attempts exited with SIGSEGV during tray shutdown after their data had been saved. A backtrace pointed to LLVM. The replay defaults to Mesa softpipe. The full replay passed with two clean exits. Its six scripted checks had a median of 3.06 s and a range of 3.04–3.11 s. [Full replay results](evidence/native-softpipe-results.json)

The native fixture lives in `apps/agp/tool/native_heads_up.dart`. Build with `flutter build linux --debug --target tool/native_heads_up.dart` from the Flutter app root and run `tool/verify_heads_up_native.py` with the built executable and a new evidence directory.
