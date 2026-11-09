# Contract artifacts

These JSON Schema Draft 2020-12 artifacts define **version 0.1 proposed wire contracts**, not an implemented API. [Semantic requirements](../docs/07-contracts.md) remain normative where structural validation is insufficient.

- [Shared definitions](common.schema.json)
- [Search request](search-request.schema.json) and [search response](search-response.schema.json)
- [Update request](update-request.schema.json) and [update response](update-response.schema.json)
- [Source ingestion](source-ingest.schema.json)
- [Examples](examples/)

Object schemas reject unexpected properties. Validators must resolve relative references locally and enable date-time format checking. Provider tool adapters may need a simplified schema, but the gateway always validates against the full contract and domain invariants.

Source and page IDs are opaque strings. The synthetic examples use readable IDs; production ID encoding is intentionally unspecified. Timestamps are ISO 8601 instants with offsets; display timezone is a separate host property. `recorded_from` is inclusive and `recorded_before` is exclusive. Revision numbers are positive. A null visibility marker means unknown/unavailable, not zero lag.

The model does not provide owner identity, policy authority, root budget, or credentials. Idempotency keys are attached/preserved by the host for updates. Evidence supplied by a model is verified against the trusted source store. JSON Schema cannot validate source existence, semantic support, chronology, scope authorization, or atomic commit behavior; domain tests must cover these.

No OpenAPI route, MCP server dependency, or HTTP transport is selected by these schemas. The engine can implement them in-process first.
