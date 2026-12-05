# Duo documentation

Start with the [project README](../README.md). To build and run the app, use the [desktop setup guide](../apps/agp/README.md).

**Grading?** Start with the [rubric self-assessment](course/self-assessment.md), then the [rubric evidence index](rubric-evidence.md) and the [technical report](report.md).

| Where | What it is for | Who it is for |
| --- | --- | --- |
| [report.md](report.md) | The technical report: problem, design, results and limits. | Graders and reviewers. |
| [rubric-evidence.md](rubric-evidence.md) | Each rubric criterion, with links to the evidence for it. | Graders scoring the project. |
| [guide/](#guide) | How to use and test the app. | Testers and users. |
| [design/](#design) | How the app works and why it was built that way. | Reviewers and developers. |
| [evaluation/](#evaluation) | How we measure answers, retrieval and failure handling. | Graders checking the results. |
| [research/](#research) | Sources, technology choices and user interviews. | Graders checking the evidence. |
| [course/](#course) | Rubric self-assessment, rubric plan, demo script and repo governance. | The course team. |
| [visual/](#visual) | Brand, UI design and screenshot galleries. | Designers and reviewers. |
| [archive/](archive/README.md) | Old page names and where they went. | Anyone following an old link. |

Benchmarks, raw results and replay reports live in [eval/](../eval/README.md), outside `docs/`.

## Guide

- [Test walkthrough](guide/test-walkthrough.md): a step-by-step manual test of the app.
- [Product overview](guide/product-overview.md): what Duo does and its main workflows.
- [Reports and export](guide/export.md): saving answers and meetings as files.
- [Provider connections](guide/provider-connections/README.md): adding API keys and OpenRouter in Settings.
- [ChatGPT plans and installed agents](guide/chatgpt-and-installed-agents/README.md): using a ChatGPT plan, Codex or Claude Code.
- [Linux record and tray](design/subsystems/capture/desktop-tray.md) and [Windows capture](design/subsystems/capture/windows.md): recording on each platform.

## Design

Start with these:

- [Architecture](design/architecture.md): the main paths through the app.
- [Decision register](design/decisions.md): what we decided and why.
- [Roadmap](design/roadmap.md): what still needs validation.
- [Threat model](design/security/threat-model.md): threats, controls and the tests that check them.

Subsystems:

- [Memory](design/subsystems/memory/README.md): source revisions, retrieval, citation release and synthesis. Covers the [requirements](design/subsystems/memory/requirements.md), [data model](design/subsystems/memory/data-model.md), [retrieval](design/subsystems/memory/retrieval.md), [runtime](design/subsystems/memory/runtime.md) and a [worked example](design/subsystems/memory/worked-example.md).
- [Chat context and compaction](design/subsystems/chat/context-and-compaction.md): saved history and what is sent to the model.
- [Answer presentations](design/subsystems/chat/answer-presentations.md): tables, timelines and charts.
- [Capture](design/subsystems/capture/README.md): recording, with the [Windows capture plan](design/subsystems/capture/windows-plan.md).
- [Transcription](design/subsystems/transcription/README.md): [desktop providers](design/subsystems/transcription/desktop-providers.md), [live options](design/subsystems/transcription/live-options.md) and [engine research](design/subsystems/transcription/engine-research-2026-11-19.md).
- [Meeting organizer](design/subsystems/meeting-records/desktop-organizer.md): the meeting library.
- [Live heads-up](design/subsystems/capture/heads-up/README.md) and the [future insights design](design/subsystems/insights/live-insights.md).
- [Desktop integrations](design/subsystems/integrations/desktop.md): Calendar, Slack and other external actions.

Platform:

- [Assistant execution and tools](design/platform/agent-execution.md)
- [Provider connections](design/platform/live-providers.md)
- [Models and on-device inference](design/platform/models-and-providers.md)
- [Provider usage](design/platform/provider-usage.md)
- [Local embeddings and index lifecycle](design/platform/embedding-index.md)
- [Storage and process lifecycle](design/platform/storage-and-lifecycle.md)
- [Data policy](design/platform/data-policy.md)

## Evaluation

- [Evaluation approach](evaluation/README.md): how answers, retrieval and platform checks are graded.
- [Retrieval evaluation](evaluation/retrieval.md): the ranked-evidence benchmark.
- [Interface failures](evaluation/interface-failures/README.md): what the user sees when a run fails.

## Research

- [Research sources](research/sources.md): memory research and evidence labels.
- [Technology memo](research/technology.md): why Dart, Flutter, Drift and Genkit.
- [User evidence](research/user-evidence/user-evidence.md): five interviews, with the [raw answers](research/user-evidence/user-interviews.xlsx), a [diary template](research/user-evidence/five-day-diary.md) and the [follow-up study plan](research/user-evidence/follow-up-study-plan.md).

## Course

- [Rubric self-assessment](course/self-assessment.md): what each top score asks for, and our evidence.
- [Rubric plan](course/rubric-plan.md): EECE 503P criteria and our evidence.
- [Demo script](course/demo-script.md): the 10-minute live demo.
- [Owner acceptance](course/owner-acceptance.md): how changes reach `main`.

## Visual

- [Duo design](visual/duo/README.md): brand, themes, logo and screens.
- [Desktop design review](visual/desktop-design-review/README.md): the workbench layout.
- Screenshot folders without a page: [agent actions](visual/agent-actions/screens/), [partial chat answers](visual/chat/screens/) and [older demos](visual/demos/).

Screenshots that belong to one page stay next to that page.
