// SQLite DDL from the checked-in Drift schema snapshots. Keep each delta
// frozen so older databases can be identified before any migration runs.
const memorySchemas = <int, List<String>>{
  1: _v1,
  2: [..._v1, ..._v2],
  3: [..._v1, ..._v2, ..._v3],
  4: [..._v1, ..._v2, ..._v3, ..._v4],
  5: [..._v1, ..._v2, ..._v3, ..._v4, ..._v5],
  6: [..._v1, ..._v2, ..._v3, ..._v4, ..._v5, ..._v6],
  7: [..._v1, ..._v2, ..._v3, ..._v4, ..._v5, ..._v6, ..._v7],
};

const _v1 = [
  r'''CREATE TABLE IF NOT EXISTS "store_meta" ("id" INTEGER NOT NULL PRIMARY KEY CHECK (id = 1), "sequence" INTEGER NOT NULL DEFAULT 0 CHECK (sequence >= 0), "policy_version" INTEGER NOT NULL DEFAULT 1 CHECK (policy_version > 0));''',
  r'''CREATE TABLE IF NOT EXISTS "meeting_records" ("id" TEXT NOT NULL PRIMARY KEY, "payload" TEXT NOT NULL);''',
  r'''CREATE TABLE IF NOT EXISTS "source_heads" ("id" TEXT NOT NULL PRIMARY KEY, "kind" TEXT NOT NULL, "meeting_id" TEXT REFERENCES meeting_records(id), "revision" INTEGER NOT NULL CHECK (revision > 0), "generation" INTEGER NOT NULL CHECK (generation > 0), "state" TEXT NOT NULL CHECK (state IN ('active', 'excluded', 'deleted')));''',
  r'''CREATE TABLE IF NOT EXISTS "source_versions" ("source_id" TEXT NOT NULL REFERENCES source_heads(id), "revision" INTEGER NOT NULL CHECK (revision > 0), "payload" TEXT NOT NULL, "payload_hash" TEXT NOT NULL, "content" TEXT NOT NULL, "recorded_at" INTEGER NOT NULL, "accepted_at" INTEGER NOT NULL, "commit_sequence" INTEGER NOT NULL, PRIMARY KEY(source_id, revision));''',
  r'''CREATE TABLE IF NOT EXISTS "page_heads" ("id" TEXT NOT NULL PRIMARY KEY, "revision" INTEGER NOT NULL CHECK (revision > 0), "parent_id" TEXT REFERENCES page_heads(id)DEFERRABLE INITIALLY DEFERRED);''',
  r'''CREATE TABLE IF NOT EXISTS "page_versions" ("page_id" TEXT NOT NULL REFERENCES page_heads(id), "revision" INTEGER NOT NULL CHECK (revision > 0), "payload" TEXT, "health" TEXT NOT NULL CHECK (health IN ('supported', 'stale', 'sourceRemoved')), "commit_sequence" INTEGER NOT NULL, PRIMARY KEY(page_id, revision));''',
  r'''CREATE TABLE IF NOT EXISTS "source_dependencies" ("page_id" TEXT NOT NULL, "page_revision" INTEGER NOT NULL, "source_id" TEXT NOT NULL REFERENCES source_heads(id), "source_revision" INTEGER NOT NULL, PRIMARY KEY(page_id, page_revision, source_id, source_revision), FOREIGN KEY(page_id, page_revision)REFERENCES page_versions(page_id, revision));''',
  r'''CREATE INDEX dependencies_by_source ON source_dependencies (source_id)''',
  r'''CREATE TABLE IF NOT EXISTS "operation_receipts" ("operation_id" TEXT NOT NULL PRIMARY KEY, "request_hash" TEXT NOT NULL, "receipt" TEXT NOT NULL);''',
  r'''CREATE TABLE IF NOT EXISTS "outbox_jobs" ("id" TEXT NOT NULL PRIMARY KEY, "kind" TEXT NOT NULL, "target_id" TEXT NOT NULL, "target_revision" INTEGER NOT NULL, "commit_sequence" INTEGER NOT NULL, "status" TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'leased', 'succeeded', 'cancelled')), "lease_token" INTEGER NOT NULL DEFAULT 0, "lease_until" INTEGER, "attempts" INTEGER NOT NULL DEFAULT 0);''',
  r'''CREATE INDEX jobs_by_status ON outbox_jobs (status, commit_sequence)''',
  r'''CREATE TABLE IF NOT EXISTS "lifecycle_events" ("operation_id" TEXT NOT NULL PRIMARY KEY, "source_id" TEXT NOT NULL REFERENCES source_heads(id), "generation" INTEGER NOT NULL, "state" TEXT NOT NULL, "commit_sequence" INTEGER NOT NULL);''',
];

