# agp_memory_embeddings

Connects the local E5 runtime to the memory index. `OnnxE5EmbeddingEncoder` implements `ChunkEmbeddingEncoder` from `agp_memory` and supplies a versioned profile, prepared document inputs, and query vectors.

```dart
import 'dart:io';

import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';

Future<void> main(List<String> args) async {
  final encoder = await OnnxE5EmbeddingEncoder.open(Directory(args.single));
  try {
    final input = await encoder.prepareDocument('The review moved to Friday.');
    final result = await encoder.encodePreparedDocument(input);
    print(result.vector.values.length);
  } finally {
    await encoder.dispose();
  }
}
```

Pass the app model directory containing the verified bundle for your platform. From this directory, run `dart pub get --enforce-lockfile` and `dart test`. See the [E5 runtime guide](../agp_local_embeddings/README.md) for the native probe.
