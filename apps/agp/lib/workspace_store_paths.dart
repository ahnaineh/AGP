import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

final class UnsafeWorkspacePath implements Exception {
  const UnsafeWorkspacePath(this.message);

  factory UnsafeWorkspacePath.linked(String name) => UnsafeWorkspacePath(
    "$name is stored outside AGP's folder through a link. Remove the link and try again.",
  );

  final String message;
  @override
  String toString() => message;
}

void requireUnlinkedWorkspaceStores(
  Directory workspace,
  Iterable<String> names,
) {
  for (final name in names) {
    for (final path in [name, '$name-wal', '$name-shm', '$name-journal']) {
      if (FileSystemEntity.typeSync(
            p.join(workspace.path, path),
            followLinks: false,
          ) ==
          FileSystemEntityType.link) {
        throw UnsafeWorkspacePath.linked(path);
      }
    }
  }
}

T readWorkspaceStore<T>(
  Directory workspace,
  String name,
  T absent,
  T Function(Database db) read,
) {
  requireUnlinkedWorkspaceStores(workspace, [name]);
  final path = p.join(workspace.path, name);
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.file) {
    return absent;
  }
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return read(db);
  } finally {
    db.close();
  }
}

bool hasWorkspaceTable(Database db, String table) => db.select(
  "SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?",
  [table],
).isNotEmpty;

int countWorkspaceRows(
  Directory workspace,
  String file,
  String table, {
  String? where,
}) => readWorkspaceStore(workspace, file, 0, (db) {
  if (!hasWorkspaceTable(db, table)) return 0;
  return db
          .select(
            'SELECT count(*) AS n FROM $table${where == null ? '' : ' WHERE $where'}',
          )
          .single['n']
      as int;
});
