import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart' show words;
import 'package:sqlite3/sqlite3.dart';

enum PersonalMemoryStatus { current, replaced }

/// Something the user told the assistant about themselves.
class PersonalMemoryEntry {
  const PersonalMemoryEntry({
    required this.id,
    required this.statement,
    required this.recordedAt,
    required this.status,
    this.topic,
    this.replacedBy,
    this.sourceRunId,
    this.edited = false,
  });

  factory PersonalMemoryEntry._row(Row row) => PersonalMemoryEntry(
    id: row['id'] as int,
    statement: row['statement'] as String,
    topic: row['topic'] as String?,
    recordedAt: DateTime.parse(row['recorded_at'] as String),
    status: PersonalMemoryStatus.values.byName(row['status'] as String),
    replacedBy: row['replaced_by'] as int?,
    sourceRunId: row['source_run'] as String?,
    edited: row['edited'] == 1,
  );

  final int id;
  final String statement;

  /// The project or topic it applies to; null when it applies generally.
  final String? topic;
  final DateTime recordedAt;
  final PersonalMemoryStatus status;
  final int? replacedBy;

  /// The chat turn in which the user said it.
  final String? sourceRunId;
  final bool edited;

  bool get current => status == PersonalMemoryStatus.current;

  PersonalMemoryItem toItem() => PersonalMemoryItem(
    id: id,
    statement: statement,
    topic: topic,
    recordedAt: recordedAt,
    current: current,
  );
}

/// Local, private store of what the user told the assistant about
/// themselves. The assistant reads and writes it through tools; the user
/// reviews, edits and forgets entries in Settings.
class DesktopPersonalMemory {
  DesktopPersonalMemory.open(String path) : _db = sqlite3.open(path) {
    try {
      _db.execute('PRAGMA secure_delete = ON');
      _db.execute('PRAGMA foreign_keys = ON');
      final id = _db.select('PRAGMA application_id').single.values.single;
      final version =
          _db.select('PRAGMA user_version').single.values.single as int;
      final empty = _db.select('SELECT name FROM sqlite_schema').isEmpty;
      if (empty && id == 0 && version == 0) {
        _transaction(_create);
      } else if (id == _applicationId && version == 1) {
        _transaction(() {
          _createMutationReceipts();
          _db.execute(
            'INSERT INTO mutation_runs SELECT DISTINCT source_run FROM memories '
            'WHERE source_run IS NOT NULL',
          );
          _db.execute('PRAGMA user_version = $_version');
        });
      } else if (id != _applicationId || version != _version) {
        throw StateError('Unrecognized personal memory database.');
      }
    } catch (_) {
      _db.close();
      rethrow;
    }
  }

  static const _applicationId = 0x41475050, _version = 2;
  final Database _db;

  void _create() {
    _db.execute('''
      PRAGMA application_id = $_applicationId;
      PRAGMA user_version = $_version;
      CREATE TABLE IF NOT EXISTS revision (value INTEGER NOT NULL);
      INSERT INTO revision SELECT 0 WHERE NOT EXISTS (SELECT 1 FROM revision);
      CREATE TABLE memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        statement TEXT NOT NULL,
        topic TEXT,
        recorded_at TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('current', 'replaced')),
        replaced_by INTEGER,
        source_run TEXT,
        edited INTEGER NOT NULL DEFAULT 0
      );
    ''');
    _createMutationReceipts();
  }

  void _createMutationReceipts() => _db.execute(
    'CREATE TABLE mutation_runs (run_id TEXT PRIMARY KEY NOT NULL)',
  );

  bool hasWritesFromTurn(String runId) => _db.select(
    'SELECT 1 FROM mutation_runs WHERE run_id=?',
    [runId],
  ).isNotEmpty;

  void _recordWrite(String? runId) {
    if (runId != null) {
      _db.execute('INSERT OR IGNORE INTO mutation_runs VALUES (?)', [runId]);
    }
  }

