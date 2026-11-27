# AGP desktop design review

AGP uses a command bar and dedicated work areas for questions, meetings, and settings. Select an earlier question from the left rail. Open a chart or transcript citation in the right inspector while the answer stays visible. The meeting library keeps the archive and the current transcript side by side, with speaker turns aligned to a time gutter.

![Native chart and open source inspector](workbench/chart-and-source.png)

| Workflow | Before on `e0df117` | Redesigned |
| --- | --- | --- |
| Answer timeline | [Before](before/answer-timeline.png) | [After](workbench/answer-timeline.png) |
| Meeting transcript | [Before](before/meeting-transcript.png) | [After](workbench/meeting-transcript.png) |
| Integrations | [Before](before/integrations.png) | [After](workbench/integrations.png) |

The screenshots use the 1280 × 720 Linux app with eight synthetic meetings and scripted answers. The fixture archive can be recreated with `dart run tool/seed_desktop_design.dart /path/to/new-workspace` from `apps/agp`. Run the existing `tool/native_answer_presentation.dart` Linux target against that directory to reproduce the chart and timeline prompts.

## Design references

- Keep source investigation in view while reading the meeting. [Otter conversation page](https://help.otter.ai/hc/en-us/articles/5093228433687-Conversation-Page-Overview)
- Keep browsing the archive close to the next question. [Granola desktop tour](https://docs.granola.ai/help-center/getting-started/granola-101)
- Give recording a dedicated control surface with an explicit start action. [Fathom desktop app](https://help.fathom.video/en/articles/449088)

## Native capture and checks

- [Recording overlay](workbench/recording-overlay.png) and [reopened heads-up review](workbench/heads-up-review.png). The isolated PipeWire replay archived six transcript passages and issued six scripted detector requests. It exercised proposal, agreement, correction, conflict, editing, dismissal, and reopening.
- The first focused Flutter run passed 98 cases and skipped two opt-in cases. The four reported cases all passed in a focused rerun after the resize and evidence checks were updated.
- The native replay used X11, synthetic audio, and scripted model transports. Real provider accounts and Wayland compositor behavior remain outside this verification.
- [Compact chat](workbench/compact-chat.png). The native debug session hot reloaded a visible title change, restored the shipped title, resized to 680 × 700, and used the keyboard to switch views and focus the draft.
- The Linux amd64 package was built from the production entrypoint with the bundled local embedding model. The package checksum and library dependencies were checked, and the app was exercised after extraction.
- [Native dark theme](workbench/dark-chat.png). The extracted package followed the dark appearance preference in an isolated Linux desktop session.
- GitHub Actions reported an account billing or spending-limit issue before the Linux workflow started. [Hosted Linux job](https://github.com/ahnaineh/AGP/actions/runs/45845749296/job/139998831463)
