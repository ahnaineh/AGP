# Live meeting heads-up

Enable **Live heads-up** in **Record a meeting**. An authorized Heads-up model and live diarized transcription are required. The capture screen names the model that receives finalized attributed turns. The workspace saves the opt-in. Changing the selected connection during a recording stops checks for that recording.

The capture overlay adds a count for actionable items and disagreements. A proposal stays quiet until supported by later evidence. Open the count to see the latest account, the exact final transcript quotes it used, and earlier versions. A correction updates the same item. A disagreement keeps both accounts. An edit protects the user's title from later model updates. Dismiss and restore are local to the item. After stopping or reopening AGP, use **Meetings → Meeting heads-up** to revisit saved items.

## Integration

- **Capture.** `DesktopSpeechRun.onFinalizedTurns` emits attributed provider-final spans with meeting, track, epoch, connection, speaker and capture clock. Interim output and unattributed or overlapping spans are outside this detector input. The overlay evidence is a snapshot of what AGP saw live. Archived transcription continues through the existing pipeline and may regroup the same words. The snapshot can still be reviewed if a live transcription fails to archive.
- **Model role.** Heads-up inherits the connected chat session by default. Assign a separate connection and model under **Settings → Advanced → Model overrides**. An assigned connection remains unavailable until authorized. The resolver preserves the active session identity and passes the configured OpenRouter upstream through to detection. Terra uses the Responses adapter with low reasoning when selected.
- **Calendar.** Open **Calendar draft** on an agreement, correction, or action. The draft prefills dates, times, and addresses supported by the exact cited speech. A correction uses its new evidence. Supply missing schedule details and verify attendee email addresses in the editable draft. The second review shows the destination account and invites. Only its **Create event** or **Create and invite** button authorizes the write. A later **Check event status** uses the original approved details and can recover an uncertain result without issuing another create request.

## Bounds and evidence

One request can be in flight with a three-second coalescing interval, up to 120 checks per recording. Each check consumes up to four new turns from a 24-turn buffer. Context includes up to eight recent turns and a bounded set of prior items with evidence. A request has a 16,000-byte body limit, 1,024 output tokens and a 12-second transport timeout. The detector accepts up to three updates per response, each with exact quotes from the supplied turns. Invalid output leaves the item state intact. Work beyond capacity is dropped and counted. Items and revisions are bounded per recording.

`heads-up-v1.sqlite` stores items, evidence, edits and dismissal state. It also stores check outcomes, accepted update counts and elapsed milliseconds from arrival of the oldest new turn in a check to validation and the SQLite write. That number includes local scheduling and provider time. It excludes audio capture, ASR time, the final commit wait and painting. Published metrics and item revisions commit together. User edit/dismiss/restore counts are separate outcome rows. Request journals hold provider accounting metadata. Exact quote validation establishes provenance and still leaves semantic classification for review.

[Recording overlay and reopened review](../../../desktop-design-review/README.md)
