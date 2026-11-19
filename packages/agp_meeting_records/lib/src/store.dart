import 'dart:math' as math;

import 'package:sqlite3/sqlite3.dart';

import 'models.dart';
import 'schema.dart';

/// The SQLite records for a single library. All revision numbers are local to
/// that database. Calls are synchronous; use an owning isolate for UI workloads.
final class MeetingRecords {
  MeetingRecords._(this._db);

  factory MeetingRecords.open(String databasePath) {
    final db = sqlite3.open(databasePath);
    final store = MeetingRecords._(db);
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA synchronous = FULL');
      store._transaction(() {
        final id = db.select('PRAGMA application_id').single['application_id'];
        if (id == applicationId && db.userVersion == schemaVersion) return;
        if (id != 0 ||
            db.userVersion != 0 ||
            db
                .select(
                  "SELECT name FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'",
                )
                .isNotEmpty) {
          throw StateError('Unsupported meeting records database');
        }
        db.execute(schema);
        db.execute('PRAGMA application_id = $applicationId');
        db.userVersion = schemaVersion;
      }, write: true);
      return store;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  final Database _db;

  void close() => _db.close();

  int get revision =>
      _db
              .select(
                'SELECT COALESCE(MAX(revision), 0) AS revision FROM revisions',
              )
              .single['revision']
          as int;

  int createMeeting(String meetingId) => _transaction(() {
    _checkId(meetingId);
    final next = _next(MeetingChange.created);
    _db.execute('INSERT INTO meetings VALUES (?, ?)', [meetingId, next]);
    _invalidate(next, [meetingId]);
    return next;
  }, write: true);

  void createRecording(String recordingId, {required int durationMs}) {
    _checkId(recordingId);
    if (durationMs <= 0) throw ArgumentError.value(durationMs, 'durationMs');
    _db.execute('INSERT INTO recordings VALUES (?, ?)', [
      recordingId,
      durationMs,
    ]);
  }

  Set<String> recordingIds() => {
    for (final row in _db.select('SELECT id FROM recordings'))
      row['id'] as String,
  };

  /// Register a recording or extend its duration as more media is validated.
  /// Keep prior bounds so saved intervals remain readable after media loss.
  void extendRecording(String recordingId, {required int durationMs}) {
    _checkId(recordingId);
    if (durationMs <= 0) throw ArgumentError.value(durationMs, 'durationMs');
    _db.execute(
      'INSERT INTO recordings VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET '
      'duration_ms = MAX(recordings.duration_ms, excluded.duration_ms)',
      [recordingId, durationMs],
    );
  }

  RecordingMembership readMembership(String recordingId) {
    _duration(recordingId);
    return _membership(recordingId);
  }

  /// Atomically regroups one or more recordings. Each supplied membership uses
  /// the revision read from that recording. Changed sets share one revision.
  /// Intervals may overlap across meetings, but within one meeting they must
  /// be disjoint on the same recording.
  int replaceMemberships(Iterable<RecordingMembership> replacements) {
    final requested = replacements.toList(growable: false);
    return _transaction(() {
      final changed = <RecordingMembership>[];
      final invalidated = <String>{};
      final seen = <String>{};

      for (final replacement in requested) {
        final id = replacement.recordingId;
        if (!seen.add(id)) throw ArgumentError('Duplicate recording $id');
        final duration = _duration(id);
        final current = _membership(id);
        _expect(replacement.revision, current.revision);
        final intervals = replacement.intervals.toList()
          ..sort(_compareMembership);
        MeetingInterval? previous;
        for (final item in intervals) {
          _checkBounds(item.interval, duration);
          if (previous?.meetingId != item.meetingId) {
            _requireMeeting(item.meetingId);
          }
          if (previous != null &&
              previous.meetingId == item.meetingId &&
              previous.interval.endMs > item.interval.startMs) {
            throw ArgumentError(
              'Overlapping membership within ${item.meetingId}',
            );
          }
          previous = item;
        }
        if (_sameIntervals(current.intervals, intervals)) continue;

        changed.add(
          RecordingMembership(
            recordingId: id,
            revision: current.revision,
            intervals: intervals,
          ),
        );
        invalidated.addAll(current.intervals.map((item) => item.meetingId));
        invalidated.addAll(intervals.map((item) => item.meetingId));
      }

      if (changed.isEmpty) return revision;
      final next = _next(MeetingChange.membership);
      for (final replacement in changed) {
        final id = replacement.recordingId;
        _db.execute('INSERT INTO membership_versions VALUES (?, ?)', [
          id,
          next,
        ]);
        for (final item in replacement.intervals) {
          _db.execute(
            'INSERT INTO membership_intervals VALUES (?, ?, ?, ?, ?)',
            [
              id,
              next,
              item.meetingId,
              item.interval.startMs,
              item.interval.endMs,
            ],
          );
        }
      }
      _invalidate(next, invalidated);
      return next;
    }, write: true);
  }

  int createTrack({
    required String recordingId,
    required String trackId,
    required String label,
  }) => _transaction(() {
    _checkId(trackId);
    if (label.trim().isEmpty) throw ArgumentError.value(label, 'label');
    _duration(recordingId);
    final next = _next(MeetingChange.trackCreated);
    _db.execute('INSERT INTO tracks VALUES (?, ?, ?, ?)', [
      recordingId,
      trackId,
      label,
      next,
    ]);
    return next;
  }, write: true);

  /// Read a recording-local cluster. Supply a meeting to include its explicit
  /// person mapping and obtain the revision used by [setTrackPerson].
  SpeakerTrack readTrack(
    String recordingId,
    String trackId, {
    String? meetingId,
  }) {
    if (meetingId != null) _requireMeeting(meetingId);
    final row = _db
        .select(
          '''
      SELECT t.label, COALESCE(p.revision, t.created_revision) AS revision,
        p.person_id
      FROM tracks t
      LEFT JOIN track_people p
        ON p.recording_id = t.recording_id AND p.track_id = t.track_id
        AND p.meeting_id = ?3
      WHERE t.recording_id = ?1 AND t.track_id = ?2
      ORDER BY p.revision DESC LIMIT 1
      ''',
          [recordingId, trackId, meetingId],
        )
        .firstOrNull;
    if (row == null) throw ArgumentError('Unknown track $recordingId/$trackId');
    return (
      recordingId: recordingId,
      id: trackId,
      label: row['label'] as String,
      personId: row['person_id'] as String?,
      revision: row['revision'] as int,
    );
  }

  /// Confirm or clear a person for all spans of a recording-local cluster in
  /// this meeting. Existing mappings stay scoped to this meeting if regrouped.
  int setTrackPerson({
    required String meetingId,
    required String recordingId,
    required String trackId,
    required int expectedRevision,
    required String? personId,
  }) => _transaction(() {
    if (personId != null) _checkId(personId);
    final track = readTrack(recordingId, trackId, meetingId: meetingId);
    _expect(expectedRevision, track.revision);
    if (personId == track.personId) return track.revision;
    if (personId != null && !_hasMembership(meetingId, recordingId)) {
      throw ArgumentError(
        'Recording $recordingId is outside meeting $meetingId',
      );
    }

    final next = _next(MeetingChange.confirmedPerson);
    _db.execute('INSERT INTO track_people VALUES (?, ?, ?, ?, ?)', [
      meetingId,
      recordingId,
      trackId,
      next,
      personId,
    ]);
    final hasProjectedSpan = _db
        .select(
          '''
      SELECT 1 FROM current_membership m
      JOIN current_segments s ON s.recording_id = m.recording_id
        AND s.start_ms < m.end_ms AND m.start_ms < s.end_ms
      WHERE m.meeting_id = ? AND s.recording_id = ? AND s.track_id = ?
      LIMIT 1
      ''',
          [meetingId, recordingId, trackId],
        )
        .isNotEmpty;
    if (hasProjectedSpan) _invalidate(next, [meetingId]);
    return next;
  }, write: true);

  TranscriptSegment? readSegment(String recordingId, String segmentId) {
    final row = _db
        .select(
          '''
      SELECT * FROM segments WHERE recording_id = ? AND segment_id = ?
      ORDER BY revision DESC LIMIT 1
      ''',
          [recordingId, segmentId],
        )
        .firstOrNull;
    return row == null ? null : _segment(row);
  }

  /// Insert or correct a segment. Change trackId to reassign only this segment.
  /// Revision 0 creates a segment. A null trackId clears speaker assignment.
  int saveSegment({
    required String recordingId,
    required String segmentId,
    required int expectedRevision,
    required RecordingInterval interval,
    required String text,
    required String? trackId,
  }) => _transaction(() {
    _checkId(segmentId);
    if (text.trim().isEmpty) throw ArgumentError.value(text, 'text');
    _checkBounds(interval, _duration(recordingId));
    final current = readSegment(recordingId, segmentId);
    _expect(expectedRevision, current?.revision ?? 0);
    if (current != null &&
        current.interval == interval &&
        current.text == text &&
        current.trackId == trackId) {
      return current.revision;
    }
    if (trackId != null) readTrack(recordingId, trackId);

    final next = _next(MeetingChange.transcript);
    _db.execute('INSERT INTO segments VALUES (?, ?, ?, ?, ?, ?, ?)', [
      recordingId,
      segmentId,
      next,
      interval.startMs,
      interval.endMs,
      text,
      trackId,
    ]);
    // A correction can move evidence out of one meeting and into another.
    final invalidated = _meetingsOverlapping(recordingId, interval);
    if (current != null && current.interval != interval) {
      invalidated.addAll(_meetingsOverlapping(recordingId, current.interval));
    }
    _invalidate(next, invalidated);
    return next;
  }, write: true);

  ParticipantLink readParticipantLink({
    required String meetingId,
    required String recordingId,
    required String trackId,
  }) {
    _requireMeeting(meetingId);
    readTrack(recordingId, trackId);
    final row = _db
        .select(
          '''
      SELECT participant_id, revision FROM participant_links
      WHERE meeting_id = ? AND recording_id = ? AND track_id = ?
      ORDER BY revision DESC LIMIT 1
      ''',
          [meetingId, recordingId, trackId],
        )
        .firstOrNull;
    return (
      recordingId: recordingId,
      trackId: trackId,
      participantId: row?['participant_id'] as String?,
      revision: row?['revision'] as int? ?? 0,
    );
  }

  /// Link a recording-local track to an explicit participant in this meeting.
  /// Multiple recordings may share one participant ID. Clear with null.
  int setParticipantLink({
    required String meetingId,
    required String recordingId,
    required String trackId,
    required int expectedRevision,
    required String? participantId,
  }) => _transaction(() {
    if (participantId != null) _checkId(participantId);
    final current = readParticipantLink(
      meetingId: meetingId,
      recordingId: recordingId,
      trackId: trackId,
    );
    _expect(expectedRevision, current.revision);
    if (current.participantId == participantId) return current.revision;
    final isMember = _hasMembership(meetingId, recordingId);
    if (participantId != null && !isMember) {
      throw ArgumentError(
        'Recording $recordingId is outside meeting $meetingId',
      );
    }

    final next = _next(MeetingChange.participant);
    _db.execute('INSERT INTO participant_links VALUES (?, ?, ?, ?, ?)', [
      meetingId,
      recordingId,
      trackId,
      next,
      participantId,
    ]);
    if (isMember) _invalidate(next, [meetingId]);
    return next;
  }, write: true);

  /// Read the complete meeting view at a committed database revision.
  MeetingSnapshot readMeeting(String meetingId, {int? asOfRevision}) =>
      _transaction(() {
        final cutoff = asOfRevision ?? revision;
        _checkRevision(cutoff);
        final created = _requireMeeting(meetingId);
        if (cutoff < created) {
          throw ArgumentError(
            'Meeting $meetingId did not exist at revision $cutoff',
          );
        }
        final arguments = [meetingId, cutoff];
        final recordings = _db.select('''
          $_meetingMembership
          SELECT * FROM membership ORDER BY recording_id, start_ms
          ''', arguments);
        final segments = _db.select('''
          $_meetingMembership
          SELECT s.*, m.start_ms AS member_start_ms, m.end_ms AS member_end_ms,
            t.label, p.person_id,
            COALESCE(p.revision, t.created_revision) AS track_revision,
            l.participant_id, l.revision AS participant_revision
          FROM membership m
          JOIN segments s
            ON s.recording_id = m.recording_id
            AND s.start_ms < m.end_ms AND m.start_ms < s.end_ms
            AND s.revision = (SELECT MAX(v.revision) FROM segments v
              WHERE v.recording_id = s.recording_id AND v.segment_id = s.segment_id
                AND v.revision <= ?2)
          LEFT JOIN tracks t
            ON t.recording_id = s.recording_id AND t.track_id = s.track_id
          LEFT JOIN track_people p
            ON p.meeting_id = ?1 AND p.recording_id = s.recording_id
            AND p.track_id = s.track_id
            AND p.revision = (SELECT MAX(v.revision) FROM track_people v
              WHERE v.meeting_id = ?1 AND v.recording_id = s.recording_id
                AND v.track_id = s.track_id AND v.revision <= ?2)
          LEFT JOIN participant_links l
            ON l.meeting_id = ?1 AND l.recording_id = s.recording_id
            AND l.track_id = s.track_id
            AND l.revision = (SELECT MAX(v.revision) FROM participant_links v
              WHERE v.meeting_id = ?1 AND v.recording_id = s.recording_id
                AND v.track_id = s.track_id AND v.revision <= ?2)
          ORDER BY s.recording_id, m.start_ms, s.start_ms, s.segment_id
          ''', arguments);
        final links = _db.select('''
          $_meetingMembership
          SELECT l.* FROM participant_links l
          WHERE l.meeting_id = ?1 AND l.participant_id IS NOT NULL
            AND l.revision = (SELECT MAX(v.revision) FROM participant_links v
              WHERE v.meeting_id = l.meeting_id AND v.recording_id = l.recording_id
                AND v.track_id = l.track_id AND v.revision <= ?2)
            AND EXISTS (SELECT 1 FROM membership m WHERE m.recording_id = l.recording_id)
          ORDER BY l.participant_id, l.recording_id, l.track_id
          ''', arguments);
        final latest =
            _db.select('''
          SELECT MAX(revision) AS revision FROM invalidations
          WHERE meeting_id = ? AND revision <= ?
          ''', arguments).single['revision']
                as int;

        return MeetingSnapshot(
          meetingId: meetingId,
          revision: latest,
          recordings: recordings.map(
            (row) => (
              recordingId: row['recording_id'] as String,
              membershipRevision: row['revision'] as int,
              interval: _interval(row),
            ),
          ),
          segments: segments.map(_meetingSegment),
          participantLinks: links.map(
            (row) => (
              recordingId: row['recording_id'] as String,
              trackId: row['track_id'] as String,
              participantId: row['participant_id'] as String,
              revision: row['revision'] as int,
            ),
          ),
        );
      });

  /// Durable feed ordered by revision and then meeting ID. Process all entries
  /// for a revision before advancing a persisted consumer cursor.
  List<MeetingInvalidation> invalidationsSince(int afterRevision) =>
      _transaction(() {
        _checkRevision(afterRevision);
        return _db
            .select(
              '''
          SELECT i.meeting_id, i.revision, r.change FROM invalidations i
          JOIN revisions r USING (revision)
          WHERE i.revision > ? ORDER BY i.revision, i.meeting_id
          ''',
              [afterRevision],
            )
            .map(
              (row) => (
                meetingId: row['meeting_id'] as String,
                revision: row['revision'] as int,
                change: MeetingChange.values.byName(row['change'] as String),
              ),
            )
            .toList(growable: false);
      });

  T _transaction<T>(T Function() operation, {bool write = false}) {
    _db.execute(write ? 'BEGIN IMMEDIATE' : 'BEGIN');
    try {
      final result = operation();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  int _next(MeetingChange change) {
    _db.execute('INSERT INTO revisions (change) VALUES (?)', [change.name]);
    return _db.lastInsertRowId;
  }

  void _invalidate(int revision, Iterable<String> meetings) {
    for (final meetingId in meetings) {
      _db.execute('INSERT INTO invalidations VALUES (?, ?)', [
        revision,
        meetingId,
      ]);
    }
  }

  int _duration(String recordingId) {
    final row = _db.select('SELECT duration_ms FROM recordings WHERE id = ?', [
      recordingId,
    ]).firstOrNull;
    if (row == null) throw ArgumentError('Unknown recording $recordingId');
    return row['duration_ms'] as int;
  }

  int _requireMeeting(String meetingId) {
    final row = _db.select('SELECT revision FROM meetings WHERE id = ?', [
      meetingId,
    ]).firstOrNull;
    if (row == null) throw ArgumentError('Unknown meeting $meetingId');
    return row['revision'] as int;
  }

  bool _hasMembership(String meetingId, String recordingId) => _db
      .select(
        '''
    SELECT 1 FROM current_membership WHERE meeting_id = ? AND recording_id = ?
    LIMIT 1
    ''',
        [meetingId, recordingId],
      )
      .isNotEmpty;

  RecordingMembership _membership(String recordingId) {
    final rows = _db.select(
      '''
      SELECT v.revision, m.meeting_id, m.start_ms, m.end_ms
      FROM membership_versions v
      LEFT JOIN membership_intervals m USING (recording_id, revision)
      WHERE v.recording_id = ?1 AND v.revision = (
        SELECT MAX(revision) FROM membership_versions WHERE recording_id = ?1
      )
      ORDER BY m.meeting_id, m.start_ms
      ''',
      [recordingId],
    );
    return RecordingMembership(
      recordingId: recordingId,
      revision: rows.firstOrNull?['revision'] as int? ?? 0,
      intervals: rows
          .where((row) => row['meeting_id'] != null)
          .map(
            (row) => (
              meetingId: row['meeting_id'] as String,
              interval: _interval(row),
            ),
          ),
    );
  }

  Set<String> _meetingsOverlapping(
    String recordingId,
    RecordingInterval interval,
  ) => _db
      .select(
        '''
    SELECT DISTINCT meeting_id FROM current_membership
    WHERE recording_id = ? AND start_ms < ? AND ? < end_ms
    ''',
        [recordingId, interval.endMs, interval.startMs],
      )
      .map((row) => row['meeting_id'] as String)
      .toSet();

  void _checkRevision(int cutoff) {
    final latest = revision;
    RangeError.checkValueInInterval(cutoff, 0, latest, 'revision');
  }
}

const _meetingMembership = '''
  WITH membership AS (
    SELECT m.* FROM membership_intervals m
    WHERE m.meeting_id = ?1 AND m.revision = (
      SELECT MAX(v.revision) FROM membership_versions v
      WHERE v.recording_id = m.recording_id AND v.revision <= ?2
    )
  )
''';

void _checkId(String id) {
  if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
}

void _checkBounds(RecordingInterval interval, int duration) {
  if (interval.endMs > duration) {
    throw RangeError.range(interval.endMs, 0, duration, 'endMs');
  }
}

void _expect(int expected, int actual) {
  if (expected != actual) throw RevisionConflict(expected, actual);
}

int _compareMembership(MeetingInterval a, MeetingInterval b) {
  final meetingOrder = a.meetingId.compareTo(b.meetingId);
  if (meetingOrder != 0) return meetingOrder;
  return a.interval.startMs.compareTo(b.interval.startMs);
}

bool _sameIntervals(List<MeetingInterval> a, List<MeetingInterval> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

RecordingInterval _interval(Row row) =>
    RecordingInterval(row['start_ms'] as int, row['end_ms'] as int);

TranscriptSegment _segment(Row row) => (
  recordingId: row['recording_id'] as String,
  id: row['segment_id'] as String,
  revision: row['revision'] as int,
  interval: _interval(row),
  text: row['text'] as String,
  trackId: row['track_id'] as String?,
);

MeetingSegment _meetingSegment(Row row) {
  final source = _segment(row);
  final trackId = source.trackId;
  return (
    source: source,
    coverage: RecordingInterval(
      math.max(source.interval.startMs, row['member_start_ms'] as int),
      math.min(source.interval.endMs, row['member_end_ms'] as int),
    ),
    track: trackId == null
        ? null
        : (
            recordingId: source.recordingId,
            id: trackId,
            label: row['label'] as String,
            personId: row['person_id'] as String?,
            revision: row['track_revision'] as int,
          ),
    participantId: row['participant_id'] as String?,
    participantRevision: row['participant_revision'] as int? ?? 0,
  );
}
