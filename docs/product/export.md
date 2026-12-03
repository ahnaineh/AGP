# Reports and export

## Assistant reports

When someone asks for a report, a document or a downloadable file, the assistant can call `create_report`. It supplies a title of at most 120 characters, an optional summary and up to 30 sections with at most 200 blocks total. Blocks hold plain paragraphs, bullets, tables or quotes. The app verifies citation handles against evidence shown to the assistant and labels claims with unverified citations. The app renders the report from that structured content.

Completed reports belong to the chat thread and survive restart. Chat deletion removes the corresponding reports, and workspace reset can clear saved reports. The report card shows the title, section and source counts and local creation time. It offers PDF for sharing or printing, Word for editing and Markdown as a portable document. Preview opens a read-only view in the workspace pane. The native save dialog suggests the report title and local date as the filename.

Reports list numbered sources with the meeting title, local date, speaker and quoted evidence when available. PDF and Word support right-to-left Arabic and mixed Arabic and Latin text. Exported text cannot load remote images or run active content.

## Existing content

| Content | Export | Purpose |
| --- | --- | --- |
| Meeting notes, including the account, decisions, action items and Heads Up | PDF, Word, or Copy as Markdown | Share and print the PDF, edit in Word, or paste Markdown into a note app. |
| Transcript with speaker labels and local offsets | PDF, Word, or TXT | Read or edit the document, or feed the text into another tool. |
| Retained recording | WAV | Save retained audio. The action is disabled when retention has deleted the recording. |
| Chat conversation with citations | PDF or Word | Share a conversation or edit a copy while preserving its sources. |
| Mermaid diagram | PNG or SVG | Share the diagram as an image or retain a scalable vector copy. |
| Visual HTML canvas | PNG from the sandboxed preview | Share the visible result as an image. |

Existing content actions belong in the relevant overflow menus in the meeting view, transcript view, conversation header, and visual card. The assistant creates reports that span multiple meetings.

HTML export is excluded for safety. Databases, embeddings, integration tokens and settings are excluded for privacy. Full backup is a separate feature.
