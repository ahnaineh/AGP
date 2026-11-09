# Product overview

Status: **product direction agreed; complete application specification still in progress**. See the [decision register](../decisions.md) for the distinction between agreements and proposals.

## Purpose

A personal, context-aware desktop assistant that helps its user recall and act on meeting discussions. It should support online meetings across applications such as Meet, Teams and Zoom, and manual recording for in-person meetings. Automatic meeting detection is intended product behavior, not an already solved capture technique or an endorsement of a meeting-bot architecture.

The user can ask what happened, when it happened, whether a subject was discussed today or previously, what changed, and why a decision was made. Answers should be able to refer back to the relevant meeting and passage. Memory should retain rich context and relationships, not only a limited taxonomy of facts or tasks.

## Main user journeys

1. Start a recording manually or enter a detected meeting; see an understandable recording state and stop control.
2. Review transcript and speaker attribution, correct errors, and see processing progress.
3. Ask the assistant a question spanning one or many meetings; inspect its evidence and uncertainty.
4. Browse a maintained notebook or follow a topic/section link back to sources.
5. During a meeting, receive a provisional insight or action suggestion that changes when the discussion changes.
6. Select permitted local/API processing and manage retained data, model downloads and the recording library.

These journeys define intent. Detailed screen flows, permissions, notifications, failure UX and acceptance cases still need design.

## Current scope

Personal use, one machine initially, Windows or Linux acceptable. Flutter/Dart app-owned logic with native integrations where needed. Genkit core provides the model/tool runtime; Drift provides local structured storage. Models may run on the same machine or through selected APIs according to processing policy. A local model is not a remote model behind a localhost proxy.

One tested local embedding model is the initial default. Chat-model changes do not automatically change embeddings. Embedding-model changes are explicit library migrations with a warning and protected original data.

Memory remains independently implementable and evaluable before microphone capture or a complete UI. The first checkpoint can therefore import synthetic timestamped transcripts and exercise the real memory services through a Dart runner.

## Future capabilities and unresolved scope

Slack/Notion and calendar/reminder integrations are future capabilities. Suggestions do not constitute executed actions. Exact authorization and integration contracts remain open. Team permissions, cloud-hosted archives, multi-device synchronization, commercialization and release channels are deferred.

This documentation does not settle the first OS, capture mechanism, ASR/diarization models, local inference runtime, first chat/embedding models, hardware floor, encryption/backup defaults, or complete chat UX. See the [roadmap](../roadmap.md).
