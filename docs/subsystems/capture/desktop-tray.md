# Linux meeting capture controls

The desktop controller defaults to offering capture. App, window and stream
presence can show an offer. Only verified meeting-session evidence qualifies for
automatic capture, and only after the user enables **Automatically start
capture**. The setting applies to new verified joins and persists in the
local workspace. **Start meeting** in the notebook or tray starts an explicit
manual session without detector evidence.

The Linux runner renders a small GTK window for offers, recording status and
stop controls. It supports an Ayatana AppIndicator tray when the compatible
runtime library and a StatusNotifier host are present. Window Close hides the
notebook only while there is a confirmed tray host. Losing the tray restores a
hidden notebook. **Quit AGP** goes through Flutter's cancelable exit handler.
The compositor controls overlay placement and stacking on Wayland. The notebook
panel also exposes the controls.

## Desktop host entry point

Import `desktop_capture.dart` and `desktop_capture_panel.dart` in the desktop
host. After opening the workspace, construct one controller and attach its Linux
runner bridge.

```dart
final capture = await DesktopCaptureController.open(
  preferences: File(p.join(controller.directory.path, 'capture-preferences')),
  start: hostStartCapture,
  stop: hostStopCapture,
);
await capture.connectLinux();
```

Mount `DesktopCapturePanel(controller: capture)` in notebook content above the
main list, with enough vertical room or in a scrollable container. The GTK
overlay and tray use the same controller over
`org.agp.notebook/desktop_capture`. This requires no Flutter plugin dependency.

- `hostStartCapture(DesktopMeetingOffer? offer)` selects the configured sources
  and awaits actual capture startup. A null offer means manual start. Use the
  occurrence ID to look up host-owned metadata for detected sessions. If startup
  fails, clean up any partially opened tracks before throwing.
- `hostStopCapture()` requests stop and awaits cleanup/finalization. If capture
  remains live, throw to retain recording status and retry controls. If capture
  has ended with a media issue, the host should surface the issue in its own
  session UI. Report spontaneous termination with
  `capture.captureEnded(message: ...)` only after checking that the completed
  backend operation is the current session.
- Route fresh detector events through `capture.observe(DesktopMeetingOffer(...))`.
  For the current meeting, use the same nonempty occurrence ID when presence
  becomes verified joined. Allocate a new ID for a subsequent meeting. Set
  `verifiedJoined: true` only from verified joined-session evidence such as
  authoritative provider state. A process, a matching window or a PipeWire
  stream alone can only create a presence offer. Call
  `capture.withdrawOffer(occurrenceId)` on loss of evidence. The controller
  expires an unhandled offer after one minute. The detector owns debouncing,
  occurrence identity and staleness checks. Supply one current occurrence in
  order and drop out-of-order updates from retired occurrences.
- In `didRequestAppExit`, call `if (!await capture.prepareToExit()) return
  AppExitResponse.cancel;` before closing the existing desktop controller and
  returning `AppExitResponse.exit`. Stop delivering detector updates and dispose
  the capture controller once quitting has been accepted.

## Simulated verification

Run `flutter test test/desktop_capture_test.dart` and
`dart analyze lib/desktop_capture.dart lib/desktop_capture_panel.dart
test/desktop_capture_test.dart` from `apps/agp`. The test callbacks use in-memory
counters and controlled completion. They make no device or PipeWire calls.
