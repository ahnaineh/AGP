# Reports and export

## Assistant reports

When someone asks for a report, a document or a downloadable file, the assistant can call `create_report`. It supplies a title of at most 120 characters, an optional summary and up to 30 sections with at most 200 blocks total. Blocks hold plain paragraphs, bullets, tables or quotes. The app verifies citation handles against evidence shown to the assistant and labels claims with unverified citations. The app renders the report from that structured content.

Completed reports belong to the chat thread and survive restart. Chat deletion removes the corresponding reports, and workspace reset can clear saved reports. The report card shows the title, section and source counts and local creation time. It offers PDF for sharing or printing, Word for editing and Markdown as a portable document. Preview opens a read-only view in the workspace pane. The native save dialog suggests the report title and local date as the filename.

Reports and answers number verified sources by their first appearance in the text. Meeting citations list the title, local date, speaker and the passage sent to the model, shortened to about 500 characters. Answers can also cite verified personal memory. PDF and Word support right-to-left Arabic and mixed Arabic and Latin text. Exported text cannot load remote images or run active content.

## Existing content

| Content | Export | Purpose |
| --- | --- | --- |
| Meeting summary, decisions, action items and Heads Up | PDF or Word | Share and print the PDF or edit a copy in Word. |
| Transcript with speaker labels and offsets | Markdown | Paste into a note app or use the text in other tools. |
| Retained recording or individual clip | WAV | Export the whole meeting with concurrent routes mixed, or choose one retained clip. Whole-meeting exports over the WAV size limit split into numbered parts at segment boundaries. Gaps with no audio become silence, capped to two seconds for gaps longer than 60 seconds. Both actions are disabled when no audio is saved. |
| Individual assistant answer with citations | Markdown, PDF or Word | Take a cited answer into a note app, share it, or edit a copy. |
| Visual answer | PNG, plus SVG for standalone SVG visuals | Share the rendered result as an image or save a scalable declarative graphic. |

Use **Export** in the meeting header or **Export answer** beside the copy and bookmark actions. Visual cards have **Save as PNG** and, where applicable, **Save as SVG**. Downloads use the native save dialog, limit suggested filenames to 200 UTF-8 bytes, and confirm before replacing existing files. **Show in folder** is available after writing. The assistant creates reports that span multiple meetings.

HTML export is excluded for safety. Databases, embeddings, integration tokens and settings are excluded for privacy. Full backup is a separate feature.
