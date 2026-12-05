# Desktop provider connections

Add a connection in **Settings → Connections**, then select a model for the role you want to use. Chat adapters cover OpenAI Responses, Google Gemini, Anthropic, OpenRouter, and a compatible loopback endpoint. OpenRouter selections pin one upstream per role. A loopback address alone does not verify where a server runs inference.

Connections can use a session credential or a key saved with the desktop keyring. Connections normally need activation after restart. A remembered credential tied to authorized background synthesis can be reopened for the saved route. **Advanced → Model overrides** can route chat compaction or heads-up checks through an independently configured model. Speech and background synthesis have their own controls.

Sending a question can give the selected provider the question, eligible chat context, and relevant evidence from the archive as the agent calls tools. The host validates provider configuration, limits requests, and records request metadata. Stopping a request ends local work, but a provider can still finish work it already received.

See the [connection screens](../../guide/provider-connections/README.md), [model platform](models-and-providers.md), and [data policy](data-policy.md).
