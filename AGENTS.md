# Writing pull requests

- Give the PR a short title that says what changed. Start the description with what the user can now do, or which bug they will stop seeing.
- Use plain English and short sentences. Aim for a description someone can scan in under a minute. Link detailed design notes, logs, and replay reports.
- Show the result. For a UI change, include a screenshot or short clip of the actual feature. For behavior or performance changes, show a small before/after example or table. A simple diagram helps when the flow itself changed.
- Give numbers context. Include the unit, sample size, and what was measured. Label live, scripted, and offline results. Compare runs under the same conditions and mention meaningful regressions.
- End with what you tested and what remains open. A passing retrieval test and a correct final answer are separate results.
- Before handoff, check all review threads on the current head. Verify each fix or explain why the finding no longer applies. Resolve the thread after verification.

A useful default is two sentences on the change, one visual or results table, then a short verification note and a link to the evidence.
