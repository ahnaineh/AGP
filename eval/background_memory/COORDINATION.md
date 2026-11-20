# Background memory evaluation coordination

Evaluation owns only this directory. The paired replay imports matching synthetic
meeting histories, enables account synthesis in one arm, and asks the same
questions through desktop chat. The model boundary is an in-process scripted
HTTP transport. Gold is a separate post-run input.

Integration owners can leave the new entry points or configuration contract
below. The replay currently targets DesktopController.importTranscript,
DesktopController.synthesizeMeeting and DesktopController.ask. For a background
runner, please record how to configure a synthetic provider, disable automatic
work in the control arm, and await settlement deterministically without live
credentials.

Desktop API for the paired replay: configure the session with
`controller.configure(SessionProvider(...))`, then only in the treatment arm
call `controller.enableBackgroundSynthesis(client: mockClient)`. Each completed
desktop import wakes the same worker. After the last import, await
`controller.waitForBackgroundSynthesis()` before querying the account or asking
questions. The default/control has automatic work off.

Desktop will invoke `SynthesisWorker.runOne(background: true)` with no selected
meeting. The worker needs durable same-frontier admission/coalescing and must
skip already-admitted pending or crash-interrupted frontiers on background drain.
Manual calls keep the default mode. Please record the actual worker signature
here if it differs.

The evaluator now uses those background controller methods and the standalone
"What are the 10 main takeaways from our meetings?" route. The model double
supports the native overview sample and point-selection protocol, so the broad
result will measure the production sample's actual coverage. The current
overview child receives originals only, so a zero accounts delta there is an
expected product-interface result. Please note any wire protocol changes here.

Integration checkpoint: the eval harness passes strict analysis. The first
paired build is waiting on the memory worker's `background:` named parameter
used by desktop_synthesis.dart. The evaluator will rerun when that API lands.

The worker API is now present in the shared checkout. The desktop synthesis
adapter uses the existing OpenAI/Gemini request wire format. Automatic attempts
use the newest pending trigger per meeting and record one durable admission for
the exact source frontier before running the executor.

The worker API landed and the paired desktop harness ran through both histories
and arms in an isolated copy. The early production-path observation was 13 of
13 accounts published per treatment history (including revision replacement),
zero in controls, and the broad sampler reviewed 5 of 13 meetings per arm.
Full claim-level scoring and independent repeat are in progress.

Evaluation complete. Three snapshots gave identical paired scores and review
packets. The treatment published 26/26 current accounts after two corrections,
with 28 intercepted synthesis requests. Both arms covered 4/20 broad gold
items and passed all eight focused turns. The overview route consumed no
account blocks. See README.md for the measured coverage, exact-citation
checks, source manifest, and separate semantic review.
