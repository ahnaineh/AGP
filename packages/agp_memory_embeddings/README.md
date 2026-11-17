# AGP E5 memory bridge

After an explicit `LinuxX64E5Bundle.install(appModelDirectory)` from
`agp_local_embeddings`, open `OnnxE5EmbeddingEncoder.open(appModelDirectory)`
with the same app-owned directory. Pass the encoder to `buildEmbeddingBatch`
and use `encodeQuery` for semantic retrieval under its v2 profile. Create and
activate a generation for this profile. Call `dispose` when the host releases
the encoder.

Preparation binds the complete prefixed document and actual token count to the
memory store's format and tokenizer identities. Inference retokenizes and checks
the count before acknowledging the prepared hash. The existing planner owns
document chunk boundaries. Queries use the E5 query prefix and fail explicitly
above model capacity. Bundle availability and runtime failures propagate to the
host.

The integration test requires an already provisioned model directory. It uses
system SQLite like the desktop app.

```sh
dart pub get --offline --enforce-lockfile
AGP_E5_TEST_INSTALL=<app-model-dir> dart test
```

See the [offline verification](../agp_local_embeddings/verification.md)
for the tested bundle, parity results, and dependency snapshot.
