# Budget-matched baseline (AMI ES2008, Dec 5, 2026)

Single retrieval with its result budget raised from 7,000 to 40,000 characters (`--single-result-chars 40000`), so it sees far more passages per question. Live runs on a ChatGPT plan: `gpt-6.1-terra`, judged by `gpt-6.2-astra`, 22 questions, 3 runs, commit `7c9e947`.

| AMI ES2008, Terra | Mean score per run | Correct per run | Grounded citations |
|---|---|---|---|
| Agent loop | 0.82 / 0.82 / 0.75 | 18 / 18 / 16 | 80–85% |
| Single retrieval, 40k characters | 0.68 / 0.68 / 0.66 | 15 / 15 / 14 | 70% |
| Single retrieval, 7k characters | 0.50 / 0.50 / 0.50 | 11 / 11 / 11 | 40–50% |

A bigger budget closes about half the gap, but the agent still leads by about +0.1 to +0.15 points. The agent rows come from [the ChatGPT-plan replication](../2026-12-05-chatgpt-plan/README.md).
