# Research sources and disclosure boundaries

Reviewed 2026-11-09. External product capabilities and package APIs can change. Links establish published capabilities, not measured suitability for this project.

## Memory research

- [OpenAI: Dreaming — Better memory for a more helpful ChatGPT](https://openai.com/index/chatgpt-memory-dreaming/), June 4, 2026. Publicly describes background synthesis and temporal relevance. It does not disclose a reproducible internal schema, one-text versus multi-page storage, scheduling algorithm, or proof that a personal-context search tool is implemented as a subagent.
- [Anthropic: The components of agent memory](https://www.anthropic.com/research/components-of-agent-memory), November 6, 2026. Discusses notes, source transcripts, maintained representations including wikis, and background correction. The experiments include benefits and failure cases; they do not prove that the same representation will work for this application's meetings or chosen models.
- [Google Research: The sleep framework](https://research.google/blog/the-sleep-framework-a-new-way-for-llms-to-retain-knowledge-in-continual-learning/). Describes continual learning involving model parameters and training. That is distinct from this application's external notebook/retrieval design; no model-weight training is planned here.

## User-provided report

The conversation included *Persistent AI Memory Systems: A technical reference on memory, retrieval and tools*, version 1.1, dated October 11, 2026. Its distinctions between source history, synthesized context, query-time retrieval, temporal state, and provenance informed the discussion. Its tool inventory is a reported session observation, not independently verified evidence of current product internals. Its hosted multi-tenant sample implementation is not adopted wholesale.

The original report and private conversation exports are deliberately not committed. The present specifications are derived design decisions written for this project. They must not be presented as an implementation of OpenAI's proprietary architecture.

## Technology sources

See the [technology memo](technology.md) for linked official documentation covering the Dart framework comparison, Drift/SQLite, Flutter file locations, vector-search candidates and provider boundaries. Dart/Flutter, Drift and Genkit core are selected; exact implementation versions and model IDs remain open. No benchmark claims or relative performance rankings are asserted.

## Subsequent provider and embedding findings

The [model platform](platform/models-and-providers.md) records the inspected Genkit Responses trackers and OpenAI reasoning/tool constraints, including the choice to retain Genkit. The [embedding lifecycle](platform/embedding-index.md) records the single-local-default decision and migration guidance. These complement the initial framework review; all upstream issue states are dated observations, not delivery promises.

## Evidence labels used in this project

- **Agreed:** explicitly accepted conversational design direction.
- **Proposed:** an engineering specification or default to test.
- **Published:** directly supported by an external primary source.
- **Observed:** backed by an actual project run/artifact, with configuration and limitations.
- **Unknown:** not established; do not fill it in with plausible architecture.

There are currently no observed memory-engine performance results. Documentation/fixture validation and selected dependency tests from the framework review are completed evidence; neither establishes AGP runtime correctness.
