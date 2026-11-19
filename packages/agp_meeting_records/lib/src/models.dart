/// A half-open range on one recording's timeline, measured in milliseconds.
final class RecordingInterval {
  RecordingInterval(this.startMs, this.endMs) {
    if (startMs < 0 || endMs <= startMs) {
      throw ArgumentError('Expected 0 <= startMs < endMs');
    }
  }

  final int startMs;
  final int endMs;

  @override
  bool operator ==(Object other) =>
      other is RecordingInterval &&
      startMs == other.startMs &&
      endMs == other.endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);
}

typedef MeetingInterval = ({String meetingId, RecordingInterval interval});

/// Replaces the entire membership of one recording. Revision 0 means it has
/// never been grouped. An empty list removes all of its memberships.
final class RecordingMembership {
  RecordingMembership({
    required this.recordingId,
    required this.revision,
    required Iterable<MeetingInterval> intervals,
  }) : intervals = List.unmodifiable(intervals);

  final String recordingId;
  final int revision;
  final List<MeetingInterval> intervals;
}

typedef RecordingSlice = ({
  String recordingId,
  int membershipRevision,
  RecordingInterval interval,
});

/// The cluster ID and label are recording-local. Any personId and its revision
/// belong to the meeting in which the track was read. A null personId is unknown.
typedef SpeakerTrack = ({
  String recordingId,
  String id,
  String label,
  String? personId,
  int revision,
});

/// The segment's full source span and text, with a nullable local speaker track.
typedef TranscriptSegment = ({
  String recordingId,
  String id,
  int revision,
  RecordingInterval interval,
  String text,
  String? trackId,
});

/// Tracks linked to the same participant ID in one meeting are associated,
/// even if they come from different recordings. Participant IDs are local to
/// that meeting and do not establish a confirmed person identity.
typedef ParticipantLink = ({
  String recordingId,
  String trackId,
  String? participantId,
  int revision,
});

/// A segment projected onto a member interval. Text remains the complete source
/// segment. The coverage field identifies the part of the timing inside the meeting.
typedef MeetingSegment = ({
  TranscriptSegment source,
  RecordingInterval coverage,
  SpeakerTrack? track,
  String? participantId,
  int participantRevision,
});

final class MeetingSnapshot {
  MeetingSnapshot({
    required this.meetingId,
    required this.revision,
    required Iterable<RecordingSlice> recordings,
    required Iterable<MeetingSegment> segments,
    required Iterable<ParticipantLink> participantLinks,
  }) : recordings = List.unmodifiable(recordings),
       segments = List.unmodifiable(segments),
       participantLinks = List.unmodifiable(participantLinks);

  final String meetingId;

  /// Changes when this meeting's membership or projected evidence changes.
  final int revision;
  final List<RecordingSlice> recordings;
  final List<MeetingSegment> segments;
  final List<ParticipantLink> participantLinks;
}

enum MeetingChange {
  created,
  membership,
  transcript,
  trackCreated,
  confirmedPerson,
  participant,
}

typedef MeetingInvalidation = ({
  String meetingId,
  int revision,
  MeetingChange change,
});

/// The caller edited an older version of a record.
final class RevisionConflict implements Exception {
  const RevisionConflict(this.expected, this.actual);

  final int expected;
  final int actual;

  @override
  String toString() => 'Expected revision $expected, found $actual';
}
