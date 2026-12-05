# Application roadmap

The [Linux desktop app](../../apps/agp/README.md) brings capture, transcription, the local archive, and cited chat together. The [architecture](architecture.md) describes how these paths work today.

## Work to validate

- Grade open-ended meeting answers and citation coverage on independent histories. Measure retrieval separately. [Evaluation](../evaluation/README.md).
- Measure transcription quality, speaker attribution, and live behavior on target hardware and languages. [Transcription](subsystems/transcription/README.md).
- Validate cross-platform capture and runtime packaging. [Windows capture plan](subsystems/capture/windows-plan.md).
- Review synthesis quality and compute cost over long and corrected meetings. [Synthesis](subsystems/memory/synthesis.md).
- Validate real integration consent, destinations, and delivery. [Integrations](subsystems/integrations/desktop.md).
- Specify and test retention, encryption, backup, and restore. [Data policy](platform/data-policy.md).
