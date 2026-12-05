# Sealed fresh benchmark: AMI ES2009 (Dec 5, 2026)

This is the one-time final run on the [sealed AMI ES2009 set](../../benchmarks/ami-es2009/README.md): 4 real meetings and 25 questions that were never used in development. It ran on final `main` (commit `7c9e947`), live on a ChatGPT plan with `gpt-6.1-terra`, judged by `gpt-6.2-astra`, 3 runs per design.

| Design | Mean score per run | Correct per run (of 25) | Grounded citations | Model latency p50 |
|---|---|---|---|---|
| Agent loop | **0.92 / 0.92 / 0.86** | 23 / 23 / 21 | 91% | 8.0–9.0 s |
| Single retrieval | 0.46 / 0.50 / 0.50 | 11 / 12 / 12 | 30–39% | 3.6–4.1 s |

On fresh real meetings, the agent's lead is about +0.4 points in every run, the same direction as every earlier comparison. We did not tune anything on these questions.
