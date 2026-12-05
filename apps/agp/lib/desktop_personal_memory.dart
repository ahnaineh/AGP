import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart' show words;
import 'package:sqlite3/sqlite3.dart';

import 'workspace_resources.dart';

typedef PersonalEvidence = ({int id, String? fingerprint, int? endUtf16});

String personalFingerprint(PersonalMemoryItem item) => sha256
    .convert(utf8.encode(jsonEncode([item.statement, item.topic])))
    .toString();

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
    this.learned = false,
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
    learned: row['learned'] == 1,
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

  /// Saved by background learning from chat rather than by the assistant.
  final bool learned;

  bool get current => status == PersonalMemoryStatus.current;

  PersonalMemoryItem toItem() => PersonalMemoryItem(
    id: id,
    statement: statement,
    topic: topic,
    recordedAt: recordedAt,
    current: current,
  );
}

/// One change proposed by background learning from chat.
typedef LearnedChange = ({
  String statement,
  String? topic,
  int? replaces,
  String sourceRunId,
});

/// Local, private store of what the user told the assistant about
/// themselves. The assistant reads and writes it through tools; the user
/// reviews, edits and forgets entries in Settings.
class DesktopPersonalMemory {
  DesktopPersonalMemory.open(String path)
    : _path = path,
      _db = sqlite3.open(path) {
    WorkspaceResources.opened(path);
    WorkspaceResources.watch(_db, 'personal-memory.sqlite');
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
        _transaction(_migrateFromV1);
      } else if (id != _applicationId || version != _version) {
        throw StateError('Unrecognized personal memory database.');
      }
    } catch (_) {
      close();
      rethrow;
    }
  }

  static const _applicationId = 0x41475050, _version = 2;
  final Database _db;

  void _create() {
    _db.execute('''
      PRAGMA application_id = $_applicationId;
      PRAGMA user_version = 1;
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
    _db.execute(
      'CREATE TABLE mutation_runs (run_id TEXT PRIMARY KEY NOT NULL)',
    );
    _migrateFromV1();
  }

  /// Version 2 adds background learning: which entries it saved, which turns
  /// the assistant forgot entries in, and how far each chat branch was read.
  void _migrateFromV1() {
    _db.execute('''
      ALTER TABLE memories ADD COLUMN learned INTEGER NOT NULL DEFAULT 0;
      CREATE TABLE forget_runs (run_id TEXT PRIMARY KEY NOT NULL);
      CREATE TABLE learner_cursors (
        branch_id TEXT PRIMARY KEY NOT NULL,
        through_sequence INTEGER NOT NULL,
        anchor_run TEXT
      );
      CREATE TABLE learner_retries (
        branch_id TEXT NOT NULL,
        run_id TEXT NOT NULL,
        sequence INTEGER NOT NULL,
        PRIMARY KEY (branch_id, run_id)
      );
      PRAGMA user_version = $_version;
    ''');
  }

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
  }) => _transaction(
    () => _insert(
      statement: statement,
      topic: topic,
      replaces: replaces,
      sourceRunId: sourceRunId,
      recordedAt: recordedAt,
      learned: false,
    ),
  );

  /// Words that do not change what a statement says about the user.
  static const _filler = {
    'i', 'im', 'm', 'am', 'is', 'are', 's', 'the', 'a', 'an', 'my', 'me', //
    'user', 'users', 'they', 'theyre', 're', 'that', 'to',
  };

  /// The meaning-bearing words in order: "tea over coffee" and "coffee
  /// over tea" differ.
  static List<String> _gist(String text) =>
      words(text).where((w) => !_filler.contains(w)).toList();

  /// Whether two statements say the same thing, ignoring case, punctuation
  /// and filler words but not word order.
  static bool sameStatement(String a, String b) {
    final x = _gist(a), y = _gist(b);
    if (x.isEmpty || x.length != y.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  }

  static String? _topicKey(String? topic) {
    final key = words(topic ?? '').join(' ');
    return key.isEmpty ? null : key;
  }

  /// A current entry that says the same thing ([sameStatement]: "I am
  /// vegetarian" and "Is vegetarian"), with the same topic.
  PersonalMemoryEntry? duplicateOf(String statement, {String? topic}) {
    final key = _topicKey(topic);
    for (final e in entries()) {
      if (e.current &&
          _topicKey(e.topic) == key &&
          sameStatement(e.statement, statement)) {
        return e;
      }
    }
    return null;
  }

  /// Inserts inside the caller's transaction. A duplicate of a current entry
  /// is not stored again; the existing entry is returned instead.
  ({PersonalMemoryEntry saved, int? replaced}) _insert({
    required String statement,
    String? topic,
    int? replaces,
    String? sourceRunId,
    DateTime? recordedAt,
    required bool learned,
  }) {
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
    final duplicate = duplicateOf(text, topic: cleanTopic);
    if (duplicate != null) {
      if (target != null && target != duplicate.id) {
        // The replacement already exists: retire the old entry in its favour.
        _db.execute(
          "UPDATE memories SET status = 'replaced', replaced_by = ? WHERE id = ?",
          [duplicate.id, target],
        );
        _bump();
        return (saved: duplicate, replaced: target);
      }
      return (saved: duplicate, replaced: null);
    }
    _db.execute(
      "INSERT INTO memories(statement, topic, recorded_at, status, source_run, learned) VALUES (?,?,?,'current',?,?)",
      [
        text,
        cleanTopic == null || cleanTopic.isEmpty ? null : cleanTopic,
        (recordedAt ?? DateTime.now()).toUtc().toIso8601String(),
        sourceRunId,
        learned ? 1 : 0,
      ],
    );
    final id = _db.lastInsertRowId;
    if (target != null) {
      _db.execute(
        "UPDATE memories SET status = 'replaced', replaced_by = ? WHERE id = ?",
        [id, target],
      );
    }
    if (!learned) _recordWrite(sourceRunId);
    _bump();
    return (saved: entry(id)!, replaced: target);
  }

  /// How far background learning has read [branchId]; null before its first
  /// exchange.
  int? learnerCursor(String branchId) {
    final rows = _db.select(
      'SELECT through_sequence FROM learner_cursors WHERE branch_id = ?',
      [branchId],
    );
    return rows.isEmpty ? null : rows.single['through_sequence'] as int;
  }

  /// A run in the chat database the cursor was read from. If that run no
  /// longer exists, chat history was erased and the cursor no longer applies.
  String? learnerAnchor(String branchId) {
    final rows = _db.select(
      'SELECT anchor_run FROM learner_cursors WHERE branch_id = ?',
      [branchId],
    );
    return rows.isEmpty ? null : rows.single['anchor_run'] as String?;
  }

  void _setCursor(String branchId, int sequence, String? anchorRun) =>
      _db.execute(
        'INSERT INTO learner_cursors VALUES (?, ?, ?) ON CONFLICT(branch_id) '
        'DO UPDATE SET through_sequence = '
        'max(through_sequence, excluded.through_sequence), '
        'anchor_run = coalesce(excluded.anchor_run, anchor_run)',
        [branchId, sequence, anchorRun],
      );

  /// Forgets how far [branchId] was read, after its chat history was erased.
  void resetLearning(String branchId) => _transaction(() {
    _db.execute('DELETE FROM learner_cursors WHERE branch_id = ?', [branchId]);
    _db.execute('DELETE FROM learner_retries WHERE branch_id = ?', [branchId]);
  });

  /// Marks turns through [sequence] as read without learning from them, for
  /// exchanges made while learning was off. [runId], a run in this chat,
  /// anchors the cursor and is dropped from the turns awaiting a retry.
  void skipLearning(String branchId, int sequence, {String? runId}) =>
      _transaction(() {
        _setCursor(branchId, sequence, runId);
        if (runId != null) {
          _db.execute(
            'DELETE FROM learner_retries WHERE branch_id = ? AND run_id = ?',
            [branchId, runId],
          );
        }
      });

  /// Turns the cursor passed while they had not succeeded, by run ID, with
  /// their submission sequence. They are learned if a retry succeeds.
  Map<String, int> learnerRetries(String branchId) => {
    for (final row in _db.select(
      'SELECT run_id, sequence FROM learner_retries WHERE branch_id = ?',
      [branchId],
    ))
      row['run_id'] as String: row['sequence'] as int,
  };

  static const maxLearnerRetries = 32;

  /// Entries the assistant itself saved during [runIds] (still present).
  List<PersonalMemoryEntry> assistantSaves(Iterable<String> runIds) {
    final ids = runIds.toSet();
    return entries()
        .where((e) => !e.learned && ids.contains(e.sourceRunId))
        .toList();
  }

  /// Whether the assistant forgot an entry during [runId].
  bool forgotDuringTurn(String runId) => _db.select(
    'SELECT 1 FROM forget_runs WHERE run_id = ?',
    [runId],
  ).isNotEmpty;

  /// Applies background learning, moves the cursor and updates the turns
  /// awaiting a retry, in one transaction. Fails with [StateError] if another
  /// pass changed the cursor or retries first. Duplicates of current entries
  /// are not stored twice, and a replacement of an entry that was forgotten
  /// or replaced meanwhile is skipped.
  List<PersonalMemoryEntry> applyLearned({
    required String branchId,
    required int? expectedCursor,
    Map<String, int>? expectedRetries,
    required int? throughSequence,
    String? anchorRun,
    required List<LearnedChange> changes,
    Map<String, int> addRetries = const {},
    Set<String> removeRetries = const {},
  }) => _transaction(() {
    final retries = learnerRetries(branchId);
    if (learnerCursor(branchId) != expectedCursor ||
        (expectedRetries != null &&
            (retries.length != expectedRetries.length ||
                retries.keys.any((id) => !expectedRetries.containsKey(id))))) {
      throw StateError('Personal memory learning moved on.');
    }
    final saved = <PersonalMemoryEntry>[];
    for (final change in changes) {
      final replaces = change.replaces;
      // The entry was forgotten or replaced while learning ran: never write
      // over it or bring it back.
      if (replaces != null && entry(replaces)?.current != true) continue;
      final before = duplicateOf(change.statement, topic: change.topic);
      final result = _insert(
        statement: change.statement,
        topic: change.topic,
        replaces: replaces,
        sourceRunId: change.sourceRunId,
        learned: true,
      );
      if (before == null) saved.add(result.saved);
    }
    if (throughSequence != null) {
      _setCursor(branchId, throughSequence, anchorRun);
    }
    for (final runId in removeRetries) {
      _db.execute(
        'DELETE FROM learner_retries WHERE branch_id = ? AND run_id = ?',
        [branchId, runId],
      );
    }
    for (final MapEntry(key: runId, value: sequence) in addRetries.entries) {
      _db.execute('INSERT OR REPLACE INTO learner_retries VALUES (?, ?, ?)', [
        branchId,
        runId,
        sequence,
      ]);
    }
    // Keep only the newest failed turns waiting for a retry.
    _db.execute(
      'DELETE FROM learner_retries WHERE branch_id = ? AND run_id NOT IN ('
      'SELECT run_id FROM learner_retries WHERE branch_id = ? '
      'ORDER BY sequence DESC LIMIT $maxLearnerRetries)',
      [branchId, branchId],
    );
    return saved;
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
    if (sourceRunId != null) {
      _db.execute('INSERT OR IGNORE INTO forget_runs VALUES (?)', [
        sourceRunId,
      ]);
    }
    _bump();
    return true;
  });

  final String _path;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _db.close();
    WorkspaceResources.closed(_path);
  }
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
    if (removed) _delivered.remove(id);
    return removed;
  }
}
