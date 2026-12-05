import 'dart:io';

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_meeting_records.dart';
import 'package:agp/desktop_workspace.dart';
import 'package:agp/desktop_meeting_records_controller.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_meeting_records/agp_meeting_records.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../tool/fixtures/organizer_media.dart';

void main() {
  late Directory workspace;
  late Directory media;
  late DesktopMeetingRecordsController controller;
  late SegmentSpec mic;
  late SegmentSpec output;
  late SegmentSpec interrupted;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp(
      'agp-organizer-fixtures-',
    );
    media = Directory(p.join(workspace.path, 'media'));
    controller = DesktopMeetingRecordsController(
      workspace: workspace,
      inspectMedia: () => _inventory(media),
    );
    mic = _spec('mic', 0);
    output = _spec('output', 16000);
    interrupted = _spec('other', 0);
    final library = await MediaLibrary.open(libraryRoot: media);
    try {
      await _write(library, mic, 8000);
      await _write(library, output, 16001);
      final partial = await library.begin(interrupted);
      await partial.write(Uint8List(200));
      await partial.abandon();
    } finally {
      await library.close();
    }
  });

  tearDown(() async => workspace.delete(recursive: true));

  test(
    'reopens grouped media and isolates source and cluster corrections',
    () async {
      final catalog = await controller.recordings();
      expect(catalog.map((item) => item.id), [mic.identity, output.identity]);
      expect(catalog.map((item) => item.durationMs), [1000, 2001]);
      final microphone = catalog.first;
      final playback = catalog.last;

      await controller.createMeeting('Planning');
      await controller.createMeeting('Review');
      await expectLater(
        controller.createMeeting(' Planning '),
        throwsArgumentError,
      );

      await controller.saveIntervals(
        meetingId: 'Planning',
        recording: microphone,
        expectedRevision: 0,
        intervals: [RecordingInterval(300, 700), RecordingInterval(0, 200)],
      );
      await controller.saveIntervals(
        meetingId: 'Planning',
        recording: playback,
        expectedRevision: 0,
        intervals: [RecordingInterval(0, 1000)],
      );
      final initialMic = await controller.membership(mic.identity);
      await controller.saveIntervals(
        meetingId: 'Review',
        recording: microphone,
        expectedRevision: initialMic.revision,
        intervals: [RecordingInterval(0, 700)],
      );
      await expectLater(
        controller.saveIntervals(
          meetingId: 'Planning',
          recording: microphone,
          expectedRevision: initialMic.revision,
          intervals: [RecordingInterval(0, 600)],
        ),
        throwsA(isA<RevisionConflict>()),
      );
      expect((await controller.meeting('Planning')).segments, isEmpty);

      _seedSpeakers(controller, mic: mic.identity, output: output.identity);
      controller = DesktopMeetingRecordsController(
        workspace: workspace,
        inspectMedia: () => _inventory(media),
      );
      expect(await controller.meetingIds(), ['Review', 'Planning']);
      final planning = await controller.meeting('Planning');
      expect(
        planning.recordings.map((slice) => (slice.recordingId, slice.interval)),
        [
          (mic.identity, RecordingInterval(0, 200)),
          (mic.identity, RecordingInterval(300, 700)),
          (output.identity, RecordingInterval(0, 1000)),
        ],
      );
      final copies = planning.segments
          .where(
            (span) =>
                span.source.recordingId == mic.identity &&
                span.source.id == 'shared',
          )
          .toList();
      expect(copies.map((span) => span.coverage), [
        RecordingInterval(100, 200),
        RecordingInterval(300, 320),
      ]);
      final source = copies.first.source;
      final otherBefore = planning.segments
          .singleWhere((span) => span.source.id == 'peer')
          .source;
      final remoteBefore = planning.segments.singleWhere(
        (span) => span.source.recordingId == output.identity,
      );

      await controller.setClusterPerson(
        'Planning',
        copies.first.track!,
        'Alex',
      );
      final named = await controller.meeting('Planning');
      expect(named.segments.map((span) => span.track?.personId), [
        'Alex',
        'Alex',
        'Alex',
        null,
      ]);
      final review = await controller.meeting('Review');
      expect(
        review.segments.every((span) => span.track?.personId == null),
        isTrue,
      );
      await controller.setClusterPerson(
        'Review',
        review.segments.first.track!,
        'Sam',
      );
      await expectLater(
        controller.reassignSpan(remoteBefore.source, 'b'),
        throwsArgumentError,
      );

      // The destination is a real local track that has no spans yet.
      await controller.reassignSpan(source, 'b');
      final corrected = await controller.meeting('Planning');
      expect(
        corrected.segments
            .where(
              (span) =>
                  span.source.id == 'shared' &&
                  span.source.recordingId == mic.identity,
            )
            .map((span) => span.track?.id),
        ['b', 'b'],
      );
      await expectLater(
        controller.reassignSpan(source, null),
        throwsA(isA<RevisionConflict>()),
      );
      await controller.setClusterPerson(
        'Planning',
        corrected.segments
            .singleWhere((span) => span.source.id == 'peer')
            .track!,
        null,
      );

      final reopened = MeetingRecords.open(controller.databasePath);
      try {
        final correctedSource = reopened.readSegment(mic.identity, 'shared')!;
        expect(correctedSource.trackId, 'b');
        expect(correctedSource.text, source.text);
        expect(correctedSource.interval, source.interval);
        expect(reopened.readSegment(mic.identity, 'peer'), otherBefore);
        expect(
          reopened.readSegment(output.identity, 'shared'),
          remoteBefore.source,
        );
        expect(
          reopened.readTrack(mic.identity, 'a', meetingId: 'Planning').personId,
          isNull,
        );
        expect(
          reopened.readTrack(mic.identity, 'a', meetingId: 'Review').personId,
          'Sam',
        );
        expect(
          reopened.readMeeting('Review').segments.first.source,
          correctedSource,
        );
      } finally {
        reopened.close();
      }

      await controller.removeRecording(
        meetingId: 'Planning',
        recordingId: mic.identity,
        expectedRevision: (await controller.membership(mic.identity)).revision,
      );
      expect(
        (await controller.meeting('Planning')).recordings.single.recordingId,
        output.identity,
      );
      expect(
        (await controller.meeting('Review')).recordings.single.recordingId,
        mic.identity,
      );
      expect(await File(p.join(media.path, mic.relativePath)).exists(), isTrue);
    },
  );

  test(
    'groups persisted rollover by capture and reopens edits and gaps',
    () async {
      final rollingWorkspace = Directory(p.join(workspace.path, 'rolling'));
      await seedOrganizerWorkspace(rollingWorkspace);
      final host = await DesktopCaptureHost.open(rollingWorkspace);
      addTearDown(host.close);
      final rolling = DesktopMeetingRecordsController(
        workspace: rollingWorkspace,
        inspectMedia: host.inspectMedia,
      );
      final archive = await rolling.meeting('Archive review');

      final recordings = await rolling.recordings();
      expect(
        recordings.where((item) => item.canChoose).map((item) => item.id),
        [captureId, singleFileId],
      );
      expect(
        recordings.singleWhere((item) => item.id == oldChunkId).canChoose,
        isFalse,
      );
      final capture = recordings.first;
      expect(capture.durationMs, 60250);
      final [micTrack, playbackTrack] = capture.tracks;
      expect(micTrack.run.trackId, 'microphone');
      expect(micTrack.ranges.map((range) => range.startFrame), [
        0,
        chunkFrames,
        2 * chunkFrames,
      ]);
      expect(micTrack.endFrame, 2 * chunkFrames + 12000);
      expect(micTrack.gap, isNull);
      expect(playbackTrack.run.trackId, 'playbackStream');
      expect(playbackTrack.endFrame, chunkFrames);
      expect(playbackTrack.gap?.reason, 'captureUnclosed');
      expect(playbackTrack.gap?.durationMicroseconds, isNull);

      final interval = RecordingInterval(29000, 31000);
      expect(
        micTrack
            .coverage(interval)
            .map(
              (range) =>
                  (range.spec.segmentId, range.startFrame, range.endFrame),
            ),
        [('part-1', 1392000, 1440000), ('part-2', 1440000, 1488000)],
      );
      expect(
        playbackTrack
            .coverage(interval)
            .map(
              (range) =>
                  (range.spec.segmentId, range.startFrame, range.endFrame),
            ),
        [('part-1', 1392000, 1440000)],
      );
      expect(playbackTrack.coverage(RecordingInterval(30000, 31000)), isEmpty);

      await rolling.createMeeting('Rollover review');
      await expectLater(
        rolling.saveIntervals(
          meetingId: 'Rollover review',
          recording: capture,
          expectedRevision: 0,
          intervals: [RecordingInterval(60000, 61000)],
        ),
        throwsArgumentError,
      );
      await rolling.saveIntervals(
        meetingId: 'Rollover review',
        recording: capture,
        expectedRevision: 0,
        intervals: [interval],
      );
      await host.close();

      final reopenedHost = await DesktopCaptureHost.open(rollingWorkspace);
      addTearDown(reopenedHost.close);
      final reopened = DesktopMeetingRecordsController(
        workspace: rollingWorkspace,
        inspectMedia: reopenedHost.inspectMedia,
      );
      final saved = await reopened.meeting('Rollover review');
      expect(saved.recordings.single.recordingId, captureId);
      expect(saved.recordings.single.interval, interval);
      final restoredArchive = await reopened.meeting('Archive review');
      expect(restoredArchive.recordings, archive.recordings);
      expect(restoredArchive.segments, archive.segments);
      expect(restoredArchive.segments.map((span) => span.track?.personId), [
        'Alex',
        'Alex',
      ]);

      // Remove a middle WAV and leave the later file intact. Its frames must
      // never be pulled forward to fill the now-unknown part of the track.
      final middle = File(
        p.join(
          reopenedHost.mediaRoot.path,
          micTrack.ranges[1].spec.relativePath,
        ),
      );
      final moved = await middle.rename('${middle.path}.offline');
      final degraded = (await reopened.recordings()).first;
      expect(degraded.id, captureId);
      expect(degraded.durationMs, 30000);
      final missing = degraded.tracks.first;
      expect(missing.endFrame, chunkFrames);
      expect(missing.gap?.reason, 'mediaUnavailable');
      expect(missing.coverage(interval).map((range) => range.spec.segmentId), [
        'part-1',
      ]);
      expect(
        (await reopened.meeting('Rollover review')).recordings,
        saved.recordings,
      );
      await moved.rename(middle.path);
      expect((await reopened.recordings()).first.durationMs, 60250);
      await reopenedHost.close();
    },
  );

  testWidgets(
    'groups finalized recordings and exposes distinct speaker actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 820);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DesktopMeetingRecordsButton(
              workspace: workspace,
              inspectMedia: controller.inspectMedia,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Manage recordings'));
      await _waitFor(
        tester,
        find.text(
          'Create a meeting to group finalized recordings and review their transcripts.',
        ),
      );

      await tester.tap(find.text('New meeting'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Planning');
      await tester.pump();
      await tester.tap(find.text('Create meeting'));
      await _waitFor(tester, find.text('This meeting has no recordings yet.'));

      await _choose(tester, mic);
      final fields = find.byType(TextFormField);
      for (final invalid in ['.2', '0.', '0.2000', '+0.2', '٠.٢', '0.2.0']) {
        await tester.enterText(fields.at(1), invalid);
        await tester.tap(find.text('Save intervals'));
        await tester.pump();
        expect(
          find.text(
            'Enter a start before the end for each interval, within the recording duration.',
          ),
          findsOneWidget,
          reason: invalid,
        );
      }
      await tester.enterText(fields.at(1), ' 000000000.200 ');
      await tester.tap(find.text('Add interval'));
      await tester.pump();
      await tester.enterText(fields.at(2), '0.1');
      await tester.enterText(fields.at(3), '0.7');
      await tester.tap(find.text('Save intervals'));
      await tester.pump();
      expect(
        find.text('Intervals in this meeting must not overlap.'),
        findsOneWidget,
      );
      await tester.enterText(fields.at(2), '0.3');
      await tester.tap(find.text('Save intervals'));
      await _waitFor(tester, find.text('Interval 0.3–0.7 s'));
      expect(
        find.text('No transcript segments in this interval.'),
        findsNWidgets(2),
      );

      await _choose(tester, output);
      await tester.tap(find.text('Save intervals'));
      await _waitFor(tester, find.text('Interval 0–2.001 s'));
      expect(
        find.text('No transcript segments in this interval.'),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        _seedSpeakers(controller, mic: mic.identity, output: output.identity);
      });
      await tester.tap(find.text('Refresh'));
      await _waitFor(tester, find.text('Output fixture'));
      await tester.tap(find.text(output.relativePath));
      await tester.pumpAndSettle();
      await tester.tap(find.text(mic.relativePath).last);
      await tester.pumpAndSettle();
      expect(find.text('Full source span 0.1–0.32 s'), findsNWidgets(2));

      Finder speakerAt(String time, String speaker) => find.descendant(
        of: find.ancestor(
          of: find.text(time),
          matching: find.byType(TimelineLane),
        ),
        matching: find.text(speaker),
      );

      await tester.tap(find.byTooltip('Speaker actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm speaker for cluster'));
      await tester.pumpAndSettle();
      await tester.enterText(fields, 'Alex');
      await tester.pump();
      await tester.tap(find.text('Confirm cluster'));
      await _waitFor(tester, speakerAt('0.1–0.2 s', 'Alex · Speaker A'));

      await tester.tap(find.byTooltip('Speaker actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Correct this span'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speaker A (a)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter existing cluster ID').last);
      await tester.pumpAndSettle();
      await tester.enterText(fields, 'b');
      await tester.pump();
      await tester.tap(find.text('Save span correction'));
      await _waitFor(tester, speakerAt('0.1–0.2 s', 'Speaker B · unconfirmed'));
      expect(speakerAt('0.35–0.4 s', 'Alex · Speaker A'), findsOneWidget);

      await tester.tap(find.byTooltip('Speaker actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear cluster confirmation'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear confirmation'));
      await _waitFor(
        tester,
        speakerAt('0.35–0.4 s', 'Speaker A · unconfirmed'),
      );
      tester.view.physicalSize = const Size(650, 500);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'labels saved playbackStream as System audio on Windows and App playback on Linux',
    (tester) async {
      final playback = SegmentSpec(
        sessionId: 'capture-1',
        trackId: 'playbackStream',
        epochId: 'initial',
        segmentId: 'part-1',
        relativePath: 'capture-1/playbackStream/part-1.wav',
        format: PcmFormat(sampleRate: 8000, channels: 2),
        startFrame: 0,
        maxFrames: 17000,
      );
      await tester.runAsync(() async {
        final library = await MediaLibrary.open(libraryRoot: media);
        try {
          await library.beginTrack(playback);
          await _write(library, playback, 8000);
          await library.endTrack(playback);
        } finally {
          await library.close();
        }
        final recordings = await controller.recordings();
        final capture = recordings.singleWhere(
          (item) => item.id == 'capture/capture-1',
        );
        await controller.createMeeting('Playback label check');
        await controller.saveIntervals(
          meetingId: 'Playback label check',
          recording: capture,
          expectedRevision: 0,
          intervals: [RecordingInterval(0, 1000)],
        );
      });

      await tester.pumpWidget(
        MaterialApp(home: DesktopMeetingRecordsPage(controller: controller)),
      );
      final expected = defaultTargetPlatform == TargetPlatform.windows
          ? 'System audio'
          : 'App playback';
      final other = defaultTargetPlatform == TargetPlatform.windows
          ? 'App playback'
          : 'System audio';
      await _waitFor(tester, find.text(expected));
      expect(find.text(expected), findsOneWidget);
      expect(find.text(other), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );
}

Future<void> _choose(WidgetTester tester, SegmentSpec spec) async {
  await tester.tap(find.text('Choose recording'));
  await tester.pumpAndSettle();
  expect(find.text('other.wav'), findsNothing);
  await tester.tap(find.text(spec.relativePath).last);
  await _waitFor(tester, find.text('Save intervals'));
}

/// Waits on real time as well as frames: saving to disk can take seconds on
/// a loaded Windows runner, longer than any fixed number of short polls.
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 20)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) {
      // Finish route transitions so the next tap hits the final layout.
      await tester.pump(const Duration(milliseconds: 250));
      return;
    }
  }
  expect(
    finder,
    findsWidgets,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .join(' | '),
  );
}

SegmentSpec _spec(String track, int startFrame) => SegmentSpec(
  sessionId: 'synthetic',
  trackId: track,
  epochId: 'fixture',
  segmentId: 'wav',
  relativePath: '$track.wav',
  format: PcmFormat(sampleRate: 8000, channels: 1),
  startFrame: startFrame,
  maxFrames: 17000,
);

Future<void> _write(MediaLibrary library, SegmentSpec spec, int frames) async {
  final writer = await library.begin(spec);
  await writer.write(Uint8List(frames * spec.format.bytesPerFrame));
  await writer.finalize();
}

Future<MediaCatalog> _inventory(Directory media) async {
  final library = await MediaLibrary.open(libraryRoot: media);
  try {
    return await library.reconcileCatalog();
  } finally {
    await library.close();
  }
}

void _seedSpeakers(
  DesktopMeetingRecordsController controller, {
  required String mic,
  required String output,
}) {
  final store = MeetingRecords.open(controller.databasePath);
  try {
    for (final id in [mic, output]) {
      store.createTrack(recordingId: id, trackId: 'a', label: 'Speaker A');
    }
    store.createTrack(recordingId: mic, trackId: 'b', label: 'Speaker B');
    store.saveSegment(
      recordingId: mic,
      segmentId: 'shared',
      expectedRevision: 0,
      interval: RecordingInterval(100, 320),
      text: 'Microphone fixture',
      trackId: 'a',
    );
    store.saveSegment(
      recordingId: mic,
      segmentId: 'peer',
      expectedRevision: 0,
      interval: RecordingInterval(350, 400),
      text: 'Second microphone fixture',
      trackId: 'a',
    );
    store.saveSegment(
      recordingId: output,
      segmentId: 'shared',
      expectedRevision: 0,
      interval: RecordingInterval(40, 100),
      text: 'Output fixture',
      trackId: 'a',
    );
  } finally {
    store.close();
  }
}
