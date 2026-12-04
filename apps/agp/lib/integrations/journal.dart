import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../workspace_resources.dart';
import '../workspace_store_paths.dart';
import 'extensions.dart';
import 'models.dart';

/// A remembered account. The tokens live in the system keyring under [slot];
/// this store keeps only the slot ID and the account's stable principal.
typedef IntegrationAccount = ({String slot, String principal});

typedef StoredIntegrationGrant = ({
  IntegrationDestination destination,
  String? extensionId,
  String principal,
});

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
      db.execute('''
        CREATE TABLE IF NOT EXISTS integration_account (
          provider TEXT PRIMARY KEY,
          slot TEXT NOT NULL,
          principal TEXT NOT NULL
        )
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS integration_grant (
          operation TEXT NOT NULL,
          target TEXT NOT NULL,
          extension_id TEXT NOT NULL,
          principal TEXT NOT NULL,
          PRIMARY KEY (operation, target, extension_id)
        )
      ''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS integration_retired_slot (
          slot TEXT PRIMARY KEY
        )
      ''');
    } catch (_) {
      db.close();
      WorkspaceResources.closed(_file.path);
      rethrow;
    }
    return _db = db;
  }

  /// False until something is first saved, so a read-only check never
  /// creates the store.
  bool get exists => _db != null || _file.existsSync();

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

  IntegrationAccount? account(IntegrationProvider provider) {
    final row = _database.select(
      'SELECT slot, principal FROM integration_account WHERE provider = ?',
      [provider.name],
    ).firstOrNull;
    return row == null
        ? null
        : (slot: row['slot'] as String, principal: row['principal'] as String);
  }

  /// Replaces the account and retires its earlier keyring slot in one step.
  void saveAccount(IntegrationProvider provider, IntegrationAccount account) {
    final previous = this.account(provider);
    _database.execute('BEGIN IMMEDIATE');
    try {
      if (previous != null && previous.slot != account.slot) {
        _database.execute(
          'INSERT OR IGNORE INTO integration_retired_slot(slot) VALUES (?)',
          [previous.slot],
        );
      }
      _database.execute(
        'INSERT OR REPLACE INTO integration_account(provider, slot, principal) VALUES (?, ?, ?)',
        [provider.name, account.slot, account.principal],
      );
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Forgets the account and its grants. Its slot waits for keyring removal.
  void removeAccount(IntegrationProvider provider) {
    final previous = account(provider);
    _database.execute('BEGIN IMMEDIATE');
    try {
      if (previous != null) {
        _database.execute(
          'INSERT OR IGNORE INTO integration_retired_slot(slot) VALUES (?)',
          [previous.slot],
        );
      }
      _database.execute('DELETE FROM integration_account WHERE provider = ?', [
        provider.name,
      ]);
      removeGrants(provider);
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Records a keyring slot to remove, such as one whose write failed.
  void retireSlot(String slot) => _database.execute(
    'INSERT OR IGNORE INTO integration_retired_slot(slot) VALUES (?)',
    [slot],
  );

  List<String> get retiredSlots => [
    for (final row in _database.select(
      'SELECT slot FROM integration_retired_slot',
    ))
      row['slot'] as String,
  ];

  void forgetRetiredSlot(String slot) => _database.execute(
    'DELETE FROM integration_retired_slot WHERE slot = ?',
    [slot],
  );

  List<StoredIntegrationGrant> grants(IntegrationProvider provider) => [
    for (final row in _database.select(
      'SELECT operation, target, extension_id, principal FROM integration_grant '
      "ORDER BY extension_id <> '', rowid",
    ))
      if (IntegrationOperation.values
              .where((op) => op.name == row['operation'])
              .firstOrNull
          case final operation? when operation.provider == provider)
        (
          destination: (operation: operation, target: row['target'] as String),
          extensionId: switch (row['extension_id'] as String) {
            '' => null,
            final id => id,
          },
          principal: row['principal'] as String,
        ),
  ];

  void addGrant(
    IntegrationDestination destination,
    String? extensionId,
    String principal,
  ) => _database.execute(
    'INSERT OR REPLACE INTO integration_grant(operation, target, extension_id, principal) VALUES (?, ?, ?, ?)',
    [
      destination.operation.name,
      destination.target,
      extensionId ?? '',
      principal,
    ],
  );

  /// Without [extensionId], removes the workspace grant and every extension
  /// grant for the destination, as the in-memory revoke does.
  void removeGrant(IntegrationDestination destination, String? extensionId) =>
      _database.execute(
        'DELETE FROM integration_grant WHERE operation = ? AND target = ?'
        '${extensionId == null ? "" : " AND extension_id = ?"}',
        [destination.operation.name, destination.target, ?extensionId],
      );

  void removeGrants(IntegrationProvider provider) => _database.execute(
    'DELETE FROM integration_grant WHERE operation IN '
    '(${[for (final op in IntegrationOperation.values)
      if (op.provider == provider) "'${op.name}'"].join(", ")})',
  );

  void removeExtensionGrants(String id) => _database.execute(
    'DELETE FROM integration_grant WHERE extension_id = ?',
    [id],
  );

  /// Keyring slots a reset must remove, read without changing the store.
  static Set<String> credentialSlots(Directory directory) {
    final file = File(p.join(directory.path, 'integrations-v1.sqlite3'));
    if (!file.existsSync()) return const {};
    // An unreadable store lists no slots; the reset still deletes the file.
    try {
      return _readSlots(file);
    } on SqliteException {
      return const {};
    }
  }

  static Set<String> _readSlots(File file) {
    final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      final tables = {
        for (final row in db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          row['name'],
      };
      return {
        if (tables.contains('integration_account'))
          for (final row in db.select('SELECT slot FROM integration_account'))
            row['slot'] as String,
        if (tables.contains('integration_retired_slot'))
          for (final row in db.select(
            'SELECT slot FROM integration_retired_slot',
          ))
            row['slot'] as String,
      };
    } finally {
      db.close();
    }
  }

  void close() {
    if (_db case final db?) {
      _db = null;
      db.close();
      WorkspaceResources.closed(_file.path);
    }
  }
}
