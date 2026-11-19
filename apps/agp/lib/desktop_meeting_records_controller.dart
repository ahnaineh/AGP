import 'dart:io';
import 'dart:isolate';

import 'package:agp_media/agp_media.dart';
import 'package:agp_meeting_records/agp_meeting_records.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

typedef InspectMeetingMedia = Future<List<RecoveryEntry>> Function();

/// One finalized WAV, with an independent timeline starting at its first frame.
final class FinalizedMeetingRecording {
  const FinalizedMeetingRecording._(this.spec, this.durationMs);

  final SegmentSpec spec;
  final int durationMs;

  String get id => spec.identity;
  String get name => spec.relativePath;

  static FinalizedMeetingRecording? fromEntry(RecoveryEntry entry) {
    final frames = entry.frames;
    if ((entry.state != RecoveryState.ready &&
            entry.state != RecoveryState.recovered) ||
        frames == null ||
        frames <= 0) {
      return null;
    }

    // Round up to keep the final fractional millisecond in the usable range.
    final rate = entry.spec.format.sampleRate;
    return FinalizedMeetingRecording._(
      entry.spec,
      (frames * 1000 + rate - 1) ~/ rate,
    );
  }
}

/// Adapts the capture host's reconciled inventory to the versioned store.
/// Media remains owned by the capture host. Each store operation owns its
/// SQLite connection on a worker isolate and closes it before returning.
final class DesktopMeetingRecordsController {
  DesktopMeetingRecordsController({
    required Directory workspace,
    required this.inspectMedia,
  }) : databasePath = p.join(workspace.path, 'meeting-records-v1.sqlite');

  final String databasePath;
  final InspectMeetingMedia inspectMedia;

  Future<List<FinalizedMeetingRecording>> recordings() async =>
      (await inspectMedia())
          .map(FinalizedMeetingRecording.fromEntry)
          .nonNulls
          .toList(growable: false);

  Future<List<String>> meetingIds() => _withStore(
    databasePath,
    (store) => store
        .invalidationsSince(0)
        .where((entry) => entry.change == MeetingChange.created)
        .map((entry) => entry.meetingId)
        .toList(growable: false)
        .reversed
        .toList(growable: false),
  );

  Future<void> createMeeting(String name) => _withStore(databasePath, (store) {
    final id = name.trim();
    if (id.isEmpty || id.length > 100) {
      throw ArgumentError('Enter a meeting name of 1 to 100 characters.');
    }
    try {
      store.createMeeting(id);
    } on SqliteException catch (error) {
      if (error.resultCode != SqlError.SQLITE_CONSTRAINT) rethrow;
      throw ArgumentError('A meeting named "$id" already exists.');
    }
  });

  Future<MeetingSnapshot> meeting(String id) =>
      _withStore(databasePath, (store) => store.readMeeting(id));

  Future<RecordingMembership> membership(String recordingId) =>
      _withStore(databasePath, (store) => _membership(store, recordingId));

  /// Edits only this meeting's intervals and preserves other memberships.
  Future<void> saveIntervals({
    required String meetingId,
    required FinalizedMeetingRecording recording,
    required int expectedRevision,
    required List<RecordingInterval> intervals,
  }) => _withStore(databasePath, (store) {
    final ordered = intervals.toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    var previousEnd = 0;
    for (final interval in ordered) {
      if (interval.endMs > recording.durationMs) {
        throw ArgumentError('Each interval must end within the recording.');
      }
      if (interval.startMs < previousEnd) {
        throw ArgumentError('Intervals in this meeting must not overlap.');
      }
      previousEnd = interval.endMs;
    }
    if (ordered.isNotEmpty) _registerRecording(store, recording);
    _replaceIntervals(
      store,
      meetingId,
      recording.id,
      expectedRevision,
      ordered,
    );
  });

  /// Enables removing an existing membership even when its WAV is unavailable.
  Future<void> removeRecording({
    required String meetingId,
    required String recordingId,
    required int expectedRevision,
  }) => _withStore(
    databasePath,
    (store) => _replaceIntervals(
      store,
      meetingId,
      recordingId,
      expectedRevision,
      const [],
    ),
  );

  Future<void> reassignSpan(TranscriptSegment source, String? localTrackId) =>
      _withStore(databasePath, (store) {
        final current = store.readSegment(source.recordingId, source.id);
        if (current == null) {
          throw ArgumentError('This transcript span is no longer available.');
        }
        if (source.revision != current.revision) {
          throw RevisionConflict(source.revision, current.revision);
        }
        store.saveSegment(
          recordingId: source.recordingId,
          segmentId: source.id,
          expectedRevision: source.revision,
          interval: current.interval,
          text: current.text,
          trackId: localTrackId,
        );
      });

  Future<void> setClusterPerson(
    String meetingId,
    SpeakerTrack localTrack,
    String? confirmedName,
  ) => _withStore(databasePath, (store) {
    store.setTrackPerson(
      meetingId: meetingId,
      recordingId: localTrack.recordingId,
      trackId: localTrack.id,
      expectedRevision: localTrack.revision,
      personId: confirmedName,
    );
  });
}

Future<T> _withStore<T>(
  String path,
  T Function(MeetingRecords store) operation,
) => Isolate.run(() {
  final store = MeetingRecords.open(path);
  try {
    return operation(store);
  } finally {
    store.close();
  }
});

RecordingMembership? _registeredMembership(
  MeetingRecords store,
  String recordingId,
) {
  try {
    return store.readMembership(recordingId);
  } on ArgumentError {
    // readMembership raises ArgumentError for an unregistered recording ID.
    return null;
  }
}

RecordingMembership _membership(MeetingRecords store, String recordingId) =>
    _registeredMembership(store, recordingId) ??
    RecordingMembership(recordingId: recordingId, revision: 0, intervals: []);

void _registerRecording(
  MeetingRecords store,
  FinalizedMeetingRecording recording,
) {
  if (_registeredMembership(store, recording.id) != null) return;
  try {
    store.createRecording(recording.id, durationMs: recording.durationMs);
  } on SqliteException catch (error) {
    // Another writer may register the same immutable asset between the read
    // and insert. The membership write still checks its own revision.
    if (error.resultCode != SqlError.SQLITE_CONSTRAINT ||
        _registeredMembership(store, recording.id) == null) {
      rethrow;
    }
  }
}

void _replaceIntervals(
  MeetingRecords store,
  String meetingId,
  String recordingId,
  int expectedRevision,
  List<RecordingInterval> intervals,
) {
  final current = _membership(store, recordingId);
  if (current.revision != expectedRevision) {
    throw RevisionConflict(expectedRevision, current.revision);
  }
  if (current.revision == 0 && intervals.isEmpty) return;

  store.replaceMemberships([
    RecordingMembership(
      recordingId: recordingId,
      revision: expectedRevision,
      intervals: [
        ...current.intervals.where((item) => item.meetingId != meetingId),
        for (final interval in intervals)
          (meetingId: meetingId, interval: interval),
      ],
    ),
  ]);
}
