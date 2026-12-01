# agp_local_embeddings

Verifies and opens the pinned multilingual E5 small model for local CPU inference on Linux and Windows x64. `DesktopX64E5Bundle` describes and provisions the artifacts. `openNativeE5` opens an installed bundle in an `E5EncodingQueue`. `E5Mode` selects the query or passage input format.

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
