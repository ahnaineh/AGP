# Failure Matrix retest on the final Windows build, 2026-12-05

A regression rerun of the [Failure Matrix](../2026-12-04-failure-matrix/README.md) cases that were only partly handled, plus F5, which had not been run. Same laptop and method as the original run: cause the failure on the real app, then record what the user saw, whether data was lost and whether the app recovered.

| | |
| --- | --- |
| Build | `agp-windows-x64` from Desktop validation run #574, commit `d90b293` on `main` |
| Machine | Windows 11 laptop (Intel Smart Sound microphone array, Realtek speakers) |
| Providers | OpenRouter `anthropic/claude-haiku-4.5` for chat; Speechmatics enhanced, Arabic + English, transcription set to Live |
| Run by | Aseel Mousa, 5 December 2026, 18:39–19:11 Beirut time |

**Setup note.** Since PR #144, Duo hides its windows from screen sharing and screen recording by default, so screenshots of Duo come out blank. For this run the option in Settings → Privacy & data was switched off, then switched back on afterwards.

## Results

| Test | What we did | 4 Dec result | 5 Dec result | Change |
| --- | --- | --- | --- | --- |
| F2 | Recorded about 2 minutes, then ended Duo in Task Manager and reopened it | Partly: recovered audio only appeared after a manual Refresh | The meeting was listed and showed **Saved audio (8 clips)** straight away, with no Refresh. The recording pop-out stayed on screen for a few seconds after the process ended, then closed. | **Fixed** |
| F4 | Added an OpenRouter connection with the key `wrong-key-test`, used it for Chat and asked a question | Partly: a timeout after about 90 s, no mention of the key | Within 5 s: "The provider rejected the key or its permissions. Reconnect with an authorized key." with a *Try again* button. Nothing was saved. | **Fixed** |
| F5 | Live transcription with Speechmatics; read aloud for 30 s, turned Wi-Fi off for 30 s while still reading, turned it back on and read for another 30 s, then stopped | Not run | **No audio lost:** 9 WAV files, "0 recorded discontinuities". The live transcript stopped at 29.9 s and did not resume after the network returned. The meeting was marked "Transcription needs retry"; **Retry transcription** sent only the untranscribed files and produced the full 2-minute transcript ("Transcript ready"). | **Recovers with one click** |
| F8 | Muted the microphone in Windows Settings (input mute), recorded 48 s, stopped | Weak: silent recording with no warning | Still **no warning** during the recording. After stopping, the meeting shows "Transcription needs retry" and "No transcript segments yet", which hints that something went wrong but does not say the microphone was silent. | **Unchanged** |

## Findings

1. **Wrong keys are now clear and fast (F4).** The error names the cause and the fix, and appears in seconds instead of after a 90-second timeout.
2. **Recovered recordings no longer need a manual refresh (F2).**
3. **A network drop never loses audio (F5).** Capture continues offline. The live transcript does not reconnect by itself, but the gap is flagged and one Retry fills it from the saved audio.
4. **A muted microphone is still silent (F8).** Suggested fix, unchanged from 4 December: warn when the microphone level stays at zero for more than about 10 seconds, and say "the microphone was silent" instead of "needs retry".
5. **Smaller issues seen during the run:**
   - After F2, the meeting length showed "1 s" for a recording of about 2.5 minutes, and the list said "Not transcribed" although one transcript line existed.
   - After F5, speaker labelling split one reader into 4 speakers.
   - Screen-share hiding (on by default) also hides Duo from screenshots and from the user's own screen recordings; people who record a demo or report a bug need to know to switch it off.

## Not run

- **F1** (microphone unplugged during a recording) still needs an external USB or Bluetooth microphone.

## Evidence

Screenshots are in [screenshots/](screenshots/):

| File | Shows |
| --- | --- |
| `F2-recording-before-kill.jpg` | Recording in progress before the process was ended |
| `F2-after-restart-clips-listed.jpg` | After reopening: meeting listed with Saved audio (8 clips), no Refresh |
| `F4-wrong-key-clear-error.jpg` | The wrong-key error and *Try again* |
| `F5-after-reconnect-transcript-stops-at-30s.jpg` | Transcript ends at 29.9 s; meeting marked "needs retry"; 9 clips saved |
| `F5-retry-9-wavs-0-gaps.jpg` | Retry dialog: 9 WAVs, 0 recorded discontinuities |
| `F5-after-retry-transcript-ready.jpg` | After retry: Transcript ready, 2 min |
| `F8-microphone-muted.jpg` | Windows input mute on |
| `F8-recording-no-warning.jpg` | 42 s into the muted recording, no warning |
| `F8-after-stop-needs-retry.jpg` | After stopping: needs retry, no transcript, no mention of the microphone |
