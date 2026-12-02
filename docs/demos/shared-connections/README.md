# Shared provider connections

Add a direct or OpenRouter connection in **Settings → Connections**. You can keep the key in memory or remember it through the system keyring. Pick the connection and model in **Chat provider**, **Memory & notes**, or **Transcription**. OpenRouter discovery shows compatible models and upstreams for the selected role. Search matches model names and IDs. Save one upstream per OpenRouter role.

**Advanced → Model overrides** defaults Chat compaction and Heads-up to the chat route. Selecting another connection and model sends that role's requests there. A saved override with a disconnected connection is unavailable until you authorize it again. Connections and consent require activation again after restart.

OpenRouter transcription uses the existing saved-recording batch workflow and requires confirmation for each batch. Each track must fit within 24 MiB. OpenRouter receives the WAV and a request for timestamped words with speakers. AGP rejects a speech response missing speaker labels, and the existing archive pipeline still anchors the words to their recording times. Direct Speechmatics, Deepgram, and local speech retain their existing settings and dispatch controls.

## Settings screenshots

These screenshots show the real Flutter widgets driven by synthetic fixtures.

| Screen | Screenshot |
| --- | --- |
| Shared connection and session status | [Connections](connections.png) |
| Chat inheritance and independent overrides | [Advanced](model-overrides.png) |
| Model search and a pinned upstream | [OpenRouter model picker](openrouter-discovery.png) |

## Integration hooks

- `DesktopController.providerRoute(role)` returns the saved assignment. `providerForRole(role)` resolves its authorized session. The Heads-up detector uses a callable that reads `DesktopController.headsUpProvider`. The override stays unavailable until its own connection is authorized.
- `SessionProvider` carries `provider`, `modelId`, `credential`, and `upstream`. Pass all four to `LiveModelRegistration`. OpenRouter validates the route and sends one model with `provider.only`, `allow_fallbacks: false`, and `require_parameters: true`.
- `DesktopSpeechProfiles.bindConnections` projects the selected route into the saved-recording workflow. `DesktopSpeechRun.batch` accepts the OpenRouter route approved in the recording confirmation and compares it again before each upload.
- `OpenRouterCatalog` and `DesktopSpeechRun.routerClient` are transport seams for synthetic fixtures.

## Test

From `apps/agp`, run `flutter test test/desktop_shared_connections_test.dart test/desktop_provider_profiles_test.dart test/desktop_speech_test.dart test/desktop_synthesis_test.dart`. These tests use synthetic transport responses and credentials.

See [OpenRouter routing](https://openrouter.ai/docs/guides/routing/provider-selection), [OpenRouter transcription](https://openrouter.ai/docs/api/api-reference/stt/create-transcription), [Anthropic Messages](https://platform.claude.com/docs/en/api/http/messages), and [Ollama compatibility](https://docs.ollama.com/api/openai-compatibility).
