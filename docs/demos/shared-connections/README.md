# Shared provider connections

Add a direct or OpenRouter connection in **Settings → Connections**. You can keep the key in memory or remember it through the system keyring. Pick the connection and model in **Chat provider**, **Memory & notes**, or **Transcription**. OpenRouter discovery shows compatible models and upstreams for the selected role. Search matches model names and IDs. Save one upstream per OpenRouter role.

**Advanced → Model overrides** defaults Chat compaction and Heads-up to the chat route. Selecting another connection and model sends that role's requests there. A saved override with a disconnected connection is unavailable until you authorize it again. Existing profile names, default model IDs, and keyring slots migrate in place on the first settings write. Connections and consent require activation again after restart.

OpenRouter transcription uses the existing saved-recording batch workflow and requires confirmation for each batch. Each track must fit within 24 MiB. OpenRouter receives the WAV and a request for timestamped words with speakers. AGP rejects a speech response missing speaker labels, and the existing archive pipeline still anchors the words to their recording times. Direct Speechmatics, Deepgram, and local speech retain their existing settings and dispatch controls.

## Settings screenshots

These screenshots show the real Flutter widgets driven by synthetic fixtures.

| Screen | Screenshot |
| --- | --- |
| Shared connection and session status | [Connections](connections.png) |
| Chat inheritance and independent overrides | [Advanced](model-overrides.png) |
| Model search and a pinned upstream | [OpenRouter model picker](openrouter-discovery.png) |

## Integration hooks

- `DesktopController.providerRoute(role)` returns the saved assignment. `providerForRole(role)` resolves its session credential and model. The Heads-up owner can use `providerRoute(ProviderRole.headsUp) != null` to distinguish a configured override that needs authorization from chat inheritance. The Heads-up owner owns `headsUpProviderOverride`, calendar draft review, and `AgpApp.onCalendarDraft`.
- `SessionProvider` carries `provider`, `modelId`, `credential`, and `upstream`. Pass all four to `LiveModelRegistration`. OpenRouter validates the route and sends one model with `provider.only`, `allow_fallbacks: false`, and `require_parameters: true`.
- `DesktopSpeechProfiles.bindConnections` projects the selected route into the saved-recording workflow. `DesktopSpeechRun.batch` accepts the OpenRouter route approved in the recording confirmation and compares it again before each upload.
- `OpenRouterCatalog` and `DesktopSpeechRun.routerClient` are transport seams for synthetic fixtures.

## Verification

| Check | Result |
| --- | --- |
| Desktop suites and targeted Settings navigation | 45 passed, including the consent-label assertion rerun |
| Agent provider suites | 35 passed |
| Dart static analysis | Clean for the app and scoped agent sources |
| Native desktop | Isolated Linux debug launch and Flutter hot reload passed |

The routing fixtures exercise the actual chat tool loop, successful memory synthesis, and explicit compaction override. They inspect pinned OpenRouter text and audio requests. The batch fixture confirms that missing speaker labels prevent publication, then archives a valid two-speaker response and verifies that repeating the same batch does not upload it again. Anthropic and Ollama fixtures inspect their direct tool call and tool-result requests.

Run from the app package with the shared Flutter SDK.

```sh
flutter test test/desktop_shared_connections_test.dart test/desktop_provider_profiles_test.dart test/desktop_speech_test.dart test/desktop_synthesis_test.dart
```

From `packages/agp_agent`, run `dart test test/src/live_provider_test.dart test/src/text_adapters_test.dart`.

The checks inspect HTTP requests at the transport boundary and use synthetic keys, text, and audio. Provider account access, live OpenRouter catalog and upstream behavior, hosted inference and billing, a running Ollama installation, and a real keyring session require separate verification. The Heads-up team's runtime and calendar handoff are integrated on its branch. Hosted GitHub Actions jobs were blocked at startup by an account billing restriction.

See [OpenRouter routing](https://openrouter.ai/docs/guides/routing/provider-selection), [OpenRouter transcription](https://openrouter.ai/docs/api/api-reference/stt/create-transcription), [Anthropic Messages](https://platform.claude.com/docs/en/api/http/messages), and [Ollama compatibility](https://docs.ollama.com/api/openai-compatibility).
