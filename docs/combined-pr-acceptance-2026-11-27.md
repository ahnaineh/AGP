# Desktop stack and Windows speech integration — 2026-11-27

This integration retains PRs #28 → #29 → #30 → #31 and #22. The desktop
stack starts at `e0df117b6a737b45b5beb96e4a27fb0c868a49e5` on main. Original
heads are #28 `2a591cb47b11155d5a8005f23bf6f68dbfa652fa`, #29
`59b6b0a2dd29dd5ecdb8b0b6dcd2e5d466f416c4`, #30
`c728b0cada9afea0f5c1593310c8f45a8c7934f7`, #31
`b8f6e4c75b655c95eea3407b0e22c734476e0922`, and #22
`285da5741a1ecdbb76dbe3f583dc9adbc3dc99b4`.

## Integration decisions

- The speech-run conflict retains local packed-capture discontinuities,
  OpenRouter route approval and pre-dispatch checks, recording state, and
  cancellation/publication checks. A synthetic executable regression checks
  that a packed 25-second boundary maps a 25.5-second word back to 30.5 seconds
  on the recording clock. It does not run speech models.
- The controller conflict retains the assigned Memory provider for note
  suggestions. The workspace conflict retains the desktop navigation and
  keyboard shortcuts; the conflicting speech-branch changes were formatting.
- PR30 commit `e90a2ec` already fixes both PR29 findings: provider-dependent
  model-editor identity and idle access to Live heads-up under Settings →
  Advanced → Recording controls. A widget regression exercises changing an
  unassigned chat connection to Deepgram and saving a speech model.
- The PR28 ready-review finding is fixed by keeping the toolbar compact below
  960 px when capture controls are present. A regression checks visible,
  actionable Stop controls at 720, 800, and 960 px.
- The PR30 ready-review finding is fixed in `0de2e71`: Advanced settings show
  Retry local indexing only while the opted-in local index has an error. The
  widget regression verifies recovery before an archive change or restart.
  Healthy automatic indexing has no new manual controls.

## Prior Windows evidence verification

Both committed application reports match the SHA-256 stored in their speaker
reports. The Small provenance runner digest `c1a2f144…22` matches the current
runner after converting LF to the Windows checkout's CRLF; the LF digest is
`a5796848…f3`. The runner's behavior was preserved during integration.

The prior real-model evidence remains a Windows headless observation: Tiny and
Small plus Community-1 processed the fixed 180-second Bmr013 excerpt, persisted
speech passages in SQLite, and reopened saved citations. Final answers used
five scripted requests. The protected full-meeting Tiny/Small pair and Small's
three-meeting corpus remain pilot observations, not controlled benchmarks or
full speaker-accuracy measurements. See the [Windows checkpoint](windows-validation-checkpoint.md)
and [Small report](../eval/speech/results/windows-audio-chain-small-2026-11-26.md).
No Windows environment is linked to this Linux session, so those Windows runs
are verified historical artifacts, not new executions of the integrated head.

## Remaining acceptance boundaries

- Native Windows runner, launch, capture/UI and Windows E5 remain unimplemented
  or unverified; headless speech tests do not establish a Windows application.
- Existing saved recordings are not upgraded when model/language changes.
  Versioned reprocessing with model/runner provenance and preserved old
  citations remains the separately documented follow-up.
- Real Linux speech-model inference and frozen-corpus comparison require the
  installed Whisper/Community-1 runtime and assets; they are absent here.
- Physical microphone/playback routing, suspend/resume, Wayland, real-provider
  answer quality and full-meeting speaker evaluation remain unverified.
- Publisher Google/Slack OAuth registration is absent. Local UI/PKCE checks do
  not establish real-account authorization or cloud delivery.
- Hosted Actions reports failed billing/payment or spending-limit admission,
  before any job step. These are unavailable hosted checks, not passing CI.
  Main has no branch protection or active repository rulesets at inspection;
  no protection is bypassed.

All build/test outputs use the existing large-volume staging area and
`flock /tmp/agp-recovery-build.lock`. Shared worktrees and APK caches are retained.

## Executed Linux checks

The final release runtime was built from `3bc7f86ffd084d07d7c01fabec4366b55b7d0c80`,
after the final index-recovery fix and formatting. Formatting used each
package's declared language version (3.12 for core packages, 3.13 for the app).
Subsequent evidence/documentation commits do not change the runtime.

