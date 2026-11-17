# Offline E5 verification

The Linux x64 CPU probe ran on an Intel Core i7-1260P with Linux 7.0.0,
glibc 2.43 and Dart 3.13.5. The cache import, native probe, Python reference
and tests ran in fresh network namespaces with only loopback. This run
downloaded zero bytes and preserved the existing artifact cache.

## Inference and parity

The installed manifest ID was
`69ee2ac3d13ccd761dde7a793098c6e7c3ea6b0a4ce0ce0369e2efad8bfc19d4`.
The runtime exposed three dynamic rank-2 int64 inputs (`input_ids`,
`attention_mask`, and `token_type_ids`) and a float32
`last_hidden_state` of shape `[batch, sequence, 384]`.

Hugging Face Tokenizers 0.20.4 matched all 22 token ID sequences. The
worker reported the same counts, ran the 17 in-range cases and rejected
all five overlength cases. Both prefixes were tested at 512 and 513 tokens.
The cases also covered whitespace, multilingual text, combining marks,
emoji, literal special tokens and embedded NUL.

All 17 Dart vectors were finite 384-dimensional unit vectors. Against
ONNX Runtime 1.24.4 and NumPy 2.3.5, maximum absolute coordinate error was
`1.068e-7` and minimum cosine was `0.999999999999948`. The reference uses
the same pinned quantized graph, float32 mean pooling across unpadded
tokens and L2 normalization. This establishes parity across the Dart FFI
and Python interfaces to that graph. Quality relative to the original
floating-point model and corpus-level retrieval quality remain unmeasured.

## Resources

The versioned installation contains 162,046,932 bytes (154.5 MiB).
The pinned artifacts used for import, including the compressed runtime
wheel, total 157,110,693 bytes.

One AOT process with a warm filesystem cache took 5.30 s to verify the
bundle and open its worker. It used the pinned CPU provider and one intra-op
thread. The timings include queueing, tokenization, inference and pooling
for serial requests after a warm-up encode.

| Query size | Samples | Median | p95 |
| --- | ---: | ---: | ---: |
| 11 tokens | 30 | 6.8 ms | 7.8 ms |
| 512 tokens | 15 | 426 ms | 536 ms |

| Process checkpoint | RSS |
| --- | ---: |
| Before open | 7.3 MiB |
| After worker open | 449.9 MiB |
| After workload | 497.6 MiB |
| After disposal | 323.4 MiB |
| After reopening, encoding and disposing again | 411.4 MiB |
| Peak through both sessions | 590.3 MiB |

The RSS checkpoints precede the probe's separate tokenizer for parity.
The full process took 24.58 s and GNU time reported a 590.3 MiB peak.
RSS includes the Dart VM, native allocations and resident mappings. The
post-disposal samples and two-session peak cannot distinguish allocator
retention from a leak. Sustained memory behavior, app-wide memory usage,
cold-disk startup, and performance on other hosts remain unmeasured.

## Reproduce without downloads

Use previously cached Dart dependencies, the pinned artifacts described in
the [README](README.md), and a local Python installation with NumPy. The
reference wheels in this cache support CPython 3.14 on Linux x64. Set
`DART` to the Dart SDK executable and run from this package.

```sh
DART=/absolute/path/to/dart-sdk/bin/dart
artifact_cache=/tmp/agp-e5-verify.hJkV5V
run_dir=$(mktemp -d)
mkdir "$run_dir/cache" "$run_dir/reference"

# Assemble the complete graph from the cached chunks with zero-padded offsets.
# The installer independently verifies the reconstructed graph and other files.
export LC_ALL=C
cat "$artifact_cache"/model_qint8_avx512_vnni.onnx.part-* > "$run_dir/cache/model.onnx"
printf '%s  %s\n' \
  dd476dd0c2514e9b9be83aeb3853fac0763e0bdf4a71645407587d77c48a2d88 \
  "$run_dir/cache/model.onnx" | sha256sum -c -
ln -s "$artifact_cache/verified-tokenizer.json" "$run_dir/cache/tokenizer.json"
ln -s "$artifact_cache/verified-libtokenizers_ffi.so" "$run_dir/cache/libtokenizers_ffi.so"
ln -s "$artifact_cache/verified-ort.whl" "$run_dir/cache/onnxruntime.whl"
ln -s "$artifact_cache/config.json" "$artifact_cache/tokenizer_config.json" "$run_dir/cache/"

(
  cd "$artifact_cache"
  sha256sum -c <<'SHA256'
14ed1f197fab812b695a5eaddb536c635e58a2fbbe50a517c78f082cc6ce9177  verified-ref-ort.whl
05c2bab579c1f31292b48bb79b6334b5346c1ec87dac81089e6098b8a20b2fd4  verified-ref-tk.whl
SHA256
)
unzip -q "$artifact_cache/verified-ref-ort.whl" -d "$run_dir/reference"
unzip -q "$artifact_cache/verified-ref-tk.whl" -d "$run_dir/reference"

unshare -Urn "$DART" pub get --offline --enforce-lockfile
unshare -Urn "$DART" test
unshare -Urn "$DART" run tool/install.dart "$run_dir/install" "$run_dir/cache"
unshare -Urn "$DART" compile exe tool/native_probe.dart -o "$run_dir/native-probe"
unshare -Urn /usr/bin/time -v -o "$run_dir/probe.time" \
  "$run_dir/native-probe" "$run_dir/install" > "$run_dir/probe.json"
unshare -Urn env PYTHONPATH="$run_dir/reference" \
  python3 tool/native_reference.py "$run_dir/probe.json"
```

## Memory bridge

The [bridge tests](../agp_memory_embeddings/test/native_integration_test.dart)
exercise prepared input validation, indexing and activation, SQLite vector
retrieval with source offsets, bounded queue admission, disposal while work
is admitted, and reopening under the same embedding profile.

From `agp_memory_embeddings` with the same `DART` and `run_dir`, run
`unshare -Urn env AGP_E5_TEST_INSTALL="$run_dir/install" "$DART" test`.
The test package uses system SQLite through its hook configuration. The
integration tests skip when the install variable is absent.

All 19 local package tests passed. Both bridge tests passed with system
SQLite 3.46.1 against an isolated `agp_memory` snapshot. The latest shared
run stopped at compilation because the in-progress synthesis changes
exposed `SynthesisProgress` from both `database.dart` and
`synthesis_windows.dart`. The full shared-workspace and desktop-app runs
remain unverified.

To reproduce the isolated bridge run, start from the integration workspace
root with the same `DART` and `run_dir`.

```sh
bridge_dir=$(mktemp -d)
mkdir "$bridge_dir/agp_memory" "$bridge_dir/agp_memory_embeddings"
git archive d7c465ea8f3522088bcb7ce85524698126503023:packages/agp_memory |
  tar -x -C "$bridge_dir/agp_memory"
ln -s "$PWD/packages/agp_local_embeddings" "$bridge_dir/agp_local_embeddings"
for path in lib test analysis_options.yaml pubspec.lock pubspec.yaml; do
  cp -a "packages/agp_memory_embeddings/$path" "$bridge_dir/agp_memory_embeddings/"
done
cd "$bridge_dir/agp_memory_embeddings"
unshare -Urn "$DART" pub get --offline --enforce-lockfile
unshare -Urn env AGP_E5_TEST_INSTALL="$run_dir/install" "$DART" test
```