  T _transaction<T>(T Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _bump() => _db.execute('UPDATE revision SET value = value + 1');

  /// Increases with every change; lets the host detect concurrent edits.
  int get revision =>
      _db.select('SELECT value FROM revision').single['value'] as int;

  /// All entries, newest first.
  List<PersonalMemoryEntry> entries() => _db
      .select('SELECT * FROM memories ORDER BY id DESC')
      .map(PersonalMemoryEntry._row)
      .toList();

  PersonalMemoryEntry? entry(int id) {
    final rows = _db.select('SELECT * FROM memories WHERE id = ?', [id]);
    return rows.isEmpty ? null : PersonalMemoryEntry._row(rows.single);
  }

  /// Entries sharing words with [query], best match first; current entries
  /// before replaced ones. An empty query lists current entries.
  List<PersonalMemoryEntry> search(String query, {int limit = 10}) {
    final wanted = words(query).where((w) => w.length > 2).toSet();
    final all = entries();
    if (wanted.isEmpty) return all.where((e) => e.current).take(limit).toList();
    int score(PersonalMemoryEntry e) =>
        words('${e.statement} ${e.topic ?? ''}')
            .toSet()
            .intersection(wanted)
            .length;
    final matches = all.where((e) => score(e) > 0).toList()
      ..sort((a, b) {
        if (a.current != b.current) return a.current ? -1 : 1;
        final byScore = score(b).compareTo(score(a));
        return byScore != 0 ? byScore : b.id.compareTo(a.id);
      });
    return matches.take(limit).toList();
  }

  /// Saves a new entry; with [replaces], marks that entry as replaced.
  PersonalMemoryEntry save({
    required String statement,
    String? topic,
    int? replaces,
    String? sourceRunId,
    DateTime? recordedAt,
  }) => _save(
    statement: statement,
    topic: topic,
    replaces: replaces,
    sourceRunId: sourceRunId,
    recordedAt: recordedAt,
  ).saved;

  ({PersonalMemoryEntry saved, int? replaced}) _save({
    required String statement,
    String? topic,
    int? replaces,
    String? sourceRunId,
    DateTime? recordedAt,
  }) => _transaction(() {
    final text = statement.trim();
    if (text.isEmpty || text.length > 500) {
      throw ArgumentError('A statement of 1 to 500 characters is required');
    }
    final requested = replaces;
    if (requested != null && entry(requested) == null) {
      throw ArgumentError('No entry $requested to replace');
    }
    // Replacing an already replaced entry replaces the current end of its
    // chain, so there is never more than one current version.
    final target = requested == null
        ? null
        : _currentHead(requested) ?? requested;
    final cleanTopic = topic?.trim();
    _db.execute(
      "INSERT INTO memories(statement, topic, recorded_at, status, source_run) VALUES (?,?,?,'current',?)",
      [
        text,
        cleanTopic == null || cleanTopic.isEmpty ? null : cleanTopic,
        (recordedAt ?? DateTime.now()).toUtc().toIso8601String(),
        sourceRunId,
      ],
    );
    final id = _db.lastInsertRowId;
    if (target != null) {
      _db.execute(
        "UPDATE memories SET status = 'replaced', replaced_by = ? WHERE id = ?",
        [id, target],
      );
    }
    _recordWrite(sourceRunId);
    _bump();
    return (saved: entry(id)!, replaced: target);
  });

  void edit(int id, {required String statement, String? topic}) => _transaction(
    () {
      final text = statement.trim();
      if (text.isEmpty || entry(id) == null) {
        throw ArgumentError('Unknown entry or empty statement');
      }
      _db.execute(
        'UPDATE memories SET statement = ?, topic = ?, edited = 1 WHERE id = ?',
        [text, topic?.trim().isEmpty ?? true ? null : topic!.trim(), id],
      );
      _bump();
    },
  );

  /// The current entry at the end of [id]'s replacement chain, if any.
  int? _currentHead(int id) {
    final seen = <int>{};
    int? next = id;
    while (next != null && seen.add(next)) {
      final step = entry(next);
      if (step == null) return null;
      if (step.current) return step.id;
      next = step.replacedBy;
    }
    return null;
  }

  /// Makes a replaced entry current again when the user says the older
  /// preference is right. The current end of its replacement chain
  /// (A → B → C: C) is retired in its favour; the rest of the history stays.
  void restore(int id) => _transaction(() {
    final e = entry(id);
    if (e == null || e.current) return;
    final head = e.replacedBy == null ? null : _currentHead(e.replacedBy!);
    if (head != null) {
      _db.execute(
        "UPDATE memories SET status = 'replaced', replaced_by = ? WHERE id = ?",
        [id, head],
      );
    }
    _db.execute(
      "UPDATE memories SET status = 'current', replaced_by = NULL WHERE id = ?",
      [id],
    );
    _bump();
  });

  /// Permanently deletes an entry. Returns false when it did not exist.
  bool forget(int id, {String? sourceRunId}) => _transaction(() {
    final removed = entry(id);
    if (removed == null) return false;
    _db.execute('UPDATE memories SET replaced_by = ? WHERE replaced_by = ?', [
      removed.replacedBy,
      id,
    ]);
    _db.execute('DELETE FROM memories WHERE id = ?', [id]);
    _recordWrite(sourceRunId);
    _bump();
    return true;
  });

  void close() => _db.close();
}

/// Exposes the store to the assistant for one Send, and remembers what it
/// showed the model so a Settings edit or forget during the Send is caught.
class PersonalMemoryTools implements PersonalMemoryStore {
  PersonalMemoryTools(this.store, {required this.canSave, this.sourceRunId});
  final DesktopPersonalMemory store;
  @override
  final bool canSave;
  final String? sourceRunId;
  final _delivered = <int, (String, String?, bool)>{};
  final _forgottenHere = <int>{};