const _v2 = [
  r'''CREATE TABLE IF NOT EXISTS "embedding_profiles" ("id" TEXT NOT NULL PRIMARY KEY, "payload" TEXT NOT NULL);''',
  r'''CREATE TABLE IF NOT EXISTS "embedding_generations" ("id" TEXT NOT NULL PRIMARY KEY, "profile_id" TEXT NOT NULL REFERENCES embedding_profiles(id), "frontier" INTEGER NOT NULL, "state" TEXT NOT NULL CHECK (state IN ('staging', 'active', 'retired', 'cancelled')));''',
  r'''CREATE TABLE IF NOT EXISTS "embedding_vectors" ("generation_id" TEXT NOT NULL REFERENCES embedding_generations(id), "source_id" TEXT NOT NULL REFERENCES source_heads(id), "source_revision" INTEGER NOT NULL, "input_hash" TEXT NOT NULL, "vector" TEXT NOT NULL, PRIMARY KEY(generation_id, source_id));''',
  r'''CREATE TABLE IF NOT EXISTS "embedding_active" ("id" INTEGER NOT NULL PRIMARY KEY CHECK (id = 1), "generation_id" TEXT NOT NULL REFERENCES embedding_generations(id));''',
  r'''CREATE INDEX embedding_vectors_by_source ON embedding_vectors (source_id)''',
];

const _v3 = [
  r'''CREATE TABLE IF NOT EXISTS "embedding_manifests" ("generation_id" TEXT NOT NULL REFERENCES embedding_generations(id), "source_id" TEXT NOT NULL REFERENCES source_heads(id), "source_revision" INTEGER NOT NULL, "content_hash" TEXT NOT NULL, "manifest_hash" TEXT NOT NULL, "chunk_count" INTEGER NOT NULL CHECK (chunk_count > 0), PRIMARY KEY(generation_id, source_id));''',
  r'''CREATE INDEX embedding_manifests_by_source ON embedding_manifests (source_id)''',
  r'''CREATE TABLE IF NOT EXISTS "embedding_chunks" ("generation_id" TEXT NOT NULL, "source_id" TEXT NOT NULL, "ordinal" INTEGER NOT NULL CHECK (ordinal >= 0), "start_utf16" INTEGER NOT NULL CHECK (start_utf16 >= 0), "end_utf16" INTEGER NOT NULL CHECK (end_utf16 >= start_utf16), "text_hash" TEXT NOT NULL, "prepared_hash" TEXT NOT NULL, "token_count" INTEGER NOT NULL CHECK (token_count > 0), "vector" TEXT, PRIMARY KEY(generation_id, source_id, ordinal), FOREIGN KEY(generation_id, source_id)REFERENCES embedding_manifests(generation_id, source_id)ON DELETE CASCADE);''',
];

const _v4 = [
  r'''CREATE TABLE IF NOT EXISTS "synthesis_state" ("job_id" TEXT NOT NULL PRIMARY KEY REFERENCES outbox_jobs(id), "outcome" TEXT NOT NULL, "reason" TEXT, "manifest" TEXT, "receipt" TEXT);''',
];

const _v5 = [
  r'''CREATE TABLE IF NOT EXISTS "synthesis_progress" ("job_id" TEXT NOT NULL PRIMARY KEY REFERENCES outbox_jobs(id), "meeting_id" TEXT NOT NULL UNIQUE, "plan_key" TEXT NOT NULL, "windows" TEXT NOT NULL, "results" TEXT NOT NULL, "stage_attempts" INTEGER NOT NULL DEFAULT 0, "proposal" TEXT);''',
];

const _v6 = [
  r"""CREATE TABLE IF NOT EXISTS "archive_identity" ("id" INTEGER NOT NULL PRIMARY KEY CHECK (id = 1), "identity" TEXT NOT NULL);""",
];

const _v7 = [
  r'''CREATE TABLE IF NOT EXISTS "synthesis_stage_admissions" ("frontier_key" TEXT NOT NULL, "stage" INTEGER NOT NULL, PRIMARY KEY(frontier_key, stage));''',
];
