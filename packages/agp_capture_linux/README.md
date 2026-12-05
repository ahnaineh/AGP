# agp_capture_linux

Discovers Linux PipeWire microphones and playback streams, classifies meeting presence, and records a selected route into an `agp_media` library. `LinuxCapture` implements `CaptureBackend` from [agp_capture](../agp_capture/README.md) and re-exports its types. It returns a `CaptureDiscovery` containing `CaptureTarget` and `MeetingEvidence` values. A started `CaptureRecording` exposes stop and completion. Presence signals alone do not establish that the user joined a meeting.

```dart
import 'package:agp_capture_linux/agp_capture_linux.dart';

Future<void> main() async {
  final discovery = await LinuxCapture().discover();
  for (final target in discovery.targets) {
    print(target.kind.name);
  }
}
```

From this directory, run `dart pub get --enforce-lockfile` and `dart test test integration_test`. Native capture also needs Linux and the PipeWire command-line tools. See the [capture guide](../../docs/design/subsystems/capture/desktop-tray.md).
