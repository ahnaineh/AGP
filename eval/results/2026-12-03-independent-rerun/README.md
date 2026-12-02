# Independent rerun on Windows, 2026-12-03

**Question.** Can someone outside the code follow the written reproduction steps
on a fresh clone, on a different machine and operating system, and get the
published results?

**Result.** Yes, with no differences. Following "Reproduce" in
[`2026-12-02-baselines/README.md`](../2026-12-02-baselines/README.md), all 6
recorded Larkspur runs were rebuilt offline (no API key, no model calls). The
rebuilt comparison table is byte-identical to the one built from the committed
`final/` reports, and every one of the 660 rebuilt answers has the same score
and verdict as `final/`. Separately, a live run on the AMI ES2008 fresh cases
reproduced the agent vs. single retrieval gap on real meetings (see
[`2026-12-02-ami`](../2026-12-02-ami/README.md)).

Rerun by Aseel Mousa, who did not write the evaluation harness or record the
Larkspur runs.

## Environment

| | |
|---|---|
| Machine | Windows 11 x64 laptop (the runs were recorded on Linux) |
| Shell | Windows PowerShell 5.1 |
| Dart | 3.13.5 (stable), installed from the official zip |
| Git | 2.56.0.windows.1 (default `core.autocrlf=true`) |
| Clone | fresh `git clone https://github.com/ahnaineh/AGP.git` |
| Checkout | worktree at `1189d75`, as the instructions require |
| Labels | `b55ff38` Larkspur labels, exported with LF line endings |

## What was checked

| Step | Runs | Outcome |
|---|---|---|
| 1. Re-parse each recording against the `b55ff38` labels (`--reparse`) | 6 | exit 0 on all 6. 0 request, role or question divergences; benchmark hash unchanged. |
| 2. Replay the saved re-grade judge exchanges (`rejudge --replay`, `t003`, `t007`, `t045`, `t063`) | 6 | exit 0 on all 6. |
| 3. Strict replay of the cassettes step 1 writes (no `--reparse`) | `agent-1`, `single-text-1` | exit 0, `exact_reproduction: true`, 110 questions, 0 divergences each. |
| 4. `compare_runs` on the rebuilt reports vs. on `final/` | 3 + 3 | Identical output (byte for byte). |
| 5. Per-question check against `final/` | 660 answers | 0 score or verdict differences. Each run's summary block is identical. |

Rebuilt run means: agent 0.9182, 0.8818, 0.9227; single retrieval 0.5773,
0.5727, 0.5364, matching the published table (agent **0.908**, single retrieval
**0.562**, paired difference +0.345, 95% CI 0.271 to 0.423).

Total time: 18 minutes (00:34 to 00:52 local). Cost: $0.

## Notes on the instructions

The steps are correct and complete. These points would help the next person,
especially on Windows:

1. **The commands are bash only.** `mkdir -p`, `/tmp`, `git archive | tar -x`,
   `case`, and `diff <(…) <(…)` do not run in PowerShell. A PowerShell version
   of the same steps is in [`reproduce.ps1`](reproduce.ps1). It uses
   `git archive -o` and the `tar.exe` that ships with Windows, and
   `Compare-Object` for the final diff.
2. **Setup for the evaluation alone.** The top-level README pins Dart 3.13.5 but
   only describes the full Flutter app build. Replaying the evaluation needs only
   the plain Dart SDK, with no Flutter or Visual Studio. With the SDK zip,
   `$env:Path` must include `dart-sdk\bin` in every new shell. `dart pub get` must be run in
   `packages/agp_agent` first. There is no `pubspec.yaml` at the repository
   root, so running it there fails. One line saying this would help.
3. **Line endings were not a problem.** Windows Git defaults to
   `core.autocrlf=true`, but `.gitattributes` keeps `eval/benchmarks/**` LF and
   `eval/results/**` binary, so the checked-out benchmark and cassettes were
   byte-exact. The `b55ff38` export still needs the `-c core.eol=lf` override, as the README says.
4. **"Reparse changed 110 question(s)" is expected.** Step 1 prints this for
   every run. It is explained further down the README (the validated judge adds
   fields to every judgement). Saying so next to the command would avoid alarm.
5. **Recorded costs are printed during replay** (e.g. `$1.917`). They are the
   original spend from the cassette, not new charges. Worth one line in the
   instructions.
6. **`eval_answers` refuses to overwrite an existing `--output`.** This is a
   good safeguard. Rerunning into the same folder needs a new path.
7. **Text encoding of saved output.** In PowerShell 5.1, saving `compare_runs`
   output with `Out-File` turns the en dash in confidence intervals into `ΓÇô`.
   Both sides of the diff are affected the same way, so the comparison holds.
   PowerShell 7, or `[Console]::OutputEncoding = [Text.Encoding]::UTF8`, avoids
   it.

## Files

- `reproduce.ps1`: the PowerShell script used for this rerun. It writes to
  `%USERPROFILE%\agp-repro` and prints a summary.
- `summary.txt`: its output on this machine.
- `compare-rebuilt.txt`: the `compare_runs` table from the rebuilt reports
  (identical to the one from `final/`).
