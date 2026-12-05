# AGP desktop

The Flutter desktop app imports meeting transcripts and answers questions with citations to the local archive on Windows and Linux x64. Both also record meetings and transcribe the saved audio. `AgpApp` is the Flutter shell. `DesktopController` owns the workspace and handles Send, `DesktopPersonalMemory` stores user preferences, and `DesktopEmbeddings` manages the bundled E5 index.

## Run

From `apps/agp`, with the Linux dependencies in the [project README](../../README.md#2-download-and-run-the-app):

```sh
flutter pub get --enforce-lockfile
flutter run -d linux
flutter build linux --release
./build/linux/x64/release/bundle/agp
```

On Windows x64, install Flutter 3.47.6 and Visual Studio with the **Desktop development with C++** workload. Enable Windows Developer Mode so Flutter can create plugin symlinks. From `apps/agp` in PowerShell:

```powershell
flutter doctor -v
flutter pub get --enforce-lockfile
flutter run -d windows
flutter build windows --release
.\build\windows\x64\runner\Release\agp.exe
```

For a prebuilt copy, download **agp-windows-x64** from the Desktop validation run, extract all files to one folder, and launch **agp.exe** there. Windows saves remembered keys in Credential Manager and keeps the workspace under your user’s AppData directory. Use **Import text** to add transcripts, or **Record** to capture the default microphone and the system audio of the default output device. Windows recording has not been tested on real audio hardware yet; see the [Windows capture guide](../../docs/design/subsystems/capture/windows.md) for its limits and a manual test.

Keep the full release bundle together. Windows and Linux x64 builds bundle the pinned E5 CPU model under `data/embedding-models` and its notices under `licenses/e5`. For an offline build with cached Flutter and pub dependencies, set `AGP_E5_PACKAGE_SOURCE` to the absolute path of a verified bundle or its parent for your platform and pass `--no-pub` to its build command.

1. Import transcript text in **Meetings**, or record from the capture controls and transcribe the saved audio. [Linux capture guide](../../docs/design/subsystems/capture/desktop-tray.md), [Windows capture guide](../../docs/design/subsystems/capture/windows.md), [transcription guide](../../docs/design/subsystems/transcription/README.md).
2. Configure a connection in **Settings** and choose a chat model. Sending a question allows that model to process relevant transcript text and conversation context. [Provider settings](../../docs/design/platform/live-providers.md).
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

For a labelled synthetic workspace, run `flutter run -d linux --target tool/native_smoke.dart`. For integration release setup, see the [desktop integrations guide](../../docs/design/subsystems/integrations/desktop.md).
