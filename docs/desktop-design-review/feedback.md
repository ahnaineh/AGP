# Desktop meeting and conversation follow-up

Meetings opens the same recording before and after transcription. Its detail brings together notes, saved WAVs, transcription, and transcript edits. Saving text creates a new revision with the original timing and attribution. Deleting text removes its archived revisions and invalidates affected citations. Unfinished Whisper work appears when the available audio still matches a saved checkpoint and windows remain.

Chat opens the latest 40 turns at the composer. Scrolling up loads another page and keeps the current reading position. Recording events share a collapsed entry. Evidence opens the saved excerpt with the meeting name and, when available, the speaker and time range.

Connections holds the keys and reusable model choices. Chat, memory, and the other model roles select from those choices. Memory shows the chat model it inherits or its assigned override. Saved Speechmatics and Deepgram keyring references move into Connections without copying keys or authorizing dispatch. Switching speech routes, changing spoken language, or restarting clears automatic transcription permission. OpenRouter saves a pinned upstream with each curated route. Refresh fetches compatible catalogs and upstreams for curated or selected models. A failed refresh leaves the saved catalog and pinned routes available. Ollama can list locally installed models.

## Desktop app authorization

- **Google Calendar.** Register a Google OAuth Desktop app, enable the Calendar API, and configure the consent screen. Set `AGP_GOOGLE_DESKTOP_CLIENT_ID` and `AGP_GOOGLE_DESKTOP_CLIENT_SECRET` in the launch environment, or enter the desktop client details in Integrations under Advanced app registration for this session. Connect opens the system browser with PKCE and an ephemeral `127.0.0.1` callback. The documented desktop loopback flow is required. Custom schemes and pasted authorization codes are outside this flow. [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app)
- **Slack.** Register a Slack app, enable PKCE, register `http://localhost:42813/agp/oauth` exactly, and request user scopes. Workspace installation or approval depends on the organization. Set `AGP_SLACK_DESKTOP_CLIENT_ID` or enter the app ID under Advanced app registration for this session. Slack distinguishes this public-client localhost redirect from its HTTPS server install flow. Desktop redirects support user scopes. [Slack PKCE](https://docs.slack.dev/authentication/using-pkce/) · [Slack OAuth installation](https://docs.slack.dev/authentication/installing-with-oauth/)
- Environment-configured connections request read access by default. Request write access under Advanced app registration. AGP still requires an explicit review for each write. Provider registration, browser consent, and any workspace installation approval remain separate steps.

## Native Linux evidence

![Populated conversation from the extracted Linux package](feedback/01-conversation.png)

| Workflow | Extracted package, 1440 × 900 |
| --- | --- |
| Conversation and exact saved passage | [Conversation](feedback/01-conversation.png) · [Evidence inspector](feedback/02-evidence.png) |
| Generated and imported text | [Generated transcript](feedback/03-transcript.png) · [Edit transcript](feedback/04-edit-transcript.png) · [Imported transcript](feedback/05-imported-transcript.png) |
| Capture and transcription | [During recording](feedback/06-recording.png) · [Saved WAV and next action](feedback/07-saved-recording.png) · [Transcribe the selected recording](feedback/08-transcribe-recording.png) |
| Connections and sign-in | [Connections](feedback/09-connections.png) · [Integrations](feedback/10-integrations.png) |

The replay seeded eight synthetic meetings and three canned chat answers. The package used the ordinary production entrypoint. The screenshots show the X11 app with synthetic data. A private PipeWire graph provided one synthetic microphone recording. Its archive ID matched during capture, after stop, and after restart. One WAV was available and the untouched recording showed no Whisper resume action.

Flutter analyzer found zero issues. The scoped regression run passed 131 tests and skipped three. The tests exercised paged chat across navigation, original citation reopening, stale transcript deletion, capture identity across restart, and speech keyring migration. The Linux amd64 Debian package passed checksum verification and had all runtime libraries present on the test host.

Google, Slack, and external model providers were covered by documented contracts and scripted transports. Provider registration, real-account consent, live inference, and Wayland acceptance remain outside this run.

The package was built from `4c7c034723174bd8e7bf58b5773c6ed435e5f993` before the evidence-only commits. The file is 116,069,170 bytes. SHA-256 is `d9327a12d898d99cd82cfe20690193935ba5df7b565ec9dc890d950e81d5d86f`.
