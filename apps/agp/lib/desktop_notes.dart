import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'workspace_resources.dart';
import 'workspace_store_paths.dart' show requireUnlinkedWorkspaceStores;

const maxMeetingNoteLength = 8000;

final class RecordingNoteAnchor {
  const RecordingNoteAnchor(this.epoch, this.track, this.frame, this.rate);

  final String epoch, track;
  final int frame, rate;
  int get milliseconds => frame * 1000 ~/ rate;

  Map<String, Object?> toJson() => {
    'epoch': epoch,
    'track': track,
    'frame': frame,
    'rate': rate,
  };
}

final class MeetingNote {
  MeetingNote._(Row row)
    : id = row['id'] as String,
      meetingId = row['meeting_id'] as String,
      text = row['body'] as String,
      revision = row['revision'] as String,
      correctionRunId = row['correction_run_id'] as String?,
      correctedAt = row['corrected_at'] == null
          ? null
          : DateTime.parse(row['corrected_at'] as String),
      author = row['author'] as String,
      userWritten = row['user_written'] == 1,
      milliseconds = row['offset_ms'] as int?,
      citation = row['citation'] == null
          ? null
          : SourceRef.fromJson(
              jsonDecode(row['citation'] as String) as Map<String, dynamic>,
            ),
      track = row['track'] as String?,
      epoch = row['epoch'] as String?,
      anchorUnavailable = row['anchor_lost'] == 1;

  final String id, meetingId, revision, text, author;
  final bool userWritten;
  final String? correctionRunId;
  final DateTime? correctedAt;
  NoteLink get link => (meetingId: meetingId, noteId: id);
  final int? milliseconds;
  final SourceRef? citation;
  final String? track, epoch;
  final bool anchorUnavailable;

  String get label {
    final offset = milliseconds;
    final origin = userWritten ? 'You' : 'Assistant';
    if (anchorUnavailable) return '$origin · Audio anchor unavailable';
    if (offset == null) {
      return citation != null ? '$origin · Cited passage' : origin;
    }
    final unit = citation != null ? 'Transcript segment' : 'Recorded audio';
    final time =
        '${offset ~/ 60000}:${(offset ~/ 1000 % 60).toString().padLeft(2, '0')}';
    return '$origin · $unit $time';
  }

  Map<String, Object?> toOverlay() => {
    'id': id,
    'text': text,
    'label': label,
    'author': author,
  };
}

typedef NoteLink = ({String meetingId, String noteId});

typedef NotesCapture = ({String id, DateTime startedAt, bool open});

enum RecordingTranscription {
  running,
  complete,
  completeWithGaps,
  damaged,
  incompleteDamaged,
  incomplete,
  retry;

  bool get finished =>
      this == complete || this == completeWithGaps || isIncomplete;
  bool get isIncomplete => this == incomplete || this == incompleteDamaged;
}

typedef PendingMeetingEvent = ({
  int sequence,
  String meetingId,
  String phase,
  String occurredAt,
  String text,
});

