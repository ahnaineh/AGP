import 'dart:io';

import 'package:agp_meeting_records/agp_meeting_records.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late String path;
  late MeetingRecords store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('agp-meeting-records-');
    path = directory.uri.resolve('meetings.sqlite').toFilePath();
    store = MeetingRecords.open(path);
  });

  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  void reopen() {
    store.close();
    store = MeetingRecords.open(path);
  }

  test('persists multiple recording timelines and historical membership', () {
    store.createMeeting('planning');
    store.createRecording('mic', durationMs: 1000);
    store.createRecording('system', durationMs: 1000);
    final micSlices = [slice('planning', 200, 300), slice('planning', 0, 100)];
    final grouped = store.replaceMemberships([
      membership('mic', 0, micSlices),
      membership('system', 0, [slice('planning', 0, 1000)]),
    ]);
    saveSpan(store, 'mic', 'span', start: 90, end: 210);
    saveSpan(store, 'mic', 'outside', start: 100, end: 200);
    final transcript = saveSpan(store, 'system', 'span');

    reopen();

    final read = store.readMeeting('planning');
    expect(read.revision, transcript);
    expect(read.recordings.map((item) => item.recordingId), [
      'mic',
      'mic',
      'system',
    ]);
    expect(read.recordings.map((item) => item.membershipRevision), [
      grouped,
      grouped,
      grouped,
    ]);
    expect(read.segments.map((item) => item.source.id), [
      'span',
      'span',
      'span',
    ]);
    expect(read.segments.map((item) => item.source.recordingId), [
      'mic',
      'mic',
      'system',
    ]);
    expect(read.segments.map((item) => item.coverage), [
      RecordingInterval(90, 100),
      RecordingInterval(200, 210),
      RecordingInterval(0, 100),
    ]);
    expect(read.segments.first.source.interval, RecordingInterval(90, 210));
    expect(read.segments.first.source.text, 'span');
    expect(read.segments.first.track, isNull);
    expect(
      store.replaceMemberships([membership('mic', grouped, micSlices)]),
      transcript,
    );

    final detached = store.replaceMemberships([membership('mic', grouped, [])]);
    reopen();
    expect(store.readMembership('mic').revision, detached);
    expect(store.readMembership('mic').intervals, isEmpty);
    expect(
      store.readMeeting('planning').recordings.single.recordingId,
      'system',
    );
    final past = store.readMeeting('planning', asOfRevision: transcript);
    expect(past.recordings, read.recordings);
    expect(past.segments, read.segments);
  });

  test('a span correction persists independently of a cluster mapping', () {
    store.createMeeting('planning');
    store.createRecording('mic', durationMs: 1000);
    store.replaceMemberships([
      membership('mic', 0, [slice('planning', 0, 1000)]),
    ]);
    final cluster = addTrack(store, 'mic', 'a');
    addTrack(store, 'mic', 'b');
    final first = saveSpan(store, 'mic', 'first', track: 'a');
    final other = saveSpan(
      store,
      'mic',
      'other',
      track: 'a',
      start: 100,
      end: 200,
    );

    final mapped = store.setTrackPerson(
      meetingId: 'planning',
      recordingId: 'mic',
      trackId: 'a',
      expectedRevision: cluster,
      personId: 'alex',
    );
    final mappedSnapshot = store.readMeeting('planning');
    expect(mappedSnapshot.segments.map((span) => span.track?.personId), [
      'alex',
      'alex',
    ]);
    expect(mappedSnapshot.segments.map((span) => span.source.revision), [
      first,
      other,
    ]);
    final corrected = saveSpan(
      store,
      'mic',
      'first',
      expected: first,
      track: 'b',
    );
    expect(
      () => saveSpan(store, 'mic', 'first', expected: first, track: 'a'),
      throwsA(isA<RevisionConflict>()),
    );
    expect(store.revision, corrected);

    reopen();
    final spans = store.readMeeting('planning').segments;
    expect(spans.map((span) => span.source.trackId), ['b', 'a']);
    expect(spans.map((span) => span.source.revision), [corrected, other]);
    expect(spans.map((span) => span.track?.personId), [null, 'alex']);
    expect(store.readTrack('mic', 'a', meetingId: 'planning').revision, mapped);
    expect(
      store.readMeeting('planning', asOfRevision: mapped).segments,
      mappedSnapshot.segments,
    );
    expect(
      store
          .readMeeting('planning', asOfRevision: other)
          .segments
          .map((span) => span.track?.personId),
      [null, null],
    );
    expect(store.invalidationsSince(other).map((entry) => entry.change), [
      MeetingChange.confirmedPerson,
      MeetingChange.transcript,
    ]);

    saveSpan(store, 'mic', 'first', expected: corrected);
    store.setTrackPerson(
      meetingId: 'planning',
      recordingId: 'mic',
      trackId: 'a',
      expectedRevision: mapped,
      personId: null,
    );
    final cleared = store.readMeeting('planning').segments;
    expect(cleared.first.track, isNull);
    expect(cleared.last.track?.id, 'a');
    expect(cleared.last.track?.personId, isNull);
  });

  test('an overlapping or regrouped meeting gains no speaker identity', () {
    store.createMeeting('planning');
    store.createMeeting('review');
    store.createRecording('mic', durationMs: 1000);
    store.createRecording('system', durationMs: 1000);
    final grouped = store.replaceMemberships([
      membership('mic', 0, [
        slice('planning', 0, 1000),
        slice('review', 0, 1000),
      ]),
      membership('system', 0, [slice('planning', 0, 1000)]),
    ]);
    final cluster = addTrack(store, 'mic', 'a');
    addTrack(store, 'system', 'a');
    saveSpan(store, 'mic', 'first', track: 'a');
    saveSpan(store, 'system', 'first', track: 'a');
    final reviewRevision = store.readMeeting('review').revision;
    final mapped = store.setTrackPerson(
      meetingId: 'planning',
      recordingId: 'mic',
      trackId: 'a',
      expectedRevision: cluster,
      personId: 'alex',
    );
    expect(store.invalidationsSince(mapped - 1).single.meetingId, 'planning');
    expect(store.readTrack('mic', 'a').personId, isNull);
    expect(store.readMeeting('review').revision, reviewRevision);
    expect(store.readMeeting('review').segments.single.track?.personId, isNull);
    expect(
      store
          .readMeeting('planning')
          .segments
          .map((span) => span.track?.personId),
      ['alex', null],
    );

    for (final recording in ['mic', 'system']) {
      store.setParticipantLink(
        meetingId: 'planning',
        recordingId: recording,
        trackId: 'a',
        expectedRevision: 0,
        participantId: 'participant-1',
      );
    }
    final linked = store.revision;
    store.replaceMemberships([
      membership('mic', grouped, [slice('review', 0, 1000)]),
    ]);
    reopen();

    final planning = store.readMeeting('planning', asOfRevision: linked);
    expect(planning.participantLinks.map((link) => link.recordingId), [
      'mic',
      'system',
    ]);
    expect(planning.segments.map((span) => span.participantId), [
      'participant-1',
      'participant-1',
    ]);
    expect(planning.segments.last.track?.personId, isNull);
    expect(
      store.readMeeting('planning').participantLinks.single.recordingId,
      'system',
    );
    final review = store.readMeeting('review');
    expect(review.participantLinks, isEmpty);
    expect(review.segments.single.participantId, isNull);
    expect(review.segments.single.track?.personId, isNull);

    store.setTrackPerson(
      meetingId: 'review',
      recordingId: 'mic',
      trackId: 'a',
      expectedRevision: cluster,
      personId: 'blair',
    );
    expect(
      store.readMeeting('review').segments.single.track?.personId,
      'blair',
    );
    expect(store.readTrack('mic', 'a', meetingId: 'planning').personId, 'alex');
  });

  test('moving a span invalidates both affected meetings', () {
    store.createMeeting('left');
    store.createMeeting('right');
    store.createRecording('mic', durationMs: 200);
    store.replaceMemberships([
      membership('mic', 0, [slice('left', 0, 100), slice('right', 100, 200)]),
    ]);
    final first = saveSpan(store, 'mic', 'span');
    final moved = saveSpan(
      store,
      'mic',
      'span',
      expected: first,
      start: 100,
      end: 200,
    );
    expect(store.readMeeting('left').segments, isEmpty);
    expect(store.readMeeting('right').segments.single.source.revision, moved);
    expect(
      store.readMeeting('left', asOfRevision: first).segments.single.source.id,
      'span',
    );
    expect(store.invalidationsSince(first), [
      (meetingId: 'left', revision: moved, change: MeetingChange.transcript),
      (meetingId: 'right', revision: moved, change: MeetingChange.transcript),
    ]);
  });

  test(
    'rejects stale and invalid membership batches without partial writes',
    () {
      store.createMeeting('planning');
      store.createRecording('mic', durationMs: 200);
      store.createRecording('system', durationMs: 200);
      final secondConnection = MeetingRecords.open(path);
      addTearDown(secondConnection.close);
      final stale = store.readMembership('system');
      final grouped = secondConnection.replaceMemberships([
        membership('system', stale.revision, [slice('planning', 0, 200)]),
      ]);

      final mic = membership('mic', 0, [slice('planning', 0, 200)]);
      expect(
        () => store.replaceMemberships([mic, stale]),
        throwsA(
          isA<RevisionConflict>().having(
            (error) => error.actual,
            'actual',
            grouped,
          ),
        ),
      );
      expect(
        () => store.replaceMemberships([
          mic,
          membership('system', grouped, [
            slice('planning', 0, 110),
            slice('planning', 100, 200),
          ]),
        ]),
        throwsArgumentError,
      );
      expect(store.readMembership('mic').revision, 0);
      expect(store.readMembership('system').revision, grouped);
      expect(store.revision, grouped);
      expect(store.invalidationsSince(grouped), isEmpty);

      expect(
        () => store.createMeeting('planning'),
        throwsA(isA<SqliteException>()),
      );
      expect(store.revision, grouped);
      expect(store.replaceMemberships([mic]), greaterThan(grouped));
    },
  );

  test('rejects nonmember identities and tracks from another recording', () {
    store.createMeeting('planning');
    store.createRecording('mic', durationMs: 100);
    store.createRecording('system', durationMs: 100);
    final cluster = addTrack(store, 'mic', 'a');
    expect(
      () => store.setTrackPerson(
        meetingId: 'planning',
        recordingId: 'mic',
        trackId: 'a',
        expectedRevision: cluster,
        personId: 'alex',
      ),
      throwsArgumentError,
    );
    expect(
      () => saveSpan(store, 'system', 'span', track: 'a'),
      throwsArgumentError,
    );
    expect(() => saveSpan(store, 'mic', 'span', end: 101), throwsRangeError);
    expect(store.readSegment('system', 'span'), isNull);
    expect(store.revision, cluster);
  });

  test('refuses a foreign database without writing its schema', () {
    final foreignPath = directory.uri.resolve('foreign.sqlite').toFilePath();
    final foreign = sqlite3.open(foreignPath);
    foreign.execute('CREATE TABLE other (value INTEGER)');
    foreign.close();
    final before = File(foreignPath).readAsBytesSync();
    expect(() => MeetingRecords.open(foreignPath), throwsStateError);
    expect(File(foreignPath).readAsBytesSync(), before);
  });
}

MeetingInterval slice(String meetingId, int start, int end) =>
    (meetingId: meetingId, interval: RecordingInterval(start, end));

RecordingMembership membership(
  String recordingId,
  int revision,
  List<MeetingInterval> slices,
) => RecordingMembership(
  recordingId: recordingId,
  revision: revision,
  intervals: slices,
);

int addTrack(MeetingRecords store, String recording, String id) => store
    .createTrack(recordingId: recording, trackId: id, label: 'Speaker $id');

int saveSpan(
  MeetingRecords store,
  String recording,
  String id, {
  String? track,
  int expected = 0,
  int start = 0,
  int end = 100,
}) => store.saveSegment(
  recordingId: recording,
  segmentId: id,
  expectedRevision: expected,
  interval: RecordingInterval(start, end),
  text: id,
  trackId: track,
);
