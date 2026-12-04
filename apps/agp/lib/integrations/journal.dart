import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../workspace_resources.dart';
import '../workspace_store_paths.dart';
import 'extensions.dart';

class IntegrationJournal {
  IntegrationJournal(this.directory);
  final Directory directory;
  Database? _db;
  File get _file => File(p.join(directory.path, 'integrations-v1.sqlite3'));

  Database get _database {
    requireUnlinkedWorkspaceStores(directory, const [
      'integrations-v1.sqlite3',
    ]);
    if (_db case final db?) return db;
    final db = sqlite3.open(_file.path);
    WorkspaceResources.opened(_file.path);
    try {
      db.execute('PRAGMA busy_timeout = 3000');
      db.execute('PRAGMA synchronous = FULL');
      db.execute('''
        CREATE TABLE IF NOT EXISTS integration_action (
          operation_key TEXT PRIMARY KEY,
          fingerprint TEXT NOT NULL,
          remote_id TEXT,
          source_url TEXT
        )
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS integration_extension (
          id TEXT PRIMARY KEY,
          manifest TEXT NOT NULL,
          origin TEXT NOT NULL
        )
      ''');
    } catch (_) {
      db.close();
      WorkspaceResources.closed(_file.path);
      rethrow;
    }
    return _db = db;
  }

  bool claim(String key, String fingerprint) {
    _database.execute(
      'INSERT OR IGNORE INTO integration_action(operation_key, fingerprint) VALUES (?, ?)',
      [key, fingerprint],
    );
    return _database.updatedRows == 1;
  }

  bool hasClaim(String key) => _database.select(
    'SELECT 1 FROM integration_action WHERE operation_key = ?',
    [key],
  ).isNotEmpty;

  Row entry(String key) => _database.select(
    'SELECT fingerprint, remote_id, source_url FROM integration_action WHERE operation_key = ?',
    [key],
  ).single;

  void record(String key, String id, Uri? link) {
    _database.execute(
      'UPDATE integration_action SET remote_id = ?, source_url = ? WHERE operation_key = ?',
      [id, link?.toString(), key],
    );
  }

  List<IntegrationExtension> extensions() => [
    for (final row in _database.select(
      'SELECT manifest, origin FROM integration_extension ORDER BY id',
    ))
      IntegrationExtension.parse(
        utf8.encode(row['manifest'] as String),
        row['origin'] as String,
      ),
  ];

  int get extensionCount => countWorkspaceRows(
    directory,
    'integrations-v1.sqlite3',
    'integration_extension',
  );

  void install(IntegrationExtension extension) => _database.execute(
    'INSERT INTO integration_extension(id, manifest, origin) VALUES (?, ?, ?)',
    [extension.id, extension.manifest, extension.origin],
  );

  void remove(String id) =>
      _database.execute('DELETE FROM integration_extension WHERE id = ?', [id]);

  void close() {
    if (_db case final db?) {
      _db = null;
      db.close();
      WorkspaceResources.closed(_file.path);
    }
  }
}
