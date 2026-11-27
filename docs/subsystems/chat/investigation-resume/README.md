# Investigation resume verification

[Continue after reopening](continue-after-reopen.png) and [Restart after discarding saved progress](restart-after-discard.png) show the Desktop chat UI with a synthetic fixture.

| Run | Requests | Peak request bytes | Exact citations reopened |
| --- | ---: | ---: | ---: |
| Saved workspace, offline scripted baseline | 3 | 10,587 | 0 |
| Same workspace and script, patched | 5 | 30,115 | 3 |
| Direct Terra, separate long synthetic holdout | 5 | 23,942 | 3 |

The scripted baseline returned a clarification after the child exceeded the tool-result budget. The patched run delivered 12 packed search responses and handed the writer all 3 target spans. It completed in 1.03 seconds with scripted transport. The transcript excerpts remained on the local system. This measures evidence delivery and publication.

Direct Terra with low reasoning completed the synthetic holdout in 15.7 seconds. It distinguished the unassigned device, the checklist owner, and the pending deployment approval. This single live run measures model behavior on a synthetic case.

A separate synthetic process-kill proof reopened the interrupted turn with zero provider requests. Continue reused the saved search, reopened its exact citation, and completed in four scripted calls. Regression tests cover duplicate clicks, cancellation, revised sources, expired progress, legacy checkpoint lineage, and independently sent identical questions.

The Linux amd64 Debian package was built from runtime commit `b15dffc`. The package checksum, dependency resolution simulation, and isolated launch of the extracted package passed. GitHub Actions did not start its jobs because the account reported a billing or spending-limit block.
