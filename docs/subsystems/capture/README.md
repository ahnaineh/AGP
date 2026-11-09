# Capture and meeting sessions

Status: **product intent agreed; research and contracts pending**.

Support background detection/recording of online meetings and manual recording of in-person meetings. Windows or Linux is acceptable; the first supported OS and detection strategy are not selected. Native APIs, Flutter plugins, FFI and app-managed helper processes are acceptable implementation mechanisms.

This subsystem should own recording/session state, device selection, microphone/system-audio routing, pause/stop behavior, media timeline alignment and recoverable media finalization. The desktop shell presents clear recording state and controls. The transcription subsystem consumes audio; the canonical source service links transcripts to session/media IDs.

Research must resolve per-OS capture access, device changes, headphones and echo, reconnect/suspend/resume, recording permissions/notice UX, meeting identity, repeated meetings with identical titles, process lifecycle, offline behavior, disk-full recovery and packaging. No current document establishes automatic support for every meeting application.

Proposed future acceptance evidence includes a real recorded microphone/system stream, stop/restart and device-change behavior, correct timeline alignment and a media recovery check. Exact tests and fixtures are not yet agreed. See [storage/lifecycle](../../platform/storage-and-lifecycle.md), [transcription](../transcription/README.md) and the [application roadmap](../../roadmap.md).
