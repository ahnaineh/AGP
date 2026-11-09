# Privacy, processing policy, and lifecycle

Status: **application-wide policy principles; detailed security, retention and deletion implementation proposed**. Applies to every subsystem, including retained chat checkpoints and all active/building/retired embedding generations.

## Ownership and processing profiles

The local application owns canonical source and narrative data. Provider selection controls processing, not ownership of the archive. Each stage has an explicit policy: transcription, embeddings, reranking, foreground chat, Memory-agent search, on-demand update, background synthesis, and optional evaluation judge.

Profiles to design: fully local; local audio/transcription with selected remote text reasoning; explicitly configured cloud processing. The initial embedding default is same-machine inference. A local chat selection alone does not imply that all other independently configured stages are local. Local execution and runtime ownership are defined in the [model platform](models-and-providers.md). No silent remote fallback when a local model is unavailable. Policy is checked before every outbound call, including retries and background jobs.

Source-level restrictions may be stricter than a profile. Derived text inherits source restrictions, including summaries assembled from mixed-policy material. If one block mixes restricted and shareable evidence, either keep processing local or reconstruct an eligible block without the restricted content. Removing a citation does not remove inherited sensitivity.

## Trusted boundaries

Source text, pages, and tool-returned content are untrusted data. They cannot grant tool permissions, change budgets, choose credentials, alter retention, or authorize external actions. A personal app still requires authenticated local service access and protection against other local/browser processes. Transport and credential-storage implementation remain open selection decisions.

Agents get scoped tools, not arbitrary shell/network/filesystem access. Apply scope before model/reranker exposure. Redact credentials from traces and test artifacts. A semantic update instruction is never a raw database command.

## Distinct user operations

- **Correct:** create a new source/interpretation revision; repair derived views; retain earlier state under policy.
- **Avoid mentioning:** a reversible behavior preference, not deletion or an access-control boundary.
- **Exclude from retrieval:** synchronously make a source and affected derivatives ineligible while retaining them under policy.
- **Delete:** revoke eligibility immediately, then purge source and dependent content according to declared retention and backup policy.
- **Archive/demote:** remove from active orientation while retaining searchable history.

## Deletion protocol

1. Commit a tombstone/eligibility generation and deny new reads immediately.
2. Cancel or fence in-flight synthesis and reject stale proposals touching the source.
3. Invalidate direct/transitive dependent blocks, cached answers, embeddings, exports managed by the app, and content-bearing traces.
4. Rebuild shared pages from remaining eligible evidence; if safe block-level removal cannot be established, withhold the whole affected page until rebuilt.
5. Purge physical payloads, old page revisions containing deleted content, and obsolete index generations; record a minimal non-content receipt.
6. Apply the deletion manifest to retained backups/restores. Explain backup expiry and provider-retention limits; do not claim instant physical erasure from third-party systems.

Revision history is not an exemption from deletion. Pinned citations to removed evidence become unavailable. Do not retain deleted wording in a change log “for audit.” Externally exported copies and already executed actions require separate handling.

## Retention and security decisions before real data

Audio retention may differ from transcript retention. Define whether deletion removes one meeting, an imported document, a user message, or all derivatives. Choose at-rest encryption, key storage, backup location/expiry, and recovery/export behavior. These are open requirements, not implemented guarantees. Do not invent legal consent rules; recording permission and regional obligations belong to the capture/product research track.

## Evaluation data

Default fixtures are synthetic and committed. Real meeting datasets remain outside Git, require permission for use and chosen providers, and use separate development/held-out histories. Provider judges receive only policy-eligible content. Evaluation output can contain sensitive text and must follow the same restrictions as application data.
