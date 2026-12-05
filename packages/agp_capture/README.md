# agp_capture

The platform-neutral capture contract for AGP. `CaptureBackend` discovers
`CaptureTarget` routes and starts rolling `CaptureRecording` tracks. Each track
writes 16-bit PCM into an `agp_media` library as `session/track[/epoch]/part-N.wav`.
The package also classifies meeting presence from app, window, audio-session and
browser-tab names (`classifyMeetingSignals`). Presence alone does not establish
that the user joined a meeting.

Backends: [agp_capture_linux](../agp_capture_linux/README.md) (PipeWire) and
`WindowsCapture` in the desktop app (WASAPI, see the
[Windows capture guide](../../docs/design/subsystems/capture/windows.md)).

```dart
import 'package:agp_capture/agp_capture.dart';

void main() {
  final hints = classifyMeetingSignals(
    observedAt: DateTime.now().toUtc(),
    audioApplications: ['ms-teams'],
  );
  print(hints.single.status);
}
```

From this directory, run `dart pub get --enforce-lockfile` and `dart test`.
