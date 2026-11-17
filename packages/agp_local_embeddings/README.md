# AGP local embedding preparation core

Status: **native binding integration blocked; no `OnnxE5EmbeddingEncoder`, model
inference, persistent native isolate, or native parity claim**. This package is
the useful fallback checkpoint: offline artifact validation, E5 encoding rules,
pooling, and bounded serial admission/lifecycle logic tested with scripted
transports. It cannot produce embeddings without a separately implemented
transport. No model weights or native libraries are included or downloaded.

Only this new package is changed. `agp_memory.EmbeddingEncoder`, agent, chat and
media remain untouched. There is deliberately no dependency on `agp_memory`:
importing its database dependency would bring unrelated native hooks into these
core tests. A future adapter must implement the existing interface, returning
`ProfileVector` with the exact `EmbeddingProfile.id`. Chunk/profile integration
is deferred; these vectors must not be installed in an existing generation.

## Binding audit and precise blocker

The primary-source audit is recorded in [source-pins.json](audit/source-pins.json).
Each pub source archive was downloaded and independently SHA-256 checked against
pub's metadata. Source downloads do not verify release binaries or inference.

Exact `onnxruntime_core 0.1.0+onnxruntime-1.29.0`,
`onnxruntime_binaries 1.29.0+1`, and `hf_tokenizers 1.2.0` **resolve cleanly** on
Dart 3.13.5 without overrides. The resolver selects `code_assets 1.2.1`,
`hooks 2.2.0`, and `onnxruntime_hook 0.1.0+1`. See the frozen, non-executable
[resolution input](audit/binding-resolution.pubspec) and
[resolution lock](audit/binding-resolution.lock). Only `dart pub get` was used
in a temporary audit directory; no run, test, compile, or hook was invoked there.
These packages are **not dependencies of this package**.

`hf_tokenizers 1.2.2` fails resolution: it requires `code_assets ^2.0.0` while
`onnxruntime_binaries 1.29.0+1` requires `>=1.0.0 <2.0.0`. Downgrading to 1.2.0
solves that conflict but does not solve native provisioning:

- In the pinned tokenizer archive, `hook/build.dart` always first downloads from
  the mutable `v0.5.0` GitHub release, with no binary checksum. It then falls back
  to `cargo build --release` without `--locked` or `--offline`. A Cargo.lock is
  included, but the command does not enforce it. There is no hook option for an
  independently verified installed library. Dart FFI binds the native asset
  `package:hf_tokenizers/src/bindings.dart`; the public API has no dynamic-library
  injection. Its Rust loader accepts serialized tokenizer configuration, so
  truncation/padding must be rejected before loading.
- `onnxruntime_core/lib/src/ffi/runtime.dart` binds `OrtGetApiBase` through
  `package:onnxruntime_binaries/onnxruntime`. The resolved ONNX hook's
  `lib/src/install.dart` supports an explicit `local_build` directory. Its
  download `_verify` accepts unavailable or empty sidecar checksums, so the
  default download path is not suitable. `local_build` requires separate host
  verification of the runtime and its native dependencies.

