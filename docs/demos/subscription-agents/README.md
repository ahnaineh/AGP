# ChatGPT plans and installed agents

Open **Settings → AI models → Connections**. **Continue with ChatGPT** opens OpenAI’s sign-in page. Pick an eligible model from the returned account catalog. **Use installed agent** discovers Codex, Claude Code, Google Antigravity (`agy`), and Pi. The chooser shows the version and, when the CLI exposes it, sign-in status. The agent default can be overridden under **Models**.

![ChatGPT and installed-agent actions in Duo’s AI models settings](connections.png)

## How a Send works

ChatGPT grants Duo its own registration for this installation. Duo uses browser OAuth with PKCE and verifies the ID token. It calls the public Responses API with the selected model, streams through the terminal event, and keeps tool execution and citation validation in Duo. The OS keyring protects the key to each encrypted session. When the keyring is unavailable, Duo offers a session lasting until close. **Manage usage** opens OpenAI’s plan controls. [OpenAI sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) · [Supported requests](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)

Installed agents receive one complete chat task and own their tool loop. Each driver launches the user’s binary in a fresh temporary directory. Codex uses structured `exec` events, Claude uses print-mode events, Antigravity uses ACP, and Pi uses its native JSON stream and extension API. Codex and Claude must report a subscription login. Pi uses its own OpenAI Codex login. Tool access expires with the turn. When a meeting is selected, Duo limits the meeting index and archive tools to it. Earlier answers and conversation summaries can travel with the task only if their source revisions are eligible for that meeting. A summary created for this request leaves the branch-wide summary available for other meetings. Duo validates citations before showing the answer. Stop ends the agent process. These routes are available for foreground chat. Existing speech and background roles keep their separate authorization.

The driver-per-runtime design, executable discovery, account checks and event normalization follow T3 Code’s approach. Duo uses its own evidence tools and one task per Send. The ChatGPT button uses OpenAI’s official sign-in mark. [T3 provider drivers](https://github.com/pingdotgg/t3code/tree/f0d930845dc4182280a275d0f101b9984831d5df/apps/server/src/orchestration-v2/Adapters) · [OpenAI button asset](https://developers.openai.com/assets/siwc/sign-in-buttons/chatgpt-logo-black.svg) · [Claude plan usage](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan)

## Verification

All meeting material in these runs was synthetic. The meeting fixture says Jon agreed to book the telescope room by Tuesday.

| Connection | Live Linux desktop result | Scripted coverage |
| --- | --- | --- |
| ChatGPT plan | User completed browser consent. Duo loaded 8 eligible models, answered a greeting and signed out. The live greeting contained no meeting citation. | Registered an account, rotated the token, sent a two-step Responses request, issued a meeting citation, restored the connection and signed out. Also rejected a bad signature, incorrect nonce, missing plan grant and interrupted stream. |
| Codex 0.172.0 | Answered Jon and Tuesday with 1 supporting citation. The original passage reopened after restart. The first development run could not call Duo’s tools until the bundled server received its own approval policy. | Native tool call, out-of-scope denial and citation reopen. A forged citation was withheld. Stop terminated the fixture agent and its child. |
| Claude Code 2.1.336 | The signed-in Pro account returned its usage limit. | Native tool call, out-of-scope denial and citation reopen. |
| Google Antigravity 1.5.24 | Answered Jon and Tuesday with 1 supporting citation. The original passage reopened after restart. Earlier runs exposed a CLI setting mismatch and a permission prompt for Duo’s tools. | ACP session, approval for a known Duo tool, denial of an unrelated permission, out-of-scope denial and citation reopen. |
| Pi 0.75.5 | The installed CLI requested its own login. | Loaded the packaged Pi extension, rejected an out-of-scope read and reopened the issued citation. |

All four scripted CLIs checked the prompt after a switch between meetings and the model argument after reconnecting. The selected meeting’s earlier answer was present. Answers with outside or mixed sources and the outside summary were withheld. A same-meeting summary was retained. A live Codex run with that setup answered Jon and Tuesday, and its citation reopened after restart. The scripted ChatGPT issuer rejected a refresh token, then Duo signed back in to the same account and returned a cited answer after restart. A temporary HTTP 503 recovered using the saved login. With the keyring locked, an open account signed out and disabled automatic reconnection. When the saved grant could not be unlocked after restart, Duo removed it locally and reported that remote revocation was unconfirmed. [OpenAI’s refresh error guidance](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery)

![A live Codex answer and its citation in the desktop composer](codex-answer.png)

### Reproduce on Linux

From `apps/agp`, use the existing E5 package source for a desktop build. The native target creates its own temporary workspace.

```sh
flutter build linux --debug -t tool/native_subscription_chat.dart
python3 tool/verify_installed_agents.py build/linux/x64/debug/bundle/agp
flutter test test/desktop_chatgpt_test.dart
```

For an opt-in live run, launch that binary with `DUO_TEST_CONNECTION` set to `chatgpt`, `codex`, `claudeCode`, `antigravity`, or `pi`. Each live run uses the selected account’s quota. Set `DUO_TEST_INTERACTIVE=1` to operate the real composer. The room-booking question triggers citation verification. The interactive fixture accepts other questions while waiting.
