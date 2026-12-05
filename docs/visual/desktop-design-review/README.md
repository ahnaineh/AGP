# AGP desktop design review

AGP uses a command bar and dedicated work areas for questions, meetings, and settings. Select an earlier question from the left rail. Open a chart or transcript citation in the right inspector while the answer stays visible. The meeting library keeps the archive and the current transcript side by side, with speaker turns aligned to a time gutter.

![Native chart and open source inspector](workbench/chart-and-source.png)

| Workflow | Before on `e0df117` | Redesigned |
| --- | --- | --- |
| Answer timeline | [Before](before/answer-timeline.png) | [After](workbench/answer-timeline.png) |
| Meeting transcript | [Before](before/meeting-transcript.png) | [After](workbench/meeting-transcript.png) |
| Integrations | [Before](before/integrations.png) | [After](workbench/integrations.png) |

The screenshots use the 1280 × 720 Linux app with eight synthetic meetings and scripted answers. The screenshots are from a design review. The current [answer presentation guide](../../design/subsystems/chat/answer-presentations.md) describes the chart and timeline behavior.

## Design references

- Keep the answer in view while reading its source. [Otter conversation page](https://help.otter.ai/hc/en-us/articles/5093228433687-Conversation-Page-Overview)
- Keep browsing the archive close to the next question. [Granola desktop tour](https://docs.granola.ai/help-center/getting-started/granola-101)
- Give recording a dedicated control surface with an explicit start action. [Fathom desktop app](https://help.fathom.video/en/articles/449088)

## More desktop views

- [Recording overlay](workbench/recording-overlay.png)
- [Reopened heads-up review](workbench/heads-up-review.png)
- [Compact chat](workbench/compact-chat.png)
- [Dark theme](workbench/dark-chat.png)
