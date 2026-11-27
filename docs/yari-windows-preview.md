# Yari Windows preview

The product is named **Yari**, using the user's supplied purple wordmark.
AGP remains the repository, package and storage identifier. The original
wordmark is preserved as supplied; the separate app icon is an extracted
interpretation of its ribbon symbol. Shared Flutter styling uses purple
accents, pale lavender surfaces and rounded controls in light and dark themes.

The Windows runner builds the existing desktop application. This preview
supports transcript-text import, meeting browsing and configured-provider chat.
Windows live capture and audio-transcription controls remain separate work.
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
