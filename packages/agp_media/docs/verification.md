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

Linux/Windows CI is configured for dependency locking, generation/schema drift,
format, analysis, tests, bundle build and VM demo execution. Windows CI results
were not available at local handoff. Symlink fixture coverage is Linux-only;
Windows symlink privileges are not assumed. No real disk-full mount, hardware
clock, device, power-loss, production migration or Flutter release was tested.
No debug app/DTD was running; pure Dart verification used fresh CLI processes.

See [package boundary and limitations](../README.md).
