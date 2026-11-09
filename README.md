# AGP — meeting memory design

**AGP is a repository placeholder, not the product name.** This repository currently contains specifications and synthetic evaluation material, not an implemented application.

The intended product is a personal, context-aware desktop meeting assistant. Its memory should develop a useful understanding of conversations over time, preserve the ability to inspect original evidence, and support local or selected API models. This documentation completes an initial **memory-system design baseline**, not the research or architecture of the entire application.

## Start here

1. [Scope and product requirements](docs/01-scope-and-requirements.md)
2. [Decisions and unresolved questions](docs/02-decisions.md)
3. [Architecture and component boundaries](docs/03-architecture.md)
4. [Data and narrative-memory model](docs/04-data-model.md)
5. [Synthesis and maintenance](docs/05-synthesis.md)
6. [Retrieval and context assembly](docs/06-retrieval.md)
7. [Tool and service contracts](docs/07-contracts.md)
8. [Agent instruction specifications](docs/08-agent-instructions.md)
9. [Consistency, jobs, and operations](docs/09-runtime.md)
10. [Live meeting insights and action boundary](docs/10-live-insights.md)
11. [Privacy, processing policy, and deletion](docs/11-data-policy.md)
12. [Technology selection and package research](docs/12-technology-options.md)
13. [Independent evaluation and optimization](docs/13-evaluation.md)
14. [Implementation milestones and acceptance](docs/14-implementation-plan.md)
15. [Research sources and disclosure boundaries](docs/15-research.md)
16. [Documentation review and handoff](docs/16-review-and-handoff.md)
17. [Worked narrative-memory example](docs/17-worked-memory-example.md)

## Machine-readable design artifacts

- [Contract schemas](contracts/README.md): JSON Schema definitions for the two memory tools and source ingestion.
- [Contract examples](contracts/examples/): valid request and response examples, including partial results and update receipts.
- [Evaluation pack](eval/README.md): synthetic event history, expected behavior, and experiment configuration.

## Status and interpretation

Baseline: **2026-11-09 / contract version 0.1**. Normative words such as MUST describe intended implementation behavior; they do not claim that behavior exists yet. Frameworks, packages, model IDs, numerical tuning values, and performance targets remain proposals until explicitly selected or measured. Architectural agreements are distinguished from proposed engineering defaults in the [decision register](docs/02-decisions.md).

No real meeting audio, private conversation exports, credentials, or original user-uploaded reports belong in this repository. All included test content is synthetic. No paid model evaluation has been run.

The next implementation step is a transcript-first, independently evaluable memory engine. Recording, diarization, desktop capture, meeting detection, Flutter UX, and production integrations are separate research tracks.
