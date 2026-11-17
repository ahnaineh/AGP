# Synthetic storage/recovery verification

Executed on 2026-11-17, Linux x64, Dart 3.13.5. All audio was generated fixture
PCM; no recording access, native capture, ASR, model calls or downloads occurred.
Dependency resolution downloaded Dart packages and SQLite's build asset.

- `dart pub get --enforce-lockfile`: passed.
- Drift generation and schema dump: passed; generated source/schema committed.
- `dart format --output=none --set-exit-if-changed .`: passed.
- `dart analyze --fatal-infos`: no issues.
- `dart test --reporter expanded`: **42 passed**. Includes seven abrupt child
  process exits (pending reservation, placeholder header, PCM append, validated
  partial, sealed metadata, rename, ready metadata), same boundaries with thrown
  exceptions, injected pre-write disk-full error preserving a prior completed
  asset, stereo frames, truncated partial, corrupt header/payload/frame length,
  unsafe paths, duplicate identity/path, unsupported format/bounds, and owner lock.
- `dart build cli --target example/recovery_demo.dart`: passed; bundled the SQLite
  native asset. Running the generated native Linux executable passed.

Observed native CLI output:

```text
partial: interrupted, frames=null, sha256=null
renamed: recovered, frames=160, sha256=e7531525a8818a3b06dc5c4e09269c351688352352117dc6caa3bba02d876112
second pass partial: interrupted
second pass renamed: ready
```

Reproduce with a new, explicitly chosen library directory:

```sh
cd packages/agp_media
dart build cli --target example/recovery_demo.dart
build/cli/linux_x64/bundle/bin/recovery_demo /tmp/new-media-library
```

Keep the entire generated `bundle` together. A bare `dart compile exe` executable
failed at runtime because it omitted SQLite's native asset; it is not the
supported packaging command. The demo preserves generated files for inspection.
The tests clean up only their own temporary fixtures.

## CI crash-worker correction

The first Windows runs failed all seven abrupt-exit checks before reaching the
worker: nested `dart run` tried to delete/rebundle `.dart_tool/lib/sqlite3.dll`
while the parent held it loaded (`PathAccessException`, access denied, exit 1
instead of 86). The previous owner-lock assertion could also accept this unrelated
startup error. It now requires the lock-file path in the child error output.

Run 44046345589's Linux job passed every step. Run 44046358944's Linux job was
cancelled during tests by matrix fail-fast after Windows failed; it did not
report a Linux assertion failure. Matrix fail-fast is now disabled.

The suite now builds one native crash-worker bundle in `setUpAll`, before opening
SQLite, with a separate temporary output directory. Every child launches its
bundled executable directly. No child reruns Dart build hooks or touches the
parent's native asset. The complete bundle is retained through all seven exits
and the live-parent owner-lock check, then deleted in `tearDownAll`. Plain
`dart test --reporter expanded` performs this setup automatically. The suite
allows two minutes for compilation on CI; compilation failure fails the suite.
All 42 tests passed locally with this worker, including every abrupt exit and
the strengthened lock assertion. Format, analysis, regenerated schema/source,
and the VM/native demo are checked again for this revision.

Linux/Windows CI is configured for dependency locking, generation/schema drift,
format, analysis, tests, bundle build, native demo and VM demo execution. Windows
proof for the corrected worker requires the new CI run; local verification is
Linux only. Symlink fixture coverage is Linux-only;
Windows symlink privileges are not assumed. No real disk-full mount, hardware
clock, device, power-loss, production migration or Flutter release was tested.
No debug app/DTD was running; pure Dart verification used fresh CLI processes.

See [package boundary and limitations](../README.md).
