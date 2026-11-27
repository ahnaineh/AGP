import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'memory_schemas.dart';

/// Runs before Drift can migrate or set user_version. Yari v1–7 stores
/// have application_id=0, so ownership requires their complete schema signature.
/// The desktop workspace lock must already be held. This opens existing files
/// read-only; rejection does not claim, migrate, or otherwise write the database.
void validateMemoryOwnership(File file) {
  if (!file.existsSync() || file.lengthSync() == 0) return;
  final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
  try {
    final id = db.select('PRAGMA application_id').single['application_id'];
    final version = db.select('PRAGMA user_version').single['user_version'];
    if (id != 0) throw StateError('Foreign memory database application ID');
    final actual = _signature(db);
    if (version == 0 && actual.isEmpty) return;
    final schema = memorySchemas[version];
    if (schema == null) throw StateError('Unsupported memory database schema');
    final expected = sqlite3.openInMemory();
    try {
      for (final sql in schema) {
        expected.execute(sql);
      }
      if (!mapEquals(actual, _signature(expected))) {
        throw StateError('This is not an Yari memory database');
      }
    } finally {
      expected.close();
    }
  } finally {
    db.close();
  }
}

Map<String, String> _signature(Database db) => {
  for (final row in db.select(
    "SELECT type,name,sql FROM sqlite_master WHERE name NOT GLOB 'sqlite_*'",
  ))
    '${row['type']}:${row['name']}': row['sql'] as String,
};
