# Models, providers and on-device inference

AGP runs the assistant with Genkit Dart core. The desktop owns application history, prompt assembly, authorization, budgets, and save operations. A model adapter declares what the model can do and where it processes data. Chat, compaction, live heads-up, synthesis, transcription, and embeddings can use different processing routes.

## Local inference

Local means inference on the user's machine. This includes a native runtime loaded by the app or a process on the same machine. An endpoint bound to localhost can forward requests, so verify where it runs inference when choosing a processing route.

The bundled E5 model runs on CPU on Linux x64. The app can run configured local transcription engines against saved audio. Model installation and artifact downloads are separate from inference. Missing artifacts should surface as a setup issue. See the [embedding lifecycle](embedding-index.md) and [desktop speech providers](../subsystems/transcription/desktop-providers.md).

## OpenAI Responses decision

The framework review kept Genkit core and allowed a narrow Responses adapter where the upstream plugin did not cover the required behavior. The desktop now registers that adapter alongside the other [provider connections](live-providers.md). Provider switching keeps the app's own history and evidence references.

The [technology memo](../../research/technology.md) records the reviewed releases and the scope of the original framework checks.
