# Transcription and speaker attribution

Status: **transcription required; diarization desired; provider/model and detailed contracts open**.

Turn recordings or live audio into timestamped, revisioned transcript segments. Preserve the distinction between interim ASR hypotheses, finalized text, user corrections and later speaker-mapping updates. The source service supplies stable IDs/revisions to memory, chat and insights; downstream synthesis must not mistake revised wording for a real change of meeting agreement.

Diarization identifies speaker tracks; naming a person requires separate evidence or user confirmation. Keep an unknown-speaker state. Online platform identity, a diarization label and a confirmed person are different concepts.

Provider policy applies to audio and derived text. Same-machine inference is a supported direction, with selected API processing optional. No ASR, diarization, alignment model or inference runtime has been selected. This stage need not use the same model or adapter protocol as chat or embeddings.

Research must resolve streaming versus batch operation, languages/code-switching, overlapping speech, diarization accuracy, timestamps, correction UX, resource use and model distribution. Evaluate transcription quality separately from memory retrieval so upstream errors are not misdiagnosed as memory failures.

Proposed future evidence includes timestamp accuracy, word/name errors, speaker attribution errors, revised-segment propagation and local/API policy enforcement. Thresholds and test sets remain open. See [source entities](../memory/data-model.md), [providers](../../platform/models-and-providers.md) and [evaluation](../../evaluation.md).
