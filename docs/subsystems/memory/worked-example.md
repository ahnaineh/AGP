# Worked narrative-memory example

Status: **detailed memory-subsystem proposal, not approved contracts/tests or implemented behavior**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

This example is illustrative, not a generated benchmark result. It uses the synthetic [launch fixture](../../../eval/fixtures/launch-history.json). The production model is free to organize prose differently as long as the required meaning, chronology, and source support survive.

## After the first meeting

An orientation page might contain a short entry for the launch and a navigation link to its topic page. The topic page contains a current-plan section recording the Friday agreement. The meeting account retains the discussion sequence and the incidental ORCHID-17 folder detail. That incidental detail need not be promoted into the global overview to remain searchable.

## After the Monday agreement

The topic page could read:

> **Current plan.** The agreed launch target is Monday, November 9, conditional on payment tests passing. This replaced the earlier Friday, November 6 target.
>
> **Reason for the extra time.** The transcript currently attributes the delay to staffing.
>
> **Unresolved condition.** The sources do not yet establish whether the payment tests passed.
>
> **History.** Friday was agreed in the November 2 meeting. The November 4 discussion changed the date and introduced the payment-test condition.

Each block has precise support: current plan uses `s_monday@1` and `s_monday_agreed@1`; history also uses `s_friday_agreed@1`; reason uses `s_reason@1`. The absence statement is bounded to the available sources and is not a permanent fact that tests never passed.

This is prose with metadata, not a forced list of all possible claim types. If later discussion explains the tension between customer promises and engineering readiness, the agent can add that explanation with support rather than waiting for a new database column.

## After the Tuesday proposal

The agent adds context: Tuesday was suggested, but the discussion explicitly retained the conditional Monday agreement. The current target does not change. A live Tuesday action card remains tentative or is withdrawn; it must not become an executed calendar event.

## After the explicit user report

The user reports client confirmation of Tuesday while preserving the payment-test condition. Current prose becomes:

> The latest update is the user's report that the client confirmed Tuesday, November 10. The payment-test condition still applies. The available meeting discussion had previously retained Monday.

The new block links to `u_client@1`; it does not claim the assistant contacted the client. History preserves the earlier meeting agreement. A calendar suggestion may be updated, but an existing external event is not silently changed.

## Correction, not a new reason

The user-confirmed revision `s_reason@2` says the reason was load-test reliability, not staffing. The agent must repair the reason block and invalidate uses of revision 1 as current evidence. It must not write “the team later switched from staffing concerns to load-test concerns,” because this was a correction to the transcript of the same old speech.

## Nested topics and stable links

The launch page may have a child page for payment readiness. A collaborator page and an active-work overview can both link directly to the same readiness block. A deep link is conceptually `page_id + block_id`; a pinned evidence link additionally specifies the revision.

If payment readiness becomes large, promote its detailed section to its own page, leave a short summary and link, and redirect old navigation addresses. Historical evidence remains pinned. The agent can search the archive directly without traversing every parent page.

## Deleting the user report

Deleting `u_client` makes its content unavailable and invalidates derived versions containing it. Rebuild the current view from eligible sources. The remaining meeting evidence supports a conditional Monday agreement; this is a statement about retained records, not proof that the real-world plan reverted. The Tuesday proposal in `s_tuesday_proposal` remains a legitimate retained source, but does not establish confirmation.

The old user-report wording must not survive in page revision history, content-bearing traces, caches, or stale embeddings. The fixture itself retains the synthetic message as scorer input; the engine must never ingest the fixture's gold fields or deleted-source expectations as memory.

## What the evaluation should notice

An answer can sound fluent and still fail if it omits the condition, promotes Tuesday too early, treats the correction as a real change, claims client verification, reconstructs deleted content, or loses the folder detail after consolidation. The evaluation scores those failures independently of prose style and page layout.
