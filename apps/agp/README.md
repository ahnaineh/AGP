# AGP desktop

The Flutter Linux desktop app records audio, imports or transcribes meetings, and answers questions with citations to the local archive. `AgpApp` is the Flutter shell. `DesktopController` owns the workspace and handles Send, `DesktopPersonalMemory` stores user preferences, and `DesktopEmbeddings` manages the bundled E5 index.

## Run

From `apps/agp`, with the Linux dependencies in the [project README](../../README.md#build-and-run):

```sh
flutter pub get --enforce-lockfile
flutter run -d linux
flutter build linux --release
./build/linux/x64/release/bundle/agp
```

Keep the full release bundle together. Linux x64 builds bundle the pinned E5 CPU model under `data/embedding-models` and its notices under `licenses/e5`. For an offline build with cached Flutter and pub dependencies, set `AGP_E5_PACKAGE_SOURCE` to the absolute path of a verified bundle or its parent and use `flutter build linux --release --no-pub`.

1. Import transcript text in **Meetings**, or record from the Linux capture controls and transcribe the saved audio. [Capture guide](../../docs/subsystems/capture/desktop-tray.md), [transcription guide](../../docs/subsystems/transcription/README.md).
2. Configure a connection in **Settings** and choose a chat model. Sending a question allows that model to process relevant transcript text and conversation context. [Provider settings](../../docs/platform/live-providers.md).
3. Ask a question and open a citation to inspect the original revision. **Settings → Memory & notes** manages personal memory. Find optional background synthesis under **Settings → Advanced**.

The app keeps its workspace in the platform application-support directory. An alternate Flutter entry point can use the same startup path:

```dart
import 'package:agp/main.dart' show launchDesktop;

Future<void> main() => launchDesktop();
```

## Test

```sh
flutter analyze --fatal-infos
flutter test --concurrency 1 --reporter expanded
```

For a labelled synthetic workspace, run `flutter run -d linux --target tool/native_smoke.dart`. For integration release setup, see the [desktop integrations guide](../../docs/subsystems/integrations/desktop.md).