| Check | Executed result |
| --- | --- |
| Python speech controls | 63 passed; no skips, no neural calls |
| Full application suite | 281 passed, 12 optional skips; one new fixture setup failure, corrected below |
| Speech/toolbar/connection regressions | 22 passed |
| Final embedding/recovery suite | 6 passed, 1 opt-in fixture skipped |
| Memory | 158 passed, 2 optional skips |
| Agent runtime | 342 passed, 8 optional skips |
| Chat | 54 passed |
| Media storage/recovery | 44 passed |
| Transcription | 12 passed, 1 optional skip |
| Meeting records | 7 passed |
| Memory embeddings | 2 optional fixtures skipped; no inference claimed |
| Linux capture unit/private-PipeWire replay | 10 passed, including route loss, rollover, write failure and SIGKILL recovery |
| Speech evaluator | 7 passed; injected transport replay also passed |
| Strict analysis | App and all nine checked package/evaluator targets clean |
| Changed-file formatting | 56 Dart files checked, zero changes required |
| Linux release | Build succeeded; runtime libraries resolved |

The initial new gap fixture omitted required profile validation. Adding asset
binding then exposed Flutter's default HTTP interception in existing loopback
fixtures. The fixture now validates the profile, loads the bundled Python asset,
and preserves loopback HTTP/WebSocket access. The complete affected three-file
run passes all 22 tests. The original full-suite failure and first rerun remain
in staging logs; they are not relabeled as passing full-suite runs.

Three strict-analysis findings in changed package code were corrected: a
null-aware map element and two missing-braces lints. The system Python initially
lacked the scorer dependencies; the staged scorer runtime subsequently passed
all 63 controls. An initial dependency-install quota error was resolved by
putting its temporary files on the build volume.

Artifacts and full logs are retained under
`/media/ahnaineh/Windows/Users/ahnai/AGP-build-nir4ta99/merge-36cc8c8f/`.
Reproduction uses the checked-in app/package tests, Python `unittest discover
-s eval/speech -p 'test_*.py'`, the Linux capture package's `test integration_test`
targets, and `apps/agp/tool/build_linux_release.sh`. The native replay extends
the existing compact-reply acceptance with the idle heads-up settings path.

The new index-recovery test initially checked the archive sequence after index
activation, which legitimately advances that sequence. Its corrected assertion
checks the unchanged sequence before the user clicks Retry; the final complete
embedding suite passes. The first native replay cropped the Chat label too
tightly in its OCR locator; widening the locator allowed the same binary to
complete the replay. Those initial runs remain in the artifact directory.

## Final production smoke

The final release binary passed the private X11 replay with synthetic meetings:
idle heads-up preference access, exact clipboard text, bookmark persistence and
removal after restart, model details, both same-meeting excerpt citations,
keyboard dismissal, a 420 px dark window and clean process exits. The private
PipeWire graph is synthetic; this does not establish physical capture.

[Idle recording preference](combined-pr-acceptance/idle-heads-up.png) ·
[Sources in the final binary](combined-pr-acceptance/sources.png) ·
[Native index failure/retry action](combined-pr-acceptance/index-needs-attention.png)

The tar archive `agp-combined-linux-x64.tar.gz` passed its checksum check and
runtime library resolution. SHA-256:
`25c95784fbc58e1a3442843224f94593b059d71580ab82e94d4f0fd98f5beba3`.

The stack merged with head guards: #28 `2e19335c`, #29 `120cac61`,
#30 `2d5ae2b1`, #31 `908e7692`. Original feature branches remain present.

The additional production recovery replay passed with the **real bundled E5**
model on synthetic meetings. An isolated copy of the release bundle had one
ONNX artifact temporarily renamed. The actual app displayed the error-only
retry action. Restoring the artifact and clicking Retry in that same process
produced an active index with **11 encoded chunks**, removed the error action,
and exited cleanly. No shared model file or cache was changed. The first
verification predicate queried the legacy vector table rather than the chunk
table; the corrected replay passed. This is a recovery check, not a retrieval
quality benchmark.

[Recovered settings screen](combined-pr-acceptance/index-recovered.png) ·
[Machine-readable result](combined-pr-acceptance/index-recovery-result.json) ·
[Native verification script](../apps/agp/tool/verify_desktop_index_recovery.py)