/// Local notes and a durable outbox containing recording metadata only.
final class DesktopNotes {
  DesktopNotes.open(Directory workspace)
    : _path = p.join(workspace.path, _fileName),
      _db = _openNotes(workspace) {
    WorkspaceResources.opened(_path);
    WorkspaceResources.watch(_db, _fileName);
    try {
      _db.execute('''
        CREATE TABLE IF NOT EXISTS captures (
          id TEXT PRIMARY KEY, started_at TEXT NOT NULL, ended_at TEXT
        );
        CREATE TABLE IF NOT EXISTS recording_transcription (
          capture_id TEXT PRIMARY KEY, state TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS transcribed_wavs (
          capture_id TEXT NOT NULL, path TEXT NOT NULL, digest TEXT NOT NULL,
          PRIMARY KEY (capture_id, path)
        );
        CREATE TABLE IF NOT EXISTS damaged_recordings (
          capture_id TEXT PRIMARY KEY, since_at TEXT NOT NULL,
          failures INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS recording_retries (
          capture_id TEXT PRIMARY KEY, since_at TEXT NOT NULL,
          failures INTEGER NOT NULL DEFAULT 0
        );
        INSERT OR IGNORE INTO recording_retries
          SELECT d.capture_id, d.since_at, d.failures
          FROM damaged_recordings d JOIN recording_transcription t USING(capture_id)
          WHERE t.state IN ('damaged', 'retry', 'running');
        CREATE TABLE IF NOT EXISTS retention_grace (
          meeting_id TEXT PRIMARY KEY, until_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS retained_note_titles (
          meeting_id TEXT PRIMARY KEY, title TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS notes (
          id TEXT PRIMARY KEY, meeting_id TEXT NOT NULL, body TEXT NOT NULL,
          author TEXT NOT NULL, offset_ms INTEGER, citation TEXT,
          track TEXT, epoch TEXT, frame INTEGER, anchor_lost INTEGER NOT NULL DEFAULT 0,
          original TEXT NOT NULL, created_at TEXT NOT NULL, revision TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS notes_by_meeting ON notes(meeting_id, created_at);
        CREATE TABLE IF NOT EXISTS note_corrections (
          run_id TEXT PRIMARY KEY, note_id TEXT NOT NULL, meeting_id TEXT NOT NULL,
          corrected_at TEXT NOT NULL, kind TEXT NOT NULL, fingerprint TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS corrections_by_note ON note_corrections(note_id);
        CREATE INDEX IF NOT EXISTS corrections_by_meeting ON note_corrections(meeting_id);
        CREATE TABLE IF NOT EXISTS note_suggestion_revisions (
          meeting_id TEXT NOT NULL, note_id TEXT NOT NULL, revision TEXT NOT NULL,
          previous_revision TEXT NOT NULL, previous_body TEXT NOT NULL,
          context TEXT NOT NULL, accepted_at TEXT NOT NULL,
          PRIMARY KEY(meeting_id, note_id, revision)
        );
        CREATE TABLE IF NOT EXISTS note_ui_edits (
          meeting_id TEXT NOT NULL, note_id TEXT NOT NULL,
          PRIMARY KEY(meeting_id, note_id)
        );
        CREATE TABLE IF NOT EXISTS epoch_limits (
          meeting_id TEXT NOT NULL, epoch TEXT NOT NULL, track TEXT NOT NULL,
          end_frame INTEGER NOT NULL, PRIMARY KEY(meeting_id, epoch, track)
        );
        CREATE TABLE IF NOT EXISTS lifecycle (
          seq INTEGER PRIMARY KEY, meeting_id TEXT NOT NULL, phase TEXT NOT NULL,
          occurred_at TEXT NOT NULL, body TEXT NOT NULL, published INTEGER NOT NULL DEFAULT 0,
          UNIQUE(meeting_id, phase)
        );
      ''');
      _db.execute(
        'CREATE TABLE IF NOT EXISTS deleted_meetings (id TEXT PRIMARY KEY)',
      );
      _db.execute(
        'DROP TRIGGER IF EXISTS deleted_meeting_recording_transcription',
      );
      for (final (table, column) in _meetingTables) {
        if (table == 'recording_transcription') continue;
        final action = table == 'notes'
            ? "ABORT, 'Meeting was deleted'"
            : 'IGNORE';
        _db.execute(
          'CREATE TRIGGER IF NOT EXISTS deleted_meeting_$table '
          'BEFORE INSERT ON $table '
          'WHEN EXISTS (SELECT 1 FROM deleted_meetings WHERE id=NEW.$column) '
          'BEGIN SELECT RAISE($action); END',
        );
      }
      _transaction(() {
        final columns = _db
            .select('PRAGMA table_info(notes)')
            .map((column) => column['name'])
            .toSet();
        if (!columns.contains('revision')) {
          _db.execute(
            "ALTER TABLE notes ADD COLUMN revision TEXT NOT NULL DEFAULT ''",
          );
          _db.execute('UPDATE notes SET revision=lower(hex(randomblob(16)))');
        }
        if (!columns.contains('user_written')) {
          _db.execute(
            'ALTER TABLE notes ADD COLUMN user_written INTEGER NOT NULL DEFAULT 1',
          );
          for (final row in _db.select(
            "SELECT id, body, original FROM notes WHERE author='assistant'",
          )) {
            if (row['original'] == _digest([row['body']])) {
              _db.execute('UPDATE notes SET user_written=0 WHERE id=?', [
                row['id'],
              ]);
            }
          }
        }
        _db.execute('''
          INSERT OR IGNORE INTO note_ui_edits
          SELECT meeting_id,note_id FROM note_suggestion_revisions
        ''');
        if (_db.userVersion < 2) {
          _db.execute(
            "UPDATE notes SET user_written=1 WHERE user_written=0 "
            "AND (author IS NULL OR author<>'assistant')",
          );
          // The legacy chat writer labelled fact notes as user-authored.
          final chatId = RegExp(r'^correction-[0-9a-f]{64}$');
          for (final row in _db.select(
            '''
            SELECT n.id, n.meeting_id, n.body, n.original, n.citation,
              (SELECT fingerprint FROM note_corrections c
                WHERE c.note_id=n.id AND c.meeting_id=n.meeting_id AND c.kind='revision'
                ORDER BY c.rowid DESC LIMIT 1) AS chat_revision,
              EXISTS(SELECT 1 FROM note_corrections c
                WHERE c.note_id=n.id AND c.kind='fact') AS chat_created
            FROM notes n WHERE (n.author='user' OR (? AND n.author='assistant')) AND
              (n.id LIKE 'correction-%' OR EXISTS(
                SELECT 1 FROM note_corrections c WHERE c.note_id=n.id AND c.kind='fact'))
            ''',
            [columns.contains('user_written') ? 0 : 1],
          )) {
            if (row['chat_created'] != 1 &&
                !chatId.hasMatch(row['id'] as String)) {
              continue;
            }
            final body = row['body'];
            final original = row['original'];
            final rawCitation = row['citation'] as String?;
            Object? citation;
            if (rawCitation != null) {
              try {
                citation = jsonDecode(rawCitation);
              } on FormatException {
                continue;
              }
            }
            final chatRevision = row['chat_revision'];
            final chatEdit =
                chatRevision != null &&
                [null, ?citation].any(
                  (passage) =>
                      chatRevision ==
                      _digest([
                        'revision',
                        row['meeting_id'],
                        row['id'],
                        body,
                        passage,
                      ]),
                );
            final unchanged =
                chatRevision == null &&
                (original == _digest([body]) ||
                    original == _digest([body, null, ?citation]));
            if (chatEdit || unchanged) {
              // Preserve author labels in historical note citations.
              _db.execute('UPDATE notes SET user_written=0 WHERE id=?', [
                row['id'],
              ]);
            }
          }
        }
        if (_db.userVersion < 3) {
          _db.execute(
            'UPDATE notes SET user_written=1 WHERE EXISTS ('
            'SELECT 1 FROM note_ui_edits e WHERE e.meeting_id=notes.meeting_id AND e.note_id=notes.id)',
          );
          _db.userVersion = 3;
        }
      });
    } catch (_) {
      close();
      rethrow;
    }
  }

