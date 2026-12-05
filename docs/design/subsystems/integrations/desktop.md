# Desktop integrations

Open **Settings → Integrations** to connect a provider, allow a specific operation and destination, and preview linked sources. OAuth maintains credentials in memory for the current AGP process. Closing AGP clears its credentials and access grants. Installed manifests and action receipts survive restart.

## Provider setup

| Provider | Setup | Read and write surface |
| --- | --- | --- |
| Google Calendar | Enable Calendar API in a Google Cloud project. Create an OAuth **Desktop app** client and configure the consent screen and test users. AGP uses a loopback callback on an ephemeral port. | List up to 25 linked events over a caller-selected interval of at most 90 days. Settings previews the upcoming 14 days. Create a timed event on the primary calendar. If reviewed attendees are present, Calendar is asked to send each an invitation. |
| Slack | Configure a Slack app for PKCE with the redirect `http://localhost:42813/agp/oauth`. Add user scopes `channels:history` and `groups:history` for reads and/or `chat:write` for posting. The workspace must admit the app and the user must have access to the destination. Approve in the browser and enter an exact channel ID from Slack. | Read up to 10 recent top-level messages from an allowed channel and fetch each original permalink. Post reviewed plain text as the connected Slack user. Workspace-wide search, DMs, threads and multiple workspaces per session are outside this surface. |

The release publisher sets `AGP_GOOGLE_DESKTOP_CLIENT_ID` and `AGP_SLACK_DESKTOP_CLIENT_ID` when running `bash tool/build_linux_release.sh` from `apps/agp`. An absent ID disables that connection. Set `AGP_GOOGLE_DESKTOP_WRITE=true` or `AGP_SLACK_DESKTOP_WRITE=true` to offer access to reviewed writes. Configure the corresponding provider scopes. Google's Desktop app clients also need `AGP_GOOGLE_DESKTOP_CLIENT_SECRET` at the token endpoint. Google treats it as non-confidential for installed apps, but keep it in a CI secret, never in the repository. CI passes the same values to the Windows build.

AGP pins its service endpoints, verifies OAuth state and the PKCE code verifier, uses the permissions the provider actually returned, and refreshes eligible credentials in session. Calendar uses the owned-events scope for writes and also enforces AGP's independent read/write choices. Source records contain the provider event ID or Slack channel/message timestamp and the provider's original URL. A read item without an exact source URL is excluded. An acknowledged write can have a receipt without a link when the provider does not supply a usable link or the follow-up lookup fails.

Disconnect immediately clears the connection and its workspace and extension grants. AGP attempts remote token revocation. Slack token rotation revokes access tokens individually and leaves the underlying installation in place. Remove the app or its authorization within Slack to revoke the installation. Revocation cannot recall an action that was already dispatched or erase links already retained by a caller.

[Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app) · [Calendar scopes](https://developers.google.com/workspace/calendar/api/auth) · [Calendar events](https://developers.google.com/workspace/calendar/api/v3/reference/events) · [Slack PKCE](https://docs.slack.dev/authentication/using-pkce/) · [Slack token rotation](https://docs.slack.dev/authentication/using-token-rotation/) · [Slack permalinks](https://docs.slack.dev/reference/methods/chat.getPermalink/)

## Declarative extensions

Provide `agp-extension.json` as the only file at the root of a ZIP, or at the root of a public GitHub repository. For GitHub, enter `https://github.com/owner/repo/tree/<40-character-commit-sha>`. AGP fetches only that pinned manifest without credentials or redirects. The local ZIP and manifest are limited to 64 KiB and 16 KiB, respectively. AGP validates the manifest without extracting any files.

```json
{
  "version": 1,
  "id": "meeting-followups",
  "name": "Meeting follow-ups",
  "permissions": [
    {"operation": "calendarCreate", "target": "primary"},
    {"operation": "slackRead", "target": "C0123456789"}
  ]
}
```

Other operations are `calendarRead` and `slackPost`. The confirmation shows the source and requested permissions. Installation stores the manifest and its origin. Each permission starts off and needs a matching workspace grant plus separate extension consent. Removing an extension clears its grants immediately. Existing manifests cannot be overwritten through import. Extensions declare which built-in adapters they can call. The format supports no code, arbitrary endpoints, token access, or automatic write triggers.

## Parent wiring

Import `package:agp/desktop_integrations.dart` for model and service types and `package:agp/desktop_integration_review.dart` for the shared approval dialog. The workspace service is `DesktopController.integrations`.

```dart
final receipt = await reviewAndExecuteIntegrationAction(
  context,
  controller.integrations,
  operationId: 'heads-up/${draft.itemId}',
  action: CalendarEventAction(
    title: draft.title,
    start: draft.start,
    end: draft.end,
    timezone: draft.timezone,
    attendees: draft.attendees,
  ),
);
```

The desktop app uses this bridge from the heads-up draft dialog. The shared integration dialog binds the account, event content, and invitees to the approval. The heads-up caller also checks that the follow-up still matches its reviewed revision before final authorization.

The same helper accepts `CalendarEventAction` or `SlackMessageAction(target: channelId, text: text)`. Desktop Send currently offers sourced chat presentations and a follow-up through the composer. Its catalog contains no external action intent. The helper returns `null` for cancellation, throws `IntegrationFailure` for stale or missing permission, and returns an `IntegrationReceipt` with `outcome`, `remoteId`, and `sourceUrl`. A caller that supplies its own review uses `draft(operationId:, action:, extensionId:)`, `approve(draft)` in its confirmation handler, and `execute(approval)`. Give upstream features the narrow `adapter(extensionId:)` view. Bind `extensionId` from the installed identity. That view offers read and draft methods. The trusted host retains approval and execution.

For reads, call `readCalendar(from:, until:, limit:, extensionId:)` or `readSlack(channel:, limit:, extensionId:)`. They return `List<IntegrationSource>` with `id`, `text`, `time`, and exact `url`. Pass only the portion required by the invoking feature and treat text as external data. Expose an explicit open link using the supplied URL.

A durable SQLite claim uses the caller's operation ID before any write. The claim also binds the account, destination, extension, and reviewed payload. Reusing the ID for changed content or a different account fails closed. Calendar uses a deterministic event ID and can reconcile a lost response by checking the remote event and its AGP marker. Slack writes with an unknown outcome are never re-posted automatically. The UI should report **Delivery unknown** and leave checking the named channel or calendar to the user. A stable operation ID is essential across reopening and across retries. Distinct IDs represent distinct authorized actions.

## Verification boundary

The normal Flutter tests exercise the desktop settings and shared review widgets, real loopback OAuth callbacks, controlled HTTP provider responses, durable action claims, ZIP and pinned GitHub manifests, revocation, and exact source URLs. All fixtures use synthetic accounts, messages, events and URLs. The tests do not install a Slack or Google app, use real credentials, send invitations/messages, verify Workspace/Slack administrator policy, issue real revocations, or validate live links. Real-service acceptance still requires a permitted disposable workspace and Google calendar to verify consent, provider routing, read access, invitation delivery, exact links and revocation.

## Screenshots

These are Linux Flutter desktop widget captures from the controlled integration test. All account names, links, events and messages are synthetic.

**Settings permissions and imported extension**

![Integration settings with Calendar, Slack, and an installed extension with separate permission controls](screenshots/integration-settings.png)

**Calendar event review**

![Calendar review showing the account, event, time zone, attendee and Create and invite button](screenshots/calendar-action-review.png)

**Slack message review**

![Slack review showing the workspace account, exact channel ID, message and Post message button](screenshots/slack-action-review.png)
