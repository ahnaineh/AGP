# Validation status

## Current priority — Windows

User direction on 2026-11-25: focus validation on Windows now. Linux remains a
required platform and is explicitly deferred, not dropped from the project.

- [x] Compare Tiny and Small sequentially on one full ICSI recording, measuring
  recognition errors, elapsed time and peak memory under the same settings.
- [ ] Expand a promising model/configuration to the other two frozen recordings.
- [x] Exercise real Community-1 attribution on a fixed three-minute ICSI excerpt.
  Its archived-label coverage audit is limited to isolated MRT intervals, not DER.
- [x] Exercise the Windows headless saved audio → transcript → SQLite memory →
  cited answer path, with real speech models and a scripted final-answer transport.
- [x] Run Windows formatting, Flutter analysis and the full headless test suite.
- [ ] Validate a native Windows build and launch after adding the runner and
  provisioning the required C++ desktop toolchain.

Bmr018 completed and passed admission: ordered diagnostic WER 25.79%, isolated
diagnostic WER 18.68%, with 2,585 and 548 reference deletions respectively.
Its observed ASR processing time was 91.17 minutes for 57.03 minutes of audio on
the working desktop. This is not an isolated speed measurement.

The first Bro021 expansion attempt timed out without completing. Windows power
events confirm standby during that attempt; its elapsed time includes suspended
execution and cannot establish model processing speed. It remains ungraded.
Only Bro021 is being retried from fresh input with the same model/settings and
a temporary Windows idle-sleep request. Results remain pending until its complete
decoder iterator has been exhausted; interrupted output must not receive scores.

Known starting limits: microphone/system-audio capture is implemented for Linux;
the current desktop host disables capture and the transcription settings view on
Windows. The bundled E5 embedding provider also targets Linux x64. These are not
Windows features merely because the Dart memory packages are cross-platform.

Windows checks on 2026-11-25:

- Python admission, reference/scoring, child-process and speaker-audit controls:
  62 passed in the scorer runtime, including six speaker-audit controls and
  idle-sleep request restoration/failure cleanup.
- Flutter 3.47.6 / Dart 3.13.5 analysis: no issues, including fatal info checks.
- Formatting: 84 application files checked, no remaining changes required.
- Final Windows headless suite: 235 passed, 16 optional checks skipped, zero
  failures. The skips include extra fixtures, local E5 and live-provider cases;
  the separately configured real-audio acceptance also passed.
- The first native SQLite test failed because `source: system` required a
  missing `sqlite3.dll`. Windows now selects the pinned package's verified
  bundled binary; other platforms keep their existing system-library selection.
  The eight speech tests then passed. Broader tests exposed path-separator and
  mandatory-file-lock assumptions in test assertions; those checks were repaired
  and passed in the final suite.
- A subsequent full Flutter run was interrupted after resource contention with
  ASR. Its timeout failure is retained, not recorded as a passing suite. Run
  substantial tests and inference sequentially on this 8 GB host.
- Native Windows packaging is not validated. The repository has no Windows
  runner, this machine lacks the Visual C++ desktop toolchain, and Flutter's
  desktop plugin setup reported that symlink support must be enabled. Headless
  tests can use the already-resolved dependencies with `--no-pub`; they do not
  establish that a Windows application can be built or launched.
- Community-1 access was granted after the user's manual acceptance. All five
  model files were acquired through the authenticated browser and verified. No
  CLI credential or account-management authorization was retained.
- Both models completed the first full meeting. Small's ordered diagnostic WER
  was 26.46%, versus Tiny's 30.97%, but reference deletions increased. Timings
  include desktop contention and must not be used as isolated speed comparisons.
  See the [first-pair observations](../eval/speech/results/windows-first-pair-2026-11-25.md).
- The real-audio archive acceptance passed in 11 min 24 s for 180 s of audio,
  including model validation/loading and citation checks. Only 57.09% of the
  selected human isolated-utterance interval time had an archived label. The
  conditional agreement does not compensate for missing attribution. See the
  [full scope and evidence](../eval/speech/results/windows-audio-chain-2026-11-25.md).
  Re-auditing those saved intervals separates unassigned time into 5.888 s with
  no archived passage, 30.465 s covered without a usable anonymous label and
  1.154 s reported as overlap. This identifies where to investigate, not the
  underlying acoustic cause. Six speaker-audit controls pass after the extension.
- The real path exposed Windows Python's `USERPROFILE` requirement. The app now
  uses its temporary directory for the profile and library caches. Windows
  timeout termination also targets interpreter descendants; the native regression
  passed with a real Windows venv launcher and interpreter child.

CI includes a separate Windows headless analysis/test job. It does not claim a
Windows native build, capture implementation, or a successful hosted CI run.

The [Windows capture plan](subsystems/capture/windows-plan.md) records the current
Linux coupling, primary-source WASAPI research, implementation order and native
acceptance matrix. It is a proposal; no Windows recorder is implemented by it.

## Required follow-up — Linux (deferred by user)

- [ ] Run the same frozen corpus and model settings on Linux and record results
  separately from Windows measurements.
- [ ] Run Flutter analysis, widget/integration tests and a Linux release build.
- [ ] Exercise PipeWire microphone/system audio, rollover, gaps and interruptions.
- [ ] Verify local model provisioning, offline execution and Secret Service keys.
- [ ] Verify capture → transcription → speaker evidence → archive → cited answer.
- [ ] Check that changes to shared code preserve Linux behavior and CI coverage.

A skipped, deferred, blocked or unstarted check must never be reported as passed.
