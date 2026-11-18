# App-managed multilingual E5

Linux x64 CPU inference for AGP. The app explicitly provisions a versioned
bundle in its own model directory. Opening a bundle verifies the installed files
and starts a persistent Dart isolate that owns the tokenizer and ONNX session.
Encoding has no network path or build-hook dependency.

## Install and open

From this package, use `dart run tool/install.dart <app-model-dir>` to download
and install. To import a cached copy, pass the cache directory as the second
argument. Name the cached files `model.onnx`, `tokenizer.json`, `config.json`,
`tokenizer_config.json`, `libtokenizers_ffi.so`, and `onnxruntime.whl`.
The `model.onnx` cache file must be the quantized export listed below.
For an application, call `LinuxX64E5Bundle.install(appModelDirectory)` or
`installFromDirectory` explicitly. Offline open receives the same root.

The pinned download totals 157,110,693 bytes. Each file is checked for exact
length and SHA-256. The runtime wheel is verified before extracting its one
pinned library by exact entry name. No Python environment is needed to install
or run it. The installer verifies the complete staging directory before
publishing it with an atomic rename. Failed or empty installations are surfaced
to the caller. Keep the version directory under exclusive app control and
immutable while the runtime is open. Verification is point-in-time.

- The model and tokenizer are from the pinned publisher revision. The model is
  `onnx/model_qint8_avx512_vnni.onnx`. Its file hash comes from the Hugging Face
  LFS pointer. [Model revision](https://huggingface.co/intfloat/multilingual-e5-small/tree/614241f622f53c4eeff9890bdc4f31cfecc418b3/onnx)
- The pinned Linux x64 ONNX Runtime 1.24.4 CPU library is the standalone C
  library in the Microsoft wheel. Its digest is pinned from the verified
  wheel's RECORD. The host provides standard glibc, libstdc++ and libgcc runtime
  dependencies. [Wheel metadata](https://pypi.org/project/onnxruntime/1.24.4/#files)
- The tokenizer library hash matches the rebuilt v0.5.0 release asset and the
  Linux x64 hash in the published `hf_tokenizers` 1.2.3 source. The release uses
  the length-aware UTF-8 C ABI and Hugging Face Tokenizers 0.20.4. AGP loads the
  verified binary directly. [Tokenizer release](https://github.com/Yusufihsangorgel/tokenizers/releases/tag/v0.5.0)
  [Pinned binding source](https://pub.dev/packages/hf_tokenizers/versions/1.2.3)

The original binding-resolution audit in `audit/` documents the older hooks,
including a tokenizer hook that downloaded an unpinned binary and fell back to
an unlocked Cargo build. The packages audited there are outside the executable
dependency graph. The ONNX C API bindings use the stable initial table entries
and check for the pinned runtime version and API 24 before using them.

## Encoding

`openNativeE5(appModelDirectory)` returns an exclusively owned
`E5EncodingQueue`. Pass query or passage mode to `encode` and call `dispose`
when done. The worker validates the actual session signature before serving
requests. It uses the CPU execution provider, sequential execution, extended
graph optimization and one intra-op thread.

The tokenizer adds special tokens to the complete `query: ` or `passage: `
text. Inputs are unpadded and limited to 512 total tokens. Preparation can
return a count beyond 512 so the chunk planner can shorten a candidate.
Prepared encoding retokenizes the exact formatted text, checks the expected
count and rejects overlength before inference. The model returns a 384-wide
hidden state. Masked mean pooling and L2 normalization produce a unit vector.
The queue bounds admission, drains native work before disposal, and supports
cooperative cancellation. A native call already in flight runs to completion.

The sibling `agp_memory_embeddings` package bridges this queue to
`agp_memory.ChunkEmbeddingEncoder`. Its v2 profile binds the entire manifest,
the exact prefixes and prepared-input format. Use a new embedding generation
for this profile.

## Validation

```sh
dart pub get --offline --enforce-lockfile
dart analyze --fatal-infos
dart test
dart run tool/native_probe.dart <app-model-dir> > /tmp/e5-probe.json
python3 tool/native_reference.py /tmp/e5-probe.json
```

The Python comparison uses Tokenizers 0.20.4, ONNX Runtime 1.24.4 and NumPy as
independent test interfaces. The probe covers both prefixes, literal special
tokens, multilingual Unicode, embedded NUL and exact 512/513-token boundaries.
The reference runs the same quantized graph on CPU. See [offline verification](verification.md)
for the measured Linux x64 results, cache reconstruction, and bridge test setup.
