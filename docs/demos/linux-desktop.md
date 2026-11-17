# Linux desktop integration checkpoint

The app at [`apps/agp`](../../apps/agp/README.md) hosts the existing durable source/chat stores and bounded agents. It adds a hands-on integration track without reducing the full roadmap. **Full multi-turn conversation/context management remains incomplete.** Saved independent investigations are not presented as that milestone.

![Actual Linux release app after clicking Add optional synthetic example](screenshots/linux-desktop-synthetic.png)

This is a native GTK/Flutter release-window capture on an isolated Xvfb display, not a browser rendering, design mockup or provider answer. The normal release entrypoint started with an empty temporary support directory; clicking the optional fixture imported the visible synthetic transcript through the actual app services. No provider was connected. A separate native debug launch of `tool/native_smoke.dart` also rendered and completed a hot reload. The release process's exclusive workspace lock was verified from another OS process using a nonblocking POSIX lock attempt.

## Acceptance evidence (2026-11-17)

- Flutter 3.47.6, Dart 3.13.5, Linux x64.
- Linux release build and native startup pass. Native screenshot above is actual fixture-import/evidence browsing, not live API acceptance.
- App fatal-info analysis and all 12 offline tests pass. Both adapter integrations traverse desktop controller → AssistantAgent → MemoryAgent → lexical search → original-source read → cited answer → durable restart. The responses and API keys in tests are synthetic transport inputs only.
- Tests cover explicit revision conflicts, immutable metadata, bounded text import, exact historical citations after correction, credential absence from all workspace files, interrupted/queued recovery without replay, auth-error redaction/no retry, cancellation, concurrent source changes suppressing release, the shared eight-request limit and exit during a request. Provider connect/disconnect is exercised in the actual widgets without dispatch. The actual shell renders synthetic evidence without layout exceptions.
- All 108 agent tests, 94 memory tests, and package fatal-info analysis pass after integrating main containing PR8/PR9. The new canonical browser test checks pagination, revision retention, exclusion, reopen and atomic rollback of rejected meeting/source imports.
- No credentials were accessed and no live model requests were made. Real provider access, response quality and account billing are intentionally unverified; users supply their own model ID and session-only key for Send.

## Reproduce

```sh
cd apps/agp
flutter pub get --enforce-lockfile
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter build linux --release
./build/linux/x64/release/bundle/agp
```

For a reproducible synthetic native shell launch, `flutter run -d linux --target tool/native_smoke.dart` creates a temporary workspace and imports only the clearly labelled fixture. This debug helper never configures a provider and is not the release entrypoint. No microphone or media capture is connected.

## Remaining acceptance

The runnable checkpoint supports import → explicit user-triggered provider investigation → inspect citations, with offline integration verification. Live API execution still requires the user's configured provider/model. The [opt-in meeting account workflow](../subsystems/memory/desktop-synthesis.md) covers bounded synthesis. Cross-turn context, effectful execution hooks/receipts, streaming UI, compaction, embeddings/local inference, capture/transcription, insights/actions, encryption/retention/backup and distribution qualification remain unfinished tracks. These are retained in the [full roadmap](../roadmap.md); none is simulated or declared complete by this shell.
