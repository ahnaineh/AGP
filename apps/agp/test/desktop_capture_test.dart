import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_capture_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _presence = DesktopMeetingOffer(
  occurrenceId: 'first',
  application: 'Example Meetings',
);
const _joined = DesktopMeetingOffer(
  occurrenceId: 'first',
  application: 'Example Meetings',
  verifiedJoined: true,
);
const _next = DesktopMeetingOffer(
  occurrenceId: 'second',
  application: 'Example Meetings',
  verifiedJoined: true,
);

void main() {
  late Directory directory;
  late File preferences;
  late List<DesktopMeetingOffer?> starts;
  late int stops;
  late DesktopCaptureController capture;

  Future<DesktopCaptureController> open({
    StartDesktopCapture? start,
    StopDesktopCapture? stop,
  }) => DesktopCaptureController.open(
    preferences: preferences,
    start: start ?? (offer) async => starts.add(offer),
    stop: stop ?? () async => stops++,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-capture-ui-');
    preferences = File('${directory.path}/capture-settings');
    starts = [];
    stops = 0;
    capture = await open();
  });

  tearDown(() async {
    capture.dispose();
    await directory.delete(recursive: true);
  });

  testWidgets('presence offers capture, and manual start works after dismiss', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DesktopCapturePanel(controller: capture)),
      ),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      false,
    );
    capture.observe(_presence);
    await tester.pump();
    expect(find.text('Capture this meeting?'), findsOneWidget);
    expect(find.text('Example Meetings may be in a meeting.'), findsOneWidget);
    expect(starts, isEmpty);

    await tester.tap(find.text('Dismiss'));
    capture.observe(_joined);
    await tester.pump();
    expect(find.text('Capture this meeting?'), findsNothing);
    expect(starts, isEmpty);

    await tester.tap(find.text('Start meeting'));
    await tester.pump();
    expect(starts, [null]);
    expect(find.text('Recording meeting'), findsOneWidget);
    await tester.tap(find.text('Stop capture'));
    await tester.pump();
    expect(stops, 1);
    expect(find.text('Start meeting'), findsOneWidget);
  });

  test('verified join is offered by default and accepts once', () async {
    capture.observe(_joined);
    expect(capture.offer, _joined);
    expect(starts, isEmpty);
    await Future.wait([
      capture.acceptOffer('first'),
      capture.acceptOffer('first'),
      capture.startManual(),
    ]);
    expect(starts, [_joined]);
    expect(capture.state, DesktopCaptureState.recording);
    await capture.stop();
    capture.observe(_joined);
    expect(capture.offer, isNull);
  });

  test('opt-in persists and requires fresh verified join evidence', () async {
    capture.observe(_joined);
    await capture.setAutoStart(true);
    capture.observe(_joined);
    expect(starts, isEmpty);
    capture.dispose();
    capture = await open();
    expect(capture.autoStart, isTrue);
    capture.observe(_presence);
    expect(starts, isEmpty);
    expect(capture.offer, _presence);
    capture.observe(_joined);
    expect(starts, [_joined]);
    expect(capture.offer, isNull);
    await Future<void>.delayed(Duration.zero);
    await capture.stop();
    await capture.setAutoStart(false);
    capture.dispose();
    capture = await open();
    expect(capture.autoStart, isFalse);
    capture.observe(_next);
    expect(capture.offer, _next);
    expect(starts, [_joined]);
  });

  test(
    'route readiness gates manual and offered capture without replaying a join',
    () async {
      await capture.setAutoStart(true);
      capture.setRoutesReady(false);
      capture.observe(_joined);
      await capture.startManual();
      await capture.acceptOffer('first');
      expect(capture.offer, _joined);
      expect(starts, isEmpty);

      capture.setRoutesReady(true);
      capture.observe(_joined);
      expect(starts, isEmpty);
      await capture.acceptOffer('first');
      expect(starts, [_joined]);
    },
  );

  test('withdrawal and replacement invalidate earlier offer actions', () async {
    capture.observe(_joined);
    capture.withdrawOffer('first');
    capture.observe(_joined);
    expect(capture.offer, isNull);
    capture.observe(_next);
    await capture.acceptOffer('first');
    expect(starts, isEmpty);
    expect(capture.offer, _next);
    await capture.acceptOffer('second');
    expect(starts, [_next]);
  });

  testWidgets('an unattended offer expires without starting', (tester) async {
    capture.observe(_joined);
    await tester.pump(const Duration(minutes: 1));
    capture.observe(_joined);
    expect(capture.offer, isNull);
    expect(starts, isEmpty);
  });

  test('quit waits for start and stays cancelable if stop fails', () async {
    capture.dispose();
    final startup = Completer<void>();
    var failStop = true;
    capture = await open(
      start: (_) => startup.future,
      stop: () async {
        stops++;
        if (failStop) throw StateError('simulated stop failure');
      },
    );
    final starting = capture.startManual();
    expect(capture.state, DesktopCaptureState.starting);
    final quitting = capture.prepareToExit();
    expect(stops, 0);
    expect(capture.canStart, isFalse);
    startup.complete();
    await starting;
    expect(await quitting, isFalse);
    expect(capture.state, DesktopCaptureState.recording);
    expect(capture.captureError, isNotNull);
    failStop = false;
    expect(await capture.prepareToExit(), isTrue);
    expect(stops, 2);
    expect(capture.state, DesktopCaptureState.idle);
    expect(capture.canStart, isFalse);
  });

  test('failed start and spontaneous completion clear active state', () async {
    capture.dispose();
    var failStart = true;
    capture = await open(
      start: (_) async {
        if (failStart) throw StateError('simulated start failure');
      },
    );
    await capture.startManual();
    expect(capture.state, DesktopCaptureState.idle);
    expect(capture.captureError, isNotNull);
    failStart = false;
    await capture.startManual();
    capture.captureEnded(message: 'Simulated capture ended');
    expect(capture.state, DesktopCaptureState.idle);
    expect(capture.captureError, 'Simulated capture ended');
  });

  test(
    'automatic capture turns off even when preference writing fails',
    () async {
      await capture.setAutoStart(true);
      await preferences.delete();
      await Directory(preferences.path).create();
      await capture.setAutoStart(false);
      capture.observe(_joined);
      expect(capture.autoStart, isFalse);
      expect(capture.preferenceError, isNotNull);
      expect(capture.offer, _joined);
      expect(starts, isEmpty);
    },
  );

  test('an invalid preference fails closed', () async {
    await preferences.writeAsString('damaged');
    capture.dispose();
    capture = await open();
    capture.observe(_joined);
    expect(capture.autoStart, isFalse);
    expect(capture.preferenceError, isNotNull);
    expect(capture.offer, _joined);
    expect(starts, isEmpty);
  });
}