  PersonalMemoryItem _deliver(PersonalMemoryEntry e) {
    _delivered.putIfAbsent(e.id, () => (e.statement, e.topic, e.current));
    return e.toItem();
  }

  /// Updates the expected snapshot for one entry changed by this Send itself.
  void _refreshEntry(int id) {
    final now = store.entry(id);
    if (now != null) _delivered[id] = (now.statement, now.topic, now.current);
  }

  /// False when an entry shown to the model was edited, removed, or made
  /// current or replaced (for example "Make current again" in Settings) by
  /// anyone other than this Send.
  bool get deliveredUnchanged {
    for (final MapEntry(key: id, value: (statement, topic, current))
        in _delivered.entries) {
      if (_forgottenHere.contains(id)) continue;
      final now = store.entry(id);
      if (now == null ||
          now.statement != statement ||
          now.topic != topic ||
          now.current != current) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<List<PersonalMemoryItem>> search(String query) async =>
      store.search(query).map(_deliver).toList();

  @override
  Future<PersonalMemoryItem> save({
    required String statement,
    String? topic,
    int? replaces,
  }) async {
    if (!canSave) throw StateError('Saving personal memory is off');
    if (!deliveredUnchanged) {
      throw const AgentFailure('personal_memory_changed');
    }
    final (:saved, :replaced) = store._save(
      statement: statement,
      topic: topic,
      replaces: replaces,
      sourceRunId: sourceRunId,
    );
    if (replaced != null && _delivered.containsKey(replaced)) {
      _refreshEntry(replaced);
    }
    return _deliver(saved);
  }

  @override
  Future<bool> forget(int id) async {
    if (!deliveredUnchanged) {
      throw const AgentFailure('personal_memory_changed');
    }
    final removed = store.forget(id, sourceRunId: sourceRunId);
    if (removed) _forgottenHere.add(id);
    return removed;
  }
}
