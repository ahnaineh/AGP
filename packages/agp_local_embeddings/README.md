# agp_local_embeddings

Verifies and opens the pinned multilingual E5 small model for local CPU inference on Linux and Windows x64. `DesktopX64E5Bundle` describes and provisions the artifacts. `openNativeE5` opens an installed bundle in an `E5EncodingQueue`. `E5Mode` selects the query or passage input format.

`EmbeddingModels` lists the supported model profiles: the bundled `multilingual-e5-small`, plus `multilingual-e5-base` and `bge-m3` to download. Each profile pins every file to a Hugging Face commit, a SHA-256 and a byte length, and records dimensions, token limit, prefixes, pooling (mean or CLS) and normalisation. `EmbeddingModelStore` downloads a profile into a `.partial` stage, resumes `.part` files with HTTP ranges, rejects any hash mismatch, and renames the stage into place only after every file and its metadata verify. Downloaded profiles reuse the bundle's ONNX Runtime and tokenizer libraries: `openNativeE5(root, profile: …, profileDirectory: …)`.

```dart
import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';

Future<void> main(List<String> args) async {
  final encoder = await openNativeE5(Directory(args.single));
  try {
    final vector = await encoder.encode('release schedule', E5Mode.query);
    print(vector.length);
  } finally {
    await encoder.dispose();
  }
}
```

Pass the app model directory containing the versioned bundle. From this directory, run `dart pub get --enforce-lockfile` and `dart test`. With an installed bundle, run `dart run tool/native_probe.dart /path/to/app-model-dir` to exercise native inference. [Offline verification](verification.md).
