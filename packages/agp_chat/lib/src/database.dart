import 'dart:math';

import 'package:drift/drift.dart';

/// Private Drift database using explicit SQL migrations. No memory tables.
final class ChatDatabase extends GeneratedDatabase {
  ChatDatabase(super.executor);
  static const applicationId = 0x41475043; // AGPC
  @override
  int get schemaVersion => 5;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => transaction(() async {
      final existingId = (await customSelect(
        'PRAGMA application_id',
      ).getSingle()).read<int>('application_id');
      if (existingId != 0) throw StateError('Expected an unclaimed database');
      final tables = await customSelect(
        "SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
      ).get();
      if (tables.isNotEmpty) {
        throw StateError('Expected an empty chat database');
      }
      for (final sql in _schema) {
        await customStatement(sql);
      }
      await _addContextSchema();
      await _addCompactionSchema();
      await _addContextPrivacy();
      await _addReports();
      final random = Random.secure();
      final storeId = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await customStatement("INSERT INTO writer VALUES (1,0,'',?)", [storeId]);
      await customStatement('PRAGMA application_id = $applicationId');
    }),
    onUpgrade: (_, from, to) async {
      // A foreign file is reported as such, not as an old AGP version.
      await _checkIdentity();
      if (from == 4 && to == 5) {
        await transaction(_addReports);
        return;
      }
      throw StateError('No chat schema migration exists from $from to $to');
    },
    beforeOpen: (_) async {
      await _checkIdentity();
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
      await customStatement('PRAGMA synchronous = FULL');
      await customStatement('PRAGMA secure_delete = ON');
    },
  );

  Future<void> _checkIdentity() async {
    final id = await customSelect('PRAGMA application_id').getSingle();
    if (id.read<int>('application_id') != applicationId) {
      throw StateError('This is not an AGP chat database');
    }
  }

  Future<void> _addReports() => customStatement('''
CREATE TABLE chat_reports (
  run_id TEXT PRIMARY KEY REFERENCES runs(id),
  payload TEXT NOT NULL
)
''');

  Future<void> _addContextPrivacy() => customStatement(
    'ALTER TABLE runs ADD COLUMN withhold_context INTEGER NOT NULL DEFAULT 0 CHECK(withhold_context IN (0,1))',
  );

  Future<void> _addCompactionSchema() async {
    await customStatement('''
CREATE TABLE chat_continuations (
  branch_id TEXT PRIMARY KEY REFERENCES branches(id),
  through_sequence INTEGER NOT NULL,
  summary TEXT NOT NULL,
  references_json TEXT NOT NULL
)
''');
    await customStatement("""
CREATE UNIQUE INDEX meeting_event_id ON events(branch_id, json_extract(payload,'\$.eventId'))
WHERE type='meetingActivity'
""");
    await customStatement(
      "CREATE INDEX meeting_event_sequence ON events(branch_id, sequence) WHERE type='meetingActivity'",
    );
  }

  Future<void> _addContextSchema() async {
    await customStatement(
      'ALTER TABLE runs ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0 CHECK(deleted IN (0,1))',
    );
    await customStatement(
      "CREATE INDEX events_branch_submissions ON events(branch_id, sequence) WHERE type='userSubmitted'",
    );
    await customStatement(
      "CREATE INDEX events_run_type_sequence ON events(branch_id, json_extract(payload,'\$.runId'), type, sequence)",
    );
  }
}

const _schema = [
  '''CREATE TABLE writer (
    id INTEGER PRIMARY KEY CHECK(id=1), epoch INTEGER NOT NULL CHECK(epoch>=0),
    owner TEXT NOT NULL, store_id TEXT NOT NULL
  )''',
  '''CREATE TABLE conversations (
    id TEXT PRIMARY KEY, head_sequence INTEGER NOT NULL DEFAULT 0,
    version INTEGER NOT NULL DEFAULT 0
  )''',
  '''CREATE TABLE branches (
    id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL REFERENCES conversations(id),
    head_sequence INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 0
  )''',
  '''CREATE TABLE events (
    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
    conversation_id TEXT NOT NULL REFERENCES conversations(id),
    branch_id TEXT NOT NULL REFERENCES branches(id),
    owner_epoch INTEGER NOT NULL, payload_version INTEGER NOT NULL,
    type TEXT NOT NULL, payload TEXT NOT NULL
  )''',
  'CREATE INDEX events_branch_sequence ON events(branch_id, sequence)',
  '''CREATE TABLE runs (
    id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id),
    submission_id TEXT NOT NULL, request_text TEXT NOT NULL,
    status TEXT NOT NULL, cancel_requested INTEGER NOT NULL DEFAULT 0,
    owner_epoch INTEGER, UNIQUE(branch_id, submission_id)
  )''',
  '''CREATE UNIQUE INDEX one_active_run_per_branch ON runs(branch_id)
    WHERE status IN ('queued','running','cancelRequested')''',
  '''CREATE TABLE attempts (
    run_id TEXT NOT NULL REFERENCES runs(id), number INTEGER NOT NULL,
    owner_epoch INTEGER NOT NULL, status TEXT NOT NULL,
    PRIMARY KEY(run_id, number)
  )''',
  '''CREATE TABLE operations (
    id TEXT PRIMARY KEY, run_id TEXT NOT NULL REFERENCES runs(id),
    call_id TEXT NOT NULL, tool TEXT NOT NULL, input TEXT NOT NULL,
    dispatch_status TEXT, receipt_id TEXT UNIQUE, outcome TEXT, result TEXT,
    UNIQUE(run_id, call_id)
  )''',
];