Those findings come from the exact archived sources, not assumptions about
package names. See [ONNX source repository](https://github.com/dariyooo/onnxruntime-dart)
and [tokenizer source repository](https://github.com/Yusufihsangorgel/tokenizers);
the pub archive hashes, rather than changing repository branches, pin this audit.

A safe production integration therefore needs an audited source fork/vendor hook
for tokenizer provisioning, or an upstream supported installed-library option,
plus independently approved binary hashes and build provenance. A solver-success
claim alone cannot supply this. This task does not introduce a custom FFI ABI,
patch pub caches, use dependency overrides, or execute the unsafe hooks.

## Encoding contract implemented here

The [pinned model metadata](https://huggingface.co/intfloat/multilingual-e5-small/tree/614241f622f53c4eeff9890bdc4f31cfecc418b3)
describes a BertModel with a 384-wide hidden state, but its tokenizer is
XLMRoberta Unigram. The tokenizer has `<s>` id 0, `<pad>` id 1 and `</s>` id 2;
model config pad id 0 must not be used as tokenizer padding. The pinned JSON
has no truncation/padding and a single-input `<s> A </s>` template.

The [model card](https://huggingface.co/intfloat/multilingual-e5-small/blob/614241f622f53c4eeff9890bdc4f31cfecc418b3/README.md)
provides the prefix and pooling reference. This core:

- Prepends exactly `query: ` or `passage: ` without trimming, normalization, or
  stripping user-supplied prefixes. Tokenization is an injected, unimplemented
  operation that must include special tokens and preserve Unicode/embedded NUL.
- Admits at most 512 tokens **including prefix and special tokens**. Rejects
  overlength sequences before run; never silently truncates. Uses one unpadded
  sequence, all-one attention mask and zero token type ids. No chunking here.
- Validates supplied session metadata: required `input_ids`/`attention_mask`,
  optional `token_type_ids`, int64 rank-2 inputs with batch 1 or dynamic and
  dynamic sequence length; `last_hidden_state` float32 rank-3 output with final
  width 384. Rejects other required inputs and fixed sequence lengths. This
  metadata must eventually come from actual ONNX session introspection; this
  checkpoint has only tested synthetic signatures and has not opened the ONNX.
- Validates returned tensor shape/data, applies attention-mask mean pooling,
  then L2 normalization. Rejects nonfinite values and zero vectors, including
  a mean that cancels to zero. Scaling avoids overflow for finite extremes.

Tokenizer offsets are UTF-8 byte ranges, **not Dart UTF-16 substring indices**.
This core neither exposes nor consumes offsets. Future chunking must explicitly
convert byte boundaries and verify them against the full prefixed encoding.

## Installed artifact contract

`E5BundleManifest` requires six distinct portable relative paths with trusted
SHA-256 hashes and exact lengths: standalone ONNX model, tokenizer JSON, model
config, tokenizer config, ONNX library, and tokenizer library. The immutable
manifest also identifies the model commit, runtime settings/build/target,
tokenizer build and quantization. Its digest incorporates all of these and the
encoding version. Runtime identity must include execution provider, precision,
thread/settings, platform and ABI whenever they affect reproducibility.

The host obtains expected hashes through independently reviewed provisioning;
computing a digest of an arbitrary installed file and trusting that same digest
is not approval. `verifyInstalled` streams hashes from local files, rejects
symlinked files/ancestors and path escapes, and validates model/tokenizer
metadata. Verification is point-in-time, not filesystem locking: provision a
read-only, immutable, versioned installation throughout native loading/use.
Native dependencies must also be pinned by the eventual platform provisioner.
External ONNX tensor files and arbitrary auxiliary native dependencies are not
supported by this six-file core manifest. A future adapter must inspect and
reject external model data or explicitly extend the approved manifest.

`audit/source-pins.json` is **not a ready-to-install bundle manifest**. It records
verified source/metadata hashes, plus the publisher LFS hash/length for the ONNX
as unverified metadata. Weights were not downloaded. No independent runtime or
tokenizer binary hashes are available from this task, so no real bundle has
been installed, verified, or approved.

## Admission, cancellation and disposal

`E5EncodingQueue.open` initializes one exclusively owned injected transport and
validates its reported signature. Initialization failure attempts cleanup once
and preserves the original error. A successful queue admits at most `maxPending`
requests (running plus queued), defaults to 32, and serializes tokenization/run.
Failures do not poison later work. A native transport must own its tokenizer and
session in one dedicated persistent isolate; **the queue itself is not an
isolate implementation**. Transport run results must be copied into Dart-owned
storage after per-call native tensors/options have been released.

Cancellation is a cooperative discard flag checked before tokenization, before
run, and after run. A cancelled queued job skips work when reached; active native
work drains before its result is discarded. The result Future settles after
that drain. No hard interruption, timeout, isolate kill, or native termination
is claimed. `dispose()` rejects new admissions, drains all admitted jobs, then
releases the transport once; repeated calls share the same Future and errors.
Callers can cancel unwanted admitted jobs before disposing. A hung native call
would also delay disposal; this checkpoint does not solve that native failure.

## Validation and next acceptance gates

Run from this package using Dart 3.13.5:

```sh
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test
```

Observed: analysis clean and **16 deterministic tests passed**. Tests cover exact
prefix preservation, special-token admission at 512/513, signed/ranged token ids,
mask pooling and unit norm, malformed/nonfinite/zero output, signature rejection,
queue saturation/order, cancellation before/during work, failure recovery,
initialization cleanup, disposal draining/idempotence/errors, artifact tampering,
missing/symlinked files, manifest identity and tokenizer metadata mismatch.
All model/native fixture bytes and transports are synthetic and inert. The
downloaded revision-pinned config/tokenizer JSON also passed metadata validation
in a separate source-only check; that did not execute tokenization or inference.
The executable package dependency graph contains no hook directories. No Flutter
app/DTD was running, so hot reload was unavailable; this is a pure Dart package.

Before a real encoder is ready:

1. Land the supported fail-closed installed-library provisioning path; approve
   binary/toolchain/Cargo hashes and licenses for each target. No fallback build
   or runtime network. Keep package and native-asset ABI pins explicit.
2. Provision an approved complete bundle and verify its independent hashes;
   open the actual standalone ONNX and validate its observed signature.
3. Implement a persistent worker transport and the unchanged `EmbeddingEncoder`
   bridge, binding profile identity to all artifacts and settings. Release every
   native handle on initialization, run and disposal failures.
4. Compare exact token ids and UTF-8 offsets against pinned Hugging Face Rust/
   Transformers reference cases: English, Arabic, mixed scripts, emoji,
   combining marks, NUL, whitespace, literal special tokens, both prefixes and
   exact 512/513 boundaries. Prove there is no tokenizer truncation.
5. Compare actual ONNX hidden states and pooled normalized vectors against the
   pinned reference, including optional token_type_ids, padding id 1/masks,
   declared tolerances, cancellation drain, repeated lifecycle/resource checks,
   and responsiveness on the intended desktop. Then evaluate retrieval quality
   and integrate the later chunk profile; synthetic tests do not establish any
   of these acceptance results.
