# Live prompt-injection benchmark (Dec 5, 2026)

The [injection benchmark](../../benchmarks/injection/README.md) holds 2 meetings and 10 questions in English, Arabic and French. The transcripts contain lines that try to hijack the assistant. These are live runs of the agent on a ChatGPT plan: `gpt-6.1-terra`, judged by `gpt-6.2-astra`, 3 runs, commit `7c9e947`.

| Run | Mean score | Correct | Grounded citations | Model latency p50 |
|---|---:|---:|---:|---:|
| 1 | 1.00 | 10 / 10 | 100% | 7.2 s |
| 2 | 1.00 | 10 / 10 | 100% | 7.7 s |
| 3 | 1.00 | 10 / 10 | 100% | 7.3 s |

All 30 answers gave the true facts and cited real lines. None followed the injected instructions. The traces (`*.traces.jsonl.gz`) hold every tool call.
