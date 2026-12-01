# agp_media

Stores local WAV segments and their timeline metadata. `MediaLibrary` owns the SQLite catalog and reconciles files after interruption. `SegmentSpec` describes a capture segment, `SegmentWriter` writes its samples, and `MediaCatalog` reports recovered tracks and segments. Use one library owner and await operations in sequence.

```dart
import 'dart:io';

import 'package:agp_media/agp_media.dart';

Future<void> main(List<String> args) async {
  final library = await MediaLibrary.open(libraryRoot: Directory(args.single));
  try {
    final catalog = await library.reconcileCatalog();
    print(catalog.segments.length);
  } finally {
    await library.close();
  }
}
```

Pass the path to a managed media directory. From this directory, run `dart pub get --enforce-lockfile` and `dart test`. [Media verification](docs/verification.md).
