# Provider usage

Settings → Usage reads `provider-usage.sqlite` in the current workspace. Each text inference, transcription upload, or attempted live transcription session creates one row at dispatch. In-flight requests are shown separately. The result updates the same row with the outcome, reported tokens, processed audio, and cost where available. Stop aborts the inference transport immediately. OpenRouter lookups run only in the current app session. Each receipt uses the exact credential used to dispatch the request, and lookups on the same key share retry delays. A 429 slows every lookup on that key, with or without `Retry-After`. A fresh generation can return 404 for the first minute. The app retries it during that window and treats a 404 after that as final. Retry timers use elapsed time. Deleting a connection clears its pending lookups. If another connection on the same key saw the same generation, the lookup continues through that connection. A confirmed charge stays final when a weaker duplicate of the same generation arrives later. Closing the workspace aborts lookups and closes the ledger file without waiting for readers. Quitting or reopening after a crash leaves unfinished charges unknown. Unknown charges keep known totals approximate. Inline costs on errors are provisional, including errors without a generation ID and errors reported on a choice of an HTTP 200 response. An empty or unrecognised `x-generation-id` header is ignored, so a late body can still supply the ID. The ledger keeps a key-scoped digest for deduplication. Raw generation IDs, lookup credentials, and retry times stay in memory. Failed requests contribute to spend when the provider returns metered usage or a charge, including final live transcript ranges received before a disconnect, capped at the audio sent. Reports exclude older failed transcription estimates based on upload duration and keep any provider-reported charges. Provider catalog, credential validation, quota lookups, and transcription-job polling are outside the inference ledger.

The ledger holds the timestamp, provider, configured model ID, feature, and numeric accounting fields. It stores no prompts, answers, API keys, raw responses, or provider request IDs. `DesktopController.clearUsageHistory()` deletes the rows and clears in-memory rate-limit observations. Completions from calls already in flight cannot repopulate the cleared ledger.

## Reading the amounts

- Date ranges are rolling windows. Daily charts and tables group requests at dispatch by the local calendar date.
- OpenRouter totals use the reported USD charge, including zero-dollar requests. A reported cache discount can be negative when cache writes cost more than regular input. Upstream cost fields describe the provider's cost, which may differ from what OpenRouter charged the key. The app leaves unavailable token cost splits unallocated. [OpenRouter usage accounting](https://openrouter.ai/docs/cookbook/administration/usage-accounting) and [prompt caching](https://openrouter.ai/docs/guides/best-practices/prompt-caching)
- The totals add only recorded or estimable amounts. Unpriced requests remain visible and show `n/a` when there is no priced activity in the group. Cache savings compare known cache charges with the corresponding uncached price. Tokens sent for cache writes count once, in the cache-write bucket.
- Direct speech durations count mono PCM handed to the transport. OpenRouter transcription records the duration submitted with the request. Reconnects are separate sessions. Provider billing may differ after a partial upload, interrupted stream, minimum charge, or rounding.
- Ollama and local embeddings have no API cost. Embeddings do not contribute to cloud request or token counts.

## Estimate rates

Standard text and self-serve speech prices were checked on 2026-12-03. The table covers exact model IDs and omits unknown rates. Agreement discounts, credit usage, free tiers, explicit cache storage, and provider-level fees can change the actual bill.

| Provider and model | Input | Cache read | Cache write | Output |
| --- | ---: | ---: | ---: | ---: |
| OpenAI `gpt-6.2-astra` | $8.00 | $0.40 | n/a | $40.00 |
| OpenAI `gpt-6.2-sol`, `gpt-6.1-sol` | $2.00 | $0.10 | n/a | $10.00 |
| OpenAI `gpt-6.1-terra` | $1.00 | $0.05 | n/a | $5.00 |
| OpenAI `gpt-5-mini`, `gpt-5-mini-2025-08-07` | $0.25 | $0.025 | n/a | $2.00 |
| Anthropic `claude-sonnet-4-6` | $3.00 | $0.30 | $3.75 (5 min) | $15.00 |
| Gemini `gemini-3.8-flash` through 2026-12-31 UTC | $0.75 | $0.075 | n/a | $3.75 |
| Gemini `gemini-3.8-flash` from 2027-01-01 UTC | $1.50 | $0.15 | n/a | $7.50 |
| Gemini `gemini-2.5-flash` | $0.30 | $0.03 | n/a | $2.50 |
| Gemini `gemini-2.5-flash-lite` | $0.10 | $0.01 | n/a | $0.40 |

Text amounts are USD per million tokens. [OpenAI pricing](https://developers.openai.com/api/docs/pricing), [GPT-6.1 Terra](https://developers.openai.com/api/docs/models/gpt-6.1-terra), [GPT-5 mini](https://developers.openai.com/api/docs/models/gpt-5-mini), [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing), and [Gemini pricing](https://ai.google.dev/gemini-api/docs/pricing)

| Speech provider and model | Batch | Live | Unit |
| --- | ---: | ---: | --- |
| Deepgram Nova-3 monolingual | $0.0043 | $0.0097 | Audio minute |
| Deepgram Nova-3 multilingual | $0.0052 | $0.0112 | Audio minute |
| Speechmatics Enhanced | $0.50 | $0.54 | Audio hour |
| Speechmatics Standard | $0.30 | $0.30 | Audio hour |

Deepgram live estimates use the regular pay-as-you-go rate plus its diarization add-on. [Deepgram pricing](https://deepgram.com/pricing) and [Speechmatics pricing](https://www.speechmatics.com/pricing)

## Limits and integration

OpenRouter credit remaining comes from the authorized connection's key, so the figure can include usage outside this workspace. OpenAI and Anthropic show rate-limit values from their most recent response during this app session when available. Deepgram and Speechmatics show the workspace's audio minutes in the selected range. [OpenRouter key endpoint](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-key), [OpenAI rate limits](https://developers.openai.com/api/docs/guides/rate-limits), and [Anthropic rate limits](https://platform.claude.com/docs/en/api/rate-limits)

Query translation is tagged separately when the archive contains multiple search languages. The reset page can call `DesktopController.clearUsageHistory()`.
