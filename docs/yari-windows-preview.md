# Yari Windows preview

The product is named **Yari**, using the user's supplied purple wordmark.
AGP remains the repository, package and storage identifier. The original
wordmark is preserved as supplied; the separate app icon is an extracted
interpretation of its ribbon symbol. Shared Flutter styling uses purple
accents, pale lavender surfaces and rounded controls in light and dark themes.

The Windows runner builds the existing desktop application. This preview
supports transcript-text import, meeting browsing and configured-provider chat.
The `codex/windows-meeting-capture` follow-up adds selected-app/microphone
recording and exposes the existing recording/transcription controls on Windows;
see the [capture checkpoint](subsystems/capture/windows-app-capture.md) for
verified behavior and the remaining real-call validation.
The rename retains the existing `dev.agp/agp/workspace-v1` support directory.

Build with Flutter 3.47.6 / Dart 3.13.5 and Visual Studio C++ Build Tools:

```powershell
cd apps/agp
flutter pub get --enforce-lockfile
flutter build windows --release
.\build\windows\x64\runner\Release\yari.exe
```

Keep the complete release directory together. Windows plugin links require
Developer Mode, symlink privileges or local directory junctions. The optional
`tool/build_windows_release.ps1` helper prepares local plugin junctions.

Validation on 2026-11-27: static analysis clean; existing toolbar controls pass
at 720, 800 and 960 px after adjusting the compact-layout breakpoint. The first
960 px run exposed a 0.55 px overflow, corrected before the passing rerun.
Native Linux titles were updated, but Linux was not rebuilt during this change.
This branding work does not change the published speech-quality measurements.

Linux uses the same Flutter theme and wordmark. Native window/tray titles and
the recording overlay use Yari branding; the release bundle includes the icon
and `install_linux_launcher.sh`. Run that script from the extracted Linux
bundle to add the Yari launcher and icon. The executable, application ID and
data namespace remain unchanged on Linux. A native Linux rebuild is required;
these packaging changes have not been executed on this Windows machine.

Typography now uses bundled Manrope Regular, Semibold and Bold, with its SIL
Open Font License included. Chat and model-role selectors open searchable
choice lists with selected-state checkmarks. Searching or cancelling does not
apply a choice; selecting the explicit inheritance option still clears a role
override. Settings categories use larger, labelled icon buttons and clear
selection borders. These shared Flutter changes apply on Windows and Linux.
Sixteen picker, toolbar and shared-connection checks pass, with clean analysis.

The message composer now has a roomier rounded surface, a purple focus outline
and a pill-shaped Send/Stop button. The model selector and Ctrl+Enter shortcut
retain their existing behavior. Chat replies are labelled Yari and use a vector
speech bubble based on the bubble above the wordmark's i. Meetings uses rounded
participant cards; Settings uses a matching rounded sliders tile. All three
icons share the lavender-to-purple palette and scale without bitmap blur.
The toolbar switches to its compact layout sooner to fit the larger icons.

Composer/icon validation: 10 widget checks pass, covering Send/Stop
cancellation, the narrow dark reply footer, draft retention through resizing
and navigation, compact settings, capture-toolbar controls at three widths,
and explicit model selection. Static analysis reports no issues. An initial
800 px toolbar overflow was corrected before the passing rerun. Linux still
requires its native rebuild and on-device visual check.
The Windows release compiled successfully in 106.4 seconds and was reopened.
The actual app was visually checked for the three navigation icons, Yari reply
label and new composer. No live provider request was made during verification.

The follow-up capture branch adds a finite animated welcome tour on the Chat
screen at normal desktop sizes. It introduces Capture, Organize and Recall,
includes replay/dismiss controls, and opens Meetings through its explore action.
The introduction settles after 6.2 seconds and honors reduced motion. Compact
windows retain the conversation space. Meetings also has a small purple
companion that briefly waves on entry.

The next design revision replaces that small, short-lived banner with a
dedicated welcome page on desktop launch. A large animated stage cycles through
Capture, Organize and Recall while the page is open; the user can select a
feature, pause motion, open chat, inspect meetings or open recording setup.
The Yari wordmark returns to Home without discarding a chat draft. Compact
windows scroll instead of hiding the introduction. Motion stops when leaving
Home and respects the system's reduced-motion preference. Existing Chat and
Meetings navigation and shortcuts remain available in the toolbar.

![Dedicated animated welcome page, rendered from Flutter](desktop-design-review/yari-animated-home.gif)

Revision validation: four welcome interaction checks pass, including launch,
return navigation with a preserved draft, compact-window access, reduced
motion and pause/resume after the former six-second cutoff. Three toolbar and
four existing chat/settings/navigation checks also pass. Static analysis is
clean. The actual Flutter widgets were rendered across a complete animation
cycle for visual review. Native Linux launch validation remains deferred.
The Windows release rebuilt in 125.3 seconds and was reopened successfully on
the welcome page. The large animated preview, feature tabs and companion were
inspected in the running Windows app. This launch was no longer blocked by
Application Control; no Windows security settings were changed by the agent.

The desktop pointer can now be a small Yari creature. Its fingertip marks the
real click position and a short press animation plays on mouse-down. A
translucent cursor annotation leaves the underlying button hover, clicks, text
focus and wheel events available. The visual cursor hides when leaving the
view, including during a drag, and does not cover the app's hit-testing surface.
Home includes a session-level Creature pointer toggle to restore the normal
cursor. Click motion follows the reduced-motion setting. The operating-system
title bar and other applications keep their normal pointer behavior.
Two pointer interaction tests pass, including dragging off a button without
clicking, ordinary-pointer restoration, text-field focus and wheel scrolling.
The final Windows release rebuilt in 120.2 seconds and reopened with the
Creature pointer toggle enabled. Its presence was confirmed in the live app;
the click pose below is an actual-widget render with a synthetic mouse gesture.

![Yari creature pointer pressing a feature](desktop-design-review/yari-creature-cursor.png)

![Earlier compact welcome preview](desktop-design-review/yari-feature-tour.gif)

This is an offscreen render of the actual widgets, not a native Windows launch.
The visual renderer and four navigation/chat checks pass after keeping the
welcome tour out of compact windows. The first compact run exposed reduced
conversation space; the responsive visibility rule was corrected before rerun.

Later rebuilt binaries were blocked by Windows Smart App Control. Local
signature inspection reports `NotSigned`; Code Integrity event 3077 identifies
the `VerifiedAndReputableDesktop` policy. This blocked both a normal launch and
the new silent end-to-end audio diagnostic. A successful build does not imply
the executable was launched or that the real Zoom stop issue is resolved. An
approved trusted build is required for those runtime checks.
Microsoft identifies this policy as Smart App Control. See the
[supported signing requirements](https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/code-signing-for-smart-app-control)
and [Smart App Control FAQ](https://support.microsoft.com/en-gb/windows/security/threat-malware-protection/smart-app-control-frequently-asked-questions).
