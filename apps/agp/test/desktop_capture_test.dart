import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_capture_panel.dart';
import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

final class _TestStopwatch extends Stopwatch {
  Duration _elapsed = Duration.zero;
  bool _running = false;

  void advance(Duration delta) {
    if (_running) _elapsed += delta;
  }

  @override
  bool get isRunning => _running;

  @override
  Duration get elapsed => _elapsed;

  @override
  int get elapsedMicroseconds => _elapsed.inMicroseconds;

  @override
  int get elapsedMilliseconds => _elapsed.inMilliseconds;

  @override
  void start() => _running = true;

  @override
  void stop() => _running = false;

  @override
  void reset() => _elapsed = Duration.zero;
}

void main() {
  test('suggested targets match a Teams stream by its raw app id', () {
    CaptureTarget target(
      int serial,
      CaptureTargetKind kind,
      String label, [
      String? application,
    ]) => CaptureTarget(
      serverCookie: 1,
      nodeSerial: serial,
      kind: kind,
      label: label,
      channels: 2,
      application: application,
    );
    final mic = target(1, CaptureTargetKind.microphone, 'Mic (default)');
    final music = target(
      2,
      CaptureTargetKind.playbackStream,
      'Music',
      'spotify',
    );
    final teams = target(
      3,
      CaptureTargetKind.playbackStream,
      'Call audio',
      'teams-for-linux',
    );
    expect(
      suggestedCaptureTargets([
        mic,
        music,
        teams,
      ], meetingApplication: 'Microsoft Teams'),
      [mic, teams],
    );
  });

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
    'elapsed tracks recording, pauses cleanly, resumes, and resets on idle',
    () async {
      capture.dispose();
      final watch = _TestStopwatch();
      capture = await DesktopCaptureController.open(
        preferences: preferences,
        start: (_) async {},
        stop: () async {},
        pause: () async {},
        resume: () async {},
        elapsedStopwatch: watch,
      );

      expect(capture.elapsed, Duration.zero);
      await capture.startManual();
      watch.advance(const Duration(seconds: 42));
      expect(capture.elapsed, const Duration(seconds: 42));

      await capture.pause();
      watch.advance(const Duration(seconds: 30));
      expect(capture.elapsed, const Duration(seconds: 42));

      await capture.resume();
      watch.advance(const Duration(seconds: 18));
      expect(capture.elapsed, const Duration(minutes: 1));

      await capture.stop();
      expect(capture.elapsed, Duration.zero);

      await capture.startManual();
      watch.advance(const Duration(seconds: 15));
      expect(capture.elapsed, const Duration(seconds: 15));
      capture.captureEnded(message: 'Ended');
      expect(capture.elapsed, Duration.zero);
    },
  );

  test('native bridge publishes a frozen elapsed time through pause, resume and stop', () async {
    const channel = MethodChannel('org.agp.notebook/desktop_capture');
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = binding.defaultBinaryMessenger;
    final updates = <({String state, int elapsedMs, String? captureId})>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'update');
      final args = call.arguments as Map<Object?, Object?>;
      updates.add((
        state: args['state'] as String,
        elapsedMs: args['elapsedMs'] as int,
        captureId: args['notesCapture'] as String?,
      ));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    capture.dispose();
    final watch = _TestStopwatch();
    final pausing = Completer<void>();
    var resuming = Completer<void>();
    final stopping = Completer<void>();
    String? captureId;
    capture = await DesktopCaptureController.open(
      preferences: preferences,
      start: (_) async => captureId = 'session',
      pause: () => pausing.future,
      resume: () => resuming.future,
      stop: () async {
        await stopping.future;
        captureId = null;
      },
      elapsedStopwatch: watch,
      notesCommand: (command, _) {
        expect(command, 'notesCapture');
        return captureId;
      },
    );
    await capture.connectLinux();
    await capture.startManual();
    watch.advance(const Duration(milliseconds: 42500));

    final pause = capture.pause();
    expect(capture.state, DesktopCaptureState.pausing);
    watch.advance(const Duration(seconds: 30));
    pausing.complete();
    await pause;
    watch.advance(const Duration(seconds: 35));

    final failedResume = capture.resume();
    expect(capture.state, DesktopCaptureState.resuming);
    watch.advance(const Duration(seconds: 40));
    resuming.completeError(StateError('Route unavailable'));
    await failedResume;
    expect(capture.state, DesktopCaptureState.paused);

    resuming = Completer<void>();
    final resume = capture.resume();
    expect(capture.state, DesktopCaptureState.resuming);
    watch.advance(const Duration(seconds: 45));
    resuming.complete();
    await resume;
    watch.advance(const Duration(milliseconds: 17500));

    final stop = capture.stop();
    expect(capture.state, DesktopCaptureState.stopping);
    watch.advance(const Duration(seconds: 50));
    stopping.complete();
    await stop;

    expect(updates, [
      (state: 'idle', elapsedMs: 0, captureId: null),
      (state: 'starting', elapsedMs: 0, captureId: null),
      (state: 'recording', elapsedMs: 0, captureId: 'session'),
      (state: 'pausing', elapsedMs: 42500, captureId: 'session'),
      (state: 'paused', elapsedMs: 42500, captureId: 'session'),
      (state: 'resuming', elapsedMs: 42500, captureId: 'session'),
      (state: 'paused', elapsedMs: 42500, captureId: 'session'),
      (state: 'resuming', elapsedMs: 42500, captureId: 'session'),
      (state: 'recording', elapsedMs: 42500, captureId: 'session'),
      (state: 'stopping', elapsedMs: 60000, captureId: 'session'),
      (state: 'idle', elapsedMs: 0, captureId: null),
    ]);
  }, skip: !(Platform.isLinux || Platform.isWindows));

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

  group('DesktopCaptureHost companion window bridge', () {
    const channel = MethodChannel('org.agp.notebook/desktop_capture');

    test('syncThemePalette, showCompanionWindow, and hideCompanionWindow send the expected channel contract', () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      final calls = <MethodCall>[];
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final host = await DesktopCaptureHost.open(
        directory,
        companionWindowSupported: true,
      );
      addTearDown(host.close);

      expect(host.supportsCompanionWindow, isTrue);

      await host.syncThemePalette({
        'background': '#F7F5F0',
        'surface': ' #fff ',
        'border': '#E6E1D6',
        'textPrimary': '#1F1D1A',
        'textSecondary': '#6E685F',
        'accent': '#B85130',
        'accentForeground': '#FFFFFF',
        'danger': '#C94A4A',
        'isDark': false,
        'ignoredKey': '#123456',
      });
      await host.showCompanionWindow();
      await host.hideCompanionWindow();

      expect(calls.map((c) => c.method).toList(), [
        'syncThemePalette',
        'showCompanionWindow',
        'hideCompanionWindow',
      ]);
      expect(calls.first.arguments, {
        'background': '#F7F5F0',
        'surface': '#ffffff',
        'border': '#E6E1D6',
        'textPrimary': '#1F1D1A',
        'textSecondary': '#6E685F',
        'accent': '#B85130',
        'accentForeground': '#FFFFFF',
        'danger': '#C94A4A',
        'isDark': false,
      });
    });

    test(
      'syncThemePalette drops invalid CSS values and skips empty payloads',
      () async {
        final binding = TestWidgetsFlutterBinding.ensureInitialized();
        final calls = <MethodCall>[];
        final messenger = binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final host = await DesktopCaptureHost.open(
          directory,
          companionWindowSupported: true,
        );
        addTearDown(host.close);

        await host.syncThemePalette({
          'background': '#111111; } * { color: red',
          'accent': 'not-a-color',
          'isDark': 'yes',
        });
        expect(calls, isEmpty);

        await host.syncThemePalette({
          'background': '#18181B',
          'accent': 'javascript:alert(1)',
          'isDark': true,
        });
        expect(calls, hasLength(1));
        expect(calls.single.arguments, {
          'background': '#18181B',
          'isDark': true,
        });
      },
    );

    test(
      'companion window methods tolerate missing plugin and platform errors',
      () async {
        final binding = TestWidgetsFlutterBinding.ensureInitialized();
        final messenger = binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, null);

        final host = await DesktopCaptureHost.open(
          directory,
          companionWindowSupported: true,
        );
        addTearDown(host.close);

        await host.syncThemePalette({'background': '#F7F5F0', 'isDark': false});
        await host.showCompanionWindow();
        await host.hideCompanionWindow();

        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'unavailable');
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        await host.syncThemePalette({'background': '#18181B', 'isDark': true});
        await host.showCompanionWindow();
        await host.hideCompanionWindow();
      },
    );

    testWidgets(
      'Linux and Windows platforms support the companion window bridge',
      (tester) async {
        final calls = <MethodCall>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final host = (await tester.runAsync(() async {
          final opened = await DesktopCaptureHost.open(directory);
          addTearDown(opened.close);
          return opened;
        }))!;

        expect(host.supportsCompanionWindow, isTrue);
        await host.syncThemePalette({
          'background': '#F7F5F0',
          'surface': '#FFFFFF',
          'border': '#E6E1D6',
          'textPrimary': '#1F1D1A',
          'textSecondary': '#6E685F',
          'accent': '#B85130',
          'accentForeground': '#FFFFFF',
          'danger': '#C94A4A',
          'isDark': false,
        });
        await host.showCompanionWindow();
        await host.hideCompanionWindow();

        expect(calls.map((c) => c.method).toList(), [
          'syncThemePalette',
          'showCompanionWindow',
          'hideCompanionWindow',
        ]);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.linux,
        TargetPlatform.windows,
      }),
    );

    testWidgets(
      'Linux and Windows companion calls no-op gracefully on MissingPluginException',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          throw MissingPluginException();
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final host = (await tester.runAsync(() async {
          final opened = await DesktopCaptureHost.open(directory);
          addTearDown(opened.close);
          return opened;
        }))!;

        expect(host.supportsCompanionWindow, isTrue);
        await host.syncThemePalette({'background': '#18181B', 'isDark': true});
        await host.showCompanionWindow();
        await host.hideCompanionWindow();
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.linux,
        TargetPlatform.windows,
      }),
    );

    testWidgets(
      'unsupported platforms gracefully no-op without calling the method channel',
      (tester) async {
        final calls = <MethodCall>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final host = (await tester.runAsync(() async {
          final opened = await DesktopCaptureHost.open(directory);
          addTearDown(opened.close);
          return opened;
        }))!;

        expect(host.supportsCompanionWindow, isFalse);
        await host.syncThemePalette({
          'background': '#F7F5F0',
          'surface': '#FFFFFF',
          'border': '#E6E1D6',
          'textPrimary': '#1F1D1A',
          'textSecondary': '#6E685F',
          'accent': '#B85130',
          'accentForeground': '#FFFFFF',
          'danger': '#C94A4A',
          'isDark': false,
        });
        await host.showCompanionWindow();
        await host.hideCompanionWindow();

        expect(calls, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    test('explicitly unsupported host safely no-ops without platform channel binding', () async {
      final host = await DesktopCaptureHost.open(
        directory,
        companionWindowSupported: false,
      );
      addTearDown(host.close);

      expect(host.supportsCompanionWindow, isFalse);
      await host.syncThemePalette({'background': '#F7F5F0', 'isDark': false});
      await host.showCompanionWindow();
      await host.hideCompanionWindow();
    });

    test('prepareToExit notifies native bridge when connected and tolerates missing plugin', () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      final calls = <MethodCall>[];
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await capture.connectLinux();
      expect(await capture.prepareToExit(), isTrue);
      if (Platform.isLinux || Platform.isWindows) {
        expect(calls.map((c) => c.method), contains('update'));
        expect(calls.map((c) => c.method), contains('prepareToExit'));
      }

      // Also ensure MissingPluginException / PlatformException do not block exit.
      capture.dispose();
      capture = await open();
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'unavailable');
      });
      await capture.connectLinux();
      expect(await capture.prepareToExit(), isTrue);

      capture.dispose();
      capture = await open();
      messenger.setMockMethodCallHandler(channel, null);
      await capture.connectLinux();
      expect(await capture.prepareToExit(), isTrue);
    });
  });
}
