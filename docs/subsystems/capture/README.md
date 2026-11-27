# Capture and meeting sessions

The Linux notebook supports explicit PipeWire capture, local WAV inspection,
and presence offers. See [Linux notebook capture](desktop-tray.md) for use,
limits, and verification. Windows capture and automatic joined-session detection
remain open. The [Windows implementation plan](windows-plan.md) separates native
capture work from the headless saved-audio path that has been validated.

Support background detection/recording of online meetings and manual recording of in-person meetings. The Linux workflow uses app-managed PipeWire tools for capture and native playback presence hints.

This subsystem should own recording/session state, device selection, microphone/system-audio routing, pause/stop behavior, media timeline alignment and recoverable media finalization. The desktop shell presents clear recording state and controls. The transcription subsystem consumes audio; the canonical source service links transcripts to session/media IDs.

Research must resolve per-OS capture access, device changes, headphones and echo, reconnect/suspend/resume, recording permissions/notice UX, meeting identity, repeated meetings with identical titles, process lifecycle, offline behavior, disk-full recovery and packaging. No current document establishes automatic support for every meeting application.

Proposed future acceptance evidence includes a real recorded microphone/system stream, stop/restart and device-change behavior, correct timeline alignment and a media recovery check. Exact tests and fixtures are not yet agreed. See [storage/lifecycle](../../platform/storage-and-lifecycle.md), [transcription](../transcription/README.md) and the [application roadmap](../../roadmap.md).