  static const _fileName = 'meeting-notes.sqlite';

  static Database _openNotes(Directory workspace) {
    requireUnlinkedWorkspaceStores(workspace, const [_fileName]);
    return sqlite3.open(p.join(workspace.path, _fileName));
  }

  final String _path;
  final Database _db;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _db.close();
    WorkspaceResources.closed(_path);
  }

  List<NotesCapture> get captures => [
    for (final row in _db.select(
      'SELECT * FROM captures ORDER BY started_at DESC',
    ))
      (
        id: row['id'] as String,
        startedAt: DateTime.parse(row['started_at'] as String),
        open: row['ended_at'] == null,
      ),
  ];

  RecordingTranscription? transcriptionState(String id) {
    final row = _db.select(
      'SELECT state FROM recording_transcription WHERE capture_id=?',
      [id],
    ).firstOrNull;
    return row == null
        ? null
        : RecordingTranscription.values.byName(row['state'] as String);
  }

  void setTranscriptionState(String id, RecordingTranscription state) {
    // Audio can outlive the archive entry. Keep its status independent of
    // the notes and timeline that are retired with the meeting.
    _db.execute(
      'INSERT INTO recording_transcription(capture_id,state) VALUES (?,?) '
      'ON CONFLICT(capture_id) DO UPDATE SET state=excluded.state',
      [id, state.name],
    );
    if (state == RecordingTranscription.complete ||
        state == RecordingTranscription.completeWithGaps) {
      _db.execute('DELETE FROM recording_retries WHERE capture_id=?', [id]);
    }
  }

  bool hasAudioDamage(String id) => _db.select(
    'SELECT 1 FROM damaged_recordings WHERE capture_id=?',
    [id],
  ).isNotEmpty;

  RecordingTranscription recordAudioDamage(
    String id,
    DateTime now, {
    bool failedRetry = false,
  }) => recordRetry(id, now, damaged: true, failedRetry: failedRetry);

  RecordingTranscription recordRetry(
    String id,
    DateTime now, {
    bool damaged = false,
    bool failedRetry = false,
    bool alreadyIncomplete = false,
  }) => _transaction(() {
    final current = transcriptionState(id);
    if (current?.isIncomplete == true) return current!;
    if (damaged) {
      _db.execute(
        'INSERT OR IGNORE INTO damaged_recordings(capture_id,since_at) VALUES (?,?)',
        [id, _iso(now)],
      );
    }
    _db.execute(
      'INSERT OR IGNORE INTO recording_retries(capture_id,since_at) VALUES (?,?)',
      [id, _iso(now)],
    );
    if (failedRetry) {
      _db.execute(
        'UPDATE recording_retries SET failures=failures+1 WHERE capture_id=?',
        [id],
      );
    }
    final state = projectedRetryState(
      id,
      now,
      damaged: damaged,
      alreadyIncomplete: alreadyIncomplete,
    );
    setTranscriptionState(id, state);
    return state;
  });

  RecordingTranscription projectedRetryState(
    String id,
    DateTime now, {
    required bool damaged,
    bool alreadyIncomplete = false,
  }) {
    final current = transcriptionState(id);
    if (current?.isIncomplete == true) return current!;
    final retry = _db.select(
      'SELECT * FROM recording_retries WHERE capture_id=?',
      [id],
    ).firstOrNull;
    final exhausted =
        alreadyIncomplete ||
        (retry != null &&
            ((retry['failures'] as int) >= 3 ||
                !DateTime.parse(retry['since_at'] as String)
                    .add(const Duration(days: 30))
                    .isAfter(now)));
    return exhausted
        ? damaged
              ? RecordingTranscription.incompleteDamaged
              : RecordingTranscription.incomplete
        : damaged
        ? RecordingTranscription.damaged
        : RecordingTranscription.retry;
  }

  Map<String, String> transcribedWavs(String id) => {
    for (final row in _db.select(
      'SELECT path,digest FROM transcribed_wavs WHERE capture_id=?',
      [id],
    ))
      row['path'] as String: row['digest'] as String,
  };

  void markTranscribedWavs(String id, Map<String, String> files) =>
      _transaction(() {
        for (final file in files.entries) {
          _db.execute(
            'INSERT OR REPLACE INTO transcribed_wavs VALUES (?,?,?)',
            [id, file.key, file.value],
          );
        }
      });

  void resetRecordingTranscription(String id) => _transaction(() {
    _db.execute('DELETE FROM transcribed_wavs WHERE capture_id=?', [id]);
    if (transcriptionState(id)?.isIncomplete != true) {
      setTranscriptionState(id, RecordingTranscription.retry);
    }
  });

  Set<String> resetAllRecordingTranscriptions() => _transaction(() {
    final recordings = {
      for (final row in _db.select(
        'SELECT capture_id FROM recording_transcription UNION SELECT capture_id FROM transcribed_wavs',
      ))
        row['capture_id'] as String,
    };
    for (final id in recordings) {
      if (transcriptionState(id)?.isIncomplete != true) {
        setTranscriptionState(id, RecordingTranscription.retry);
      }
    }
    _db.execute('DELETE FROM transcribed_wavs');
    return recordings;
  });

  void giveRetentionGrace(Iterable<String> ids, DateTime until) =>
      _transaction(() {
        for (final id in ids) {
          _db.execute(
            'INSERT INTO retention_grace VALUES (?,?) '
            'ON CONFLICT(meeting_id) DO UPDATE SET until_at=max(until_at,excluded.until_at)',
            [id, _iso(until)],
          );
        }
      });

  DateTime? retentionGrace(String id) {
    final row = _db.select(
      'SELECT until_at FROM retention_grace WHERE meeting_id=?',
      [id],
    ).firstOrNull;
    return row == null ? null : DateTime.parse(row['until_at'] as String);
  }

  void prepareRetainedNotes(String id, String title) {
    _db.execute(
      "INSERT OR IGNORE INTO retained_note_titles SELECT ?,? "
      'WHERE EXISTS (SELECT 1 FROM notes WHERE meeting_id=?)',
      [id, title, id],
    );
  }

  Map<String, String> get standaloneNoteTitles => {
    for (final row in _db.select(
      'SELECT t.meeting_id,t.title FROM retained_note_titles t '
      'JOIN deleted_meetings d ON d.id=t.meeting_id '
      'WHERE EXISTS (SELECT 1 FROM notes n WHERE n.meeting_id=t.meeting_id)',
    ))
      row['meeting_id'] as String: row['title'] as String,
  };

  static const _noteProjection = '''
    SELECT n.*, c.run_id AS correction_run_id, c.corrected_at
    FROM notes n LEFT JOIN note_corrections c ON c.rowid = (
      SELECT max(rowid) FROM note_corrections WHERE note_id = n.id
    )
  ''';

  List<MeetingNote> list(String meetingId) => [
    for (final row in _db.select(
      '$_noteProjection WHERE n.meeting_id=? ORDER BY n.created_at DESC, n.id DESC',
      [meetingId],
    ))
      MeetingNote._(row),
  ];

  /// Candidates for an already opened section. Live recording marks become
  /// eligible after the recorder confirms that the corresponding frames exist.
  List<MeetingNote> anchoredNotes(String meetingId) => [
    for (final row in _db.select(
      '''
      $_noteProjection
      WHERE n.meeting_id=? AND n.anchor_lost=0 AND (
        n.citation IS NOT NULL OR (
          n.offset_ms >= 0 AND n.frame >= 0 AND EXISTS (
            SELECT 1 FROM epoch_limits AS limits
            WHERE limits.meeting_id=n.meeting_id AND limits.epoch=n.epoch
              AND limits.track=n.track AND n.frame <= limits.end_frame
          )
        )
      )
      ORDER BY n.citation IS NULL, n.created_at DESC, n.id DESC
      ''',
      [meetingId],
    ))
      MeetingNote._(row),
  ];

  MeetingNote? readNote(NoteLink link) {
    final rows = _db.select(
      '$_noteProjection WHERE n.meeting_id=? AND n.id=?',
      [link.meetingId, link.noteId],
    );
    return rows.isEmpty ? null : MeetingNote._(rows.single);
  }

  bool hasRetainedAnchor(MeetingNote note) => _db
      .select(
        '''
    SELECT 1 FROM notes n JOIN epoch_limits l
      ON l.meeting_id=n.meeting_id AND l.epoch=n.epoch AND l.track=n.track
    WHERE n.meeting_id=? AND n.id=? AND n.revision=? AND n.anchor_lost=0
      AND n.frame>=0 AND n.frame<=l.end_frame AND n.offset_ms>=0
    ''',
        [note.meetingId, note.id, note.revision],
      )
      .isNotEmpty;

  List<SourceRef> suggestionContext(MeetingNote note) {
    final rows = _db.select(
      'SELECT context FROM note_suggestion_revisions WHERE meeting_id=? AND note_id=? AND revision=?',
      [note.meetingId, note.id, note.revision],
    );
    return rows.isEmpty
        ? []
        : [
            for (final ref
                in jsonDecode(rows.single['context'] as String) as List)
              SourceRef.fromJson(ref as Map<String, dynamic>),
          ];
  }

  String acceptSuggestion(
    MeetingNote expected,
    String wording,
    List<SourceRef> context,
  ) => _transaction(() {
    final current = readNote(expected.link);
    if (current?.revision != expected.revision || current?.author != 'user') {
      throw StateError('Note changed. Open the current revision.');
    }
    final body = _text(wording, verbatim: true);
    final revision =
        _db.select('SELECT lower(hex(randomblob(16))) AS token').single['token']
            as String;
    _db.execute(
      'UPDATE notes SET body=?, revision=?, user_written=1 WHERE id=? AND meeting_id=?',
      [body, revision, expected.id, expected.meetingId],
    );
    _recordNoteUiEdit(expected.meetingId, expected.id);
    _db.execute(
      'INSERT INTO note_suggestion_revisions VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        expected.meetingId,
        expected.id,
        revision,
        expected.revision,
        expected.text,
        jsonEncode(context.map((ref) => ref.toJson()).toList()),
        _iso(DateTime.now()),
      ],
    );
    return revision;
  });

  List<NoteLink> matchNote(String selector) {
    final byId = _db.select('SELECT id, meeting_id FROM notes WHERE id=?', [
      selector,
    ]);
    final rows = byId.isNotEmpty
        ? byId
        : _db.select('SELECT id, meeting_id FROM notes WHERE body=? LIMIT 2', [
            selector,
          ]);
    return [
      for (final row in rows)
        (meetingId: row['meeting_id'] as String, noteId: row['id'] as String),
    ];
  }

  bool get hasCorrections => _db.select('''
        SELECT 1 FROM note_corrections c
        JOIN notes n ON n.id=c.note_id AND n.meeting_id=c.meeting_id LIMIT 1
      ''').isNotEmpty;

  List<NoteLink> correctionsFor(Iterable<String> meetingIds) => [
    for (final id in meetingIds.toSet())
      for (final row in _db.select(
        '''
        SELECT c.note_id FROM note_corrections c
        JOIN notes n ON n.id=c.note_id AND n.meeting_id=c.meeting_id
        WHERE c.meeting_id=?
        GROUP BY c.note_id ORDER BY max(c.rowid) DESC LIMIT 5
      ''',
        [id],
      ))
        (meetingId: id, noteId: row['note_id'] as String),
  ].take(5).toList();

  static const _turnReceipts =
      "run_id=? OR substr(run_id, 1, length(?) + 1)=? || '#'";

  List<NoteLink> correctionsFromTurn(String runId) => [
    for (final row in _db.select(
      'SELECT meeting_id, note_id FROM note_corrections WHERE $_turnReceipts '
      'GROUP BY meeting_id, note_id ORDER BY min(rowid)',
      [runId, runId, runId],
    ))
      (
        meetingId: row['meeting_id'] as String,
        noteId: row['note_id'] as String,
      ),
  ];

  bool hasCorrectionsFromTurn(String runId) => _db.select(
    'SELECT 1 FROM note_corrections WHERE $_turnReceipts LIMIT 1',
    [runId, runId, runId],
  ).isNotEmpty;

  /// The correction and its originating turn receipt share one transaction.
  /// The stable fact note ID also deduplicates an explicit repeat in a new turn.
  NoteLink applyCorrection({
    required String runId,
    required String meetingId,
    required String text,
    String? noteId,
    SourceRef? passage,
    int? passageMs,
  }) => _transaction(() {
    final body = _text(text);
    final kind = noteId == null ? 'fact' : 'revision';
    final identity = _digest([
      kind,
      meetingId,
      noteId,
      body,
      passage?.toJson(),
    ]);
    final prior = _db.select(
      'SELECT fingerprint FROM note_corrections WHERE run_id=?',
      [runId],
    );
    if (prior.isNotEmpty && prior.single['fingerprint'] != identity) {
      throw StateError('This turn already recorded a different correction.');
    }
    final id = noteId ?? 'correction-$identity';
    final link = (meetingId: meetingId, noteId: id);
    final existing = readNote(link);
    if (prior.isNotEmpty || (noteId == null && existing != null)) {
      if (existing?.text != body) {
        throw StateError(
          'The note changed. Read its current wording before revising.',
        );
      }
      return link;
    }
    if (noteId == null) {
      _insert(
        id,
        meetingId,
        body,
        'assistant',
        citation: passage,
        passageMs: passageMs,
      );
    } else {
      if (existing == null) throw StateError('Note is unavailable.');
      if (existing.text == body && existing.correctionRunId != null) {
        return link;
      }
      _edit(meetingId, id, body, userWriting: false);
    }
    _db.execute('INSERT INTO note_corrections VALUES (?, ?, ?, ?, ?, ?)', [
      runId,
      id,
      meetingId,
      _iso(DateTime.now()),
      kind,
      identity,
    ]);
    return link;
  });

  void startCapture(String id, DateTime startedAt) => _transaction(() {
    _db.execute('INSERT INTO captures VALUES (?, ?, NULL)', [
      id,
      _iso(startedAt),
    ]);
    _event(id, 'started', startedAt, 'Recording started.');
  });

  void finishEpoch(String id, String epoch, Map<String, int> endFrames) =>
      _transaction(() {
        for (final entry in endFrames.entries) {
          _db.execute(
            'INSERT OR REPLACE INTO epoch_limits VALUES (?, ?, ?, ?)',
            [id, epoch, entry.key, entry.value],
          );
        }
        _clearUnverifiedAnchors(id, epoch: epoch);
      });

  void endCapture(
    String id,
    int segments,
    int audioMilliseconds, {
    required bool interrupted,
  }) => _transaction(() {
    final now = DateTime.now();
    _db.execute(
      'UPDATE captures SET ended_at=? WHERE id=? AND ended_at IS NULL',
      [_iso(now), id],
    );
    if (_db.updatedRows == 0) return;
    _clearUnverifiedAnchors(id);
    final notes = _db.select(
      'SELECT count(*) AS total FROM notes WHERE meeting_id=?',
      [id],
    ).single['total'];
    final seconds = audioMilliseconds ~/ 1000;
    final duration = seconds == 0 && audioMilliseconds > 0
        ? 'under one second'
        : '${seconds ~/ 60}m ${seconds % 60}s';
    _event(
      id,
      'ended',
      now,
      interrupted ? 'Recording interrupted.' : 'Recording ended.',
    );
    _event(
      id,
      'recap',
      now,
      'Saved $segments audio ${segments == 1 ? 'segment' : 'segments'}'
          '${segments > 0 ? ' ($duration on the longest track)' : ''}'
          ' and $notes ${notes == 1 ? 'note' : 'notes'}.',
    );
  });

  void recoverInterruptedCaptures() => _transaction(() {
    _db.execute(
      "UPDATE recording_transcription SET state='retry' WHERE state='running'",
    );
    final now = DateTime.now();
    for (final capture in captures.where((capture) => capture.open)) {
      _db.execute('UPDATE captures SET ended_at=? WHERE id=?', [
        _iso(now),
        capture.id,
      ]);
      _clearUnverifiedAnchors(capture.id);
      _event(
        capture.id,
        'ended',
        now,
        'Recording was interrupted. The end time is unavailable.',
      );
      _event(
        capture.id,
        'recap',
        now,
        'Reopened after an interruption. Check saved media and meeting notes for what was retained.',
      );
    }
  });

  void _clearUnverifiedAnchors(String id, {String? epoch}) {
    _db.execute(
      '''
      UPDATE notes SET offset_ms=NULL, anchor_lost=1,
        revision=lower(hex(randomblob(16)))
      WHERE meeting_id=? AND frame IS NOT NULL AND anchor_lost=0
        AND (? IS NULL OR epoch=?) AND NOT EXISTS (
          SELECT 1 FROM epoch_limits AS limits
          WHERE limits.meeting_id=notes.meeting_id AND limits.epoch=notes.epoch
            AND limits.track=notes.track AND notes.frame <= limits.end_frame
        )
    ''',
      [id, epoch, epoch],
    );
  }

  void _event(String id, String phase, DateTime time, String text) =>
      _db.execute(
        'INSERT INTO lifecycle(meeting_id, phase, occurred_at, body) VALUES (?, ?, ?, ?)',
        [id, phase, _iso(time), text],
      );

  List<PendingMeetingEvent> pendingEvents() => [
    for (final row in _db.select(
      'SELECT * FROM lifecycle WHERE published=0 ORDER BY seq',
    ))
      (
        sequence: row['seq'] as int,
        meetingId: row['meeting_id'] as String,
        phase: row['phase'] as String,
        occurredAt: row['occurred_at'] as String,
        text: row['body'] as String,
      ),
  ];

  void acknowledge(int sequence) =>
      _db.execute('UPDATE lifecycle SET published=1 WHERE seq=?', [sequence]);

  void addUser(
    String meetingId,
    String id,
    String text, {
    RecordingNoteAnchor? anchor,
    SourceRef? passage,
  }) => _transaction(
    () => _insert(
      id,
      meetingId,
      text,
      'user',
      anchor: anchor,
      citation: passage,
      verbatim: true,
    ),
  );

  /// One explicit request has one stable identity. Mark-now retries reuse the
  /// first committed mark even if the recorder has advanced in the meantime.
  MeetingNote? findAssistant(
    String meetingId,
    String request, {
    SourceRef? passage,
  }) {
    final key = _assistantId(meetingId, request, passage);
    final rows = _db.select('$_noteProjection WHERE n.id=?', [key]);
    return rows.isEmpty ? null : MeetingNote._(rows.single);
  }

  void addAssistant(
    String meetingId,
    String request,
    String text, {
    RecordingNoteAnchor? anchor,
    SourceRef? passage,
    int? passageMs,
  }) {
    if ((anchor == null) == (passage == null) ||
        (passage != null &&
            (passage.historical || passage.startUtf16 == null))) {
      throw ArgumentError('Choose a passage or an explicit recording mark.');
    }
    _transaction(
      () => _insert(
        _assistantId(meetingId, request, passage),
        meetingId,
        text,
        'assistant',
        anchor: anchor,
        citation: passage,
        passageMs: passageMs,
      ),
    );
  }

  static String _assistantId(
    String meetingId,
    String request,
    SourceRef? passage,
  ) =>
      'assistant-${sha256.convert(utf8.encode(jsonEncode([meetingId, request, passage?.toJson()])))}';

  void _insert(
    String id,
    String meetingId,
    String raw,
    String author, {
    RecordingNoteAnchor? anchor,
    SourceRef? citation,
    int? passageMs,
    bool verbatim = false,
  }) {
    final text = _text(raw, verbatim: verbatim);
    final original = _digest([
      text,
      if (author == 'user') anchor?.toJson(),
      if (author == 'user' && citation != null) citation.toJson(),
    ]);
    final prior = _db.select(
      'SELECT meeting_id, original FROM notes WHERE id=?',
      [id],
    );
    if (prior.isNotEmpty) {
      if (prior.single['meeting_id'] != meetingId ||
          prior.single['original'] != original) {
        throw StateError('This note identity was already used.');
      }
      return;
    }
    var offset = anchor?.milliseconds ?? passageMs;
    var unavailable = false;
    if (anchor != null) {
      final limits = _db.select(
        'SELECT end_frame FROM epoch_limits WHERE meeting_id=? AND epoch=? AND track=?',
        [meetingId, anchor.epoch, anchor.track],
      );
      final open = _db.select(
        'SELECT id FROM captures WHERE id=? AND ended_at IS NULL',
        [meetingId],
      ).isNotEmpty;
      unavailable = limits.isEmpty
          ? !open
          : anchor.frame > (limits.single['end_frame'] as int);
      if (unavailable) offset = null;
    }
    _db.execute(
      '''
      INSERT INTO notes(id, meeting_id, body, author, offset_ms, citation,
                        track, epoch, frame, anchor_lost, original, created_at,
                        revision, user_written)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, lower(hex(randomblob(16))), ?)
    ''',
      [
        id,
        meetingId,
        text,
        author,
        offset,
        citation == null ? null : jsonEncode(citation.toJson()),
        anchor?.track,
        anchor?.epoch,
        anchor?.frame,
        unavailable ? 1 : 0,
        original,
        _iso(DateTime.now()),
        author == 'user' ? 1 : 0,
      ],
    );
  }

  void edit(String meetingId, String id, String text) => _transaction(() {
    _edit(meetingId, id, text, userWriting: true);
    _recordNoteUiEdit(meetingId, id);
  });

  void _recordNoteUiEdit(String meetingId, String id) {
    _db.execute('INSERT OR IGNORE INTO note_ui_edits VALUES (?,?)', [
      meetingId,
      id,
    ]);
    _db.execute('UPDATE notes SET user_written=1 WHERE meeting_id=? AND id=?', [
      meetingId,
      id,
    ]);
  }

  void _edit(
    String meetingId,
    String id,
    String text, {
    required bool userWriting,
  }) {
    final body = _text(text);
    _db.execute(
      '''
      UPDATE notes SET body=?,
        revision=CASE WHEN body=? THEN revision ELSE lower(hex(randomblob(16))) END,
        user_written=CASE WHEN body<>? AND ? THEN 1 ELSE user_written END
      WHERE id=? AND meeting_id=?
      ''',
      [body, body, body, userWriting ? 1 : 0, id, meetingId],
    );
    if (_db.updatedRows != 1) throw StateError('Note is unavailable.');
  }

  static const _meetingTables = [
    ('notes', 'meeting_id'),
    ('note_corrections', 'meeting_id'),
    ('note_suggestion_revisions', 'meeting_id'),
    ('note_ui_edits', 'meeting_id'),
    ('epoch_limits', 'meeting_id'),
    ('lifecycle', 'meeting_id'),
    ('captures', 'id'),
    ('recording_transcription', 'capture_id'),
  ];

  void deleteMeeting(
    String id, {
    bool keepAudio = false,
    bool retainNotes = false,
  }) => _transaction(() {
    _db.execute('INSERT OR IGNORE INTO deleted_meetings VALUES (?)', [id]);
    if (!retainNotes) {
      _db.execute('DELETE FROM retained_note_titles WHERE meeting_id=?', [id]);
    }
    if (!keepAudio) {
      _db.execute('DELETE FROM retention_grace WHERE meeting_id=?', [id]);
      _db.execute('DELETE FROM transcribed_wavs WHERE capture_id=?', [id]);
      _db.execute('DELETE FROM damaged_recordings WHERE capture_id=?', [id]);
      _db.execute('DELETE FROM recording_retries WHERE capture_id=?', [id]);
    }
    for (final (table, column) in _meetingTables) {
      if (retainNotes &&
          const {
            'notes',
            'note_corrections',
            'note_suggestion_revisions',
            'note_ui_edits',
          }.contains(table)) {
        continue;
      }
      if (keepAudio && table == 'recording_transcription') continue;
      _db.execute('DELETE FROM $table WHERE $column=?', [id]);
    }
  });

  int get assistantNoteCount =>
      _db
              .select('SELECT count(*) AS n FROM notes WHERE user_written=0')
              .single['n']
          as int;

  Set<String> get meetingIds => {
    for (final row in _db.select(
      'SELECT id FROM captures UNION SELECT meeting_id FROM notes WHERE meeting_id NOT IN (SELECT id FROM deleted_meetings)',
    ))
      row['id'] as String,
  };

  void clearAssistantNotes() => _transaction(() {
    _db.execute('PRAGMA secure_delete = ON');
    _db.execute('DELETE FROM notes WHERE user_written=0');
    _db.execute('DELETE FROM note_suggestion_revisions');
  });

  void delete(String meetingId, String id) => _transaction(() {
    _db.execute(
      'DELETE FROM note_suggestion_revisions WHERE meeting_id=? AND note_id=?',
      [meetingId, id],
    );
    _db.execute('DELETE FROM note_ui_edits WHERE meeting_id=? AND note_id=?', [
      meetingId,
      id,
    ]);
    _db.execute('DELETE FROM notes WHERE meeting_id=? AND id=?', [
      meetingId,
      id,
    ]);
  });

  static String newUserId() =>
      'note-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

  static String _text(String raw, {bool verbatim = false}) {
    final text = verbatim ? raw : raw.trim();
    if (text.trim().isEmpty ||
        text.length > maxMeetingNoteLength ||
        text.contains('\u0000')) {
      throw ArgumentError(
        'Enter a note of 1–$maxMeetingNoteLength characters.',
      );
    }
    return text;
  }

  static String _iso(DateTime time) => time.toUtc().toIso8601String();

  static String _digest(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();

  T _transaction<T>(T Function() action) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }
}

Map<String, String> encodeNoteLink(NoteLink link) => {
  'meetingId': link.meetingId,
  'noteId': link.noteId,
};

List<NoteLink> decodeNoteLinks(Object? values) => [
  if (values is List)
    for (final value in values)
      if (value case {
        'meetingId': final String meetingId,
        'noteId': final String noteId,
      })
        (meetingId: meetingId, noteId: noteId),
];
