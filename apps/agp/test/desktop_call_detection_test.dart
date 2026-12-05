import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_call_detection.dart';
import 'package:agp/desktop_capture.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/recording/call_prompt_card.dart';
import 'package:agp/ui/settings/call_detection_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _zoom = CallApp('zoom', 'Zoom');
const _chrome = CallApp('chrome', 'Chrome', browser: true);

class _Rig {
  _Rig(this.capture, this.settings, this.calls, this.detection);

  final DesktopCaptureController capture;
  final CallDetectionSettings settings;
  final StreamController<List<CallApp>> calls;
  final CallDetection detection;
  var starts = 0, stops = 0, setupAsks = 0;

  /// Sends one probe snapshot, then lets [seconds] pass.
  Future<void> see(
    WidgetTester tester,
    List<CallApp> apps, {
    int seconds = 0,
  }) async {
    calls.add(apps);
    await tester.pump();
    if (seconds > 0) await tester.pump(Duration(seconds: seconds));
  }

  Future<void> dispose() async {
    detection.dispose();
    settings.dispose();
    capture.dispose();
    await calls.close();
  }
}

late Directory _temp;

Future<_Rig> _rig(
  WidgetTester tester, {
  bool autoStart = false,
  bool routesReady = true,
  CallDetectionSettings? settings,
}) async {
  late _Rig rig;
  final capture = (await tester.runAsync(
    () => DesktopCaptureController.open(
      preferences: File('${_temp.path}/capture-preferences'),
      routesReady: routesReady,
      start: (_) async => rig.starts++,
      stop: () async => rig.stops++,
    ),
  ))!;
  if (autoStart) await tester.runAsync(() => capture.setAutoStart(true));
  final calls = StreamController<List<CallApp>>.broadcast();
  final s = settings ?? CallDetectionSettings.inMemory();
  rig = _Rig(
    capture,
    s,
    calls,
    CallDetection(
      settings: s,
      capture: capture,
      watch: () => calls.stream,
      onNeedsAudioSetup: () => rig.setupAsks++,
    ),
  );
  addTearDown(rig.dispose);
  return rig;
}

Future<void> _loadFonts(WidgetTester tester) => tester.runAsync(() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  final lato = FontLoader('Lato');
  for (final weight in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(read('assets/fonts/Lato-$weight.ttf'));
  }
  await lato.load();
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final icons = File(
    '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  }
});

/// Writes a PNG of [key] when AGP_CALL_SCREENS names a directory.
Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final dir = Platform.environment['AGP_CALL_SCREENS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUp(() async => _temp = await Directory.systemTemp.createTemp('calls-'));
  tearDown(() async => _temp.delete(recursive: true));

  group('CallDetection', () {
    testWidgets('prompts only after the call is seen for 5 s', (tester) async {
      final rig = await _rig(tester);
      await rig.see(tester, [_zoom], seconds: 3);
      await rig.see(tester, [], seconds: 3);
      expect(rig.detection.prompt, isNull, reason: 'a 3 s blip is not a call');

      await rig.see(tester, [_zoom], seconds: 3);
      expect(rig.detection.prompt, isNull);
      await rig.see(tester, [_zoom], seconds: 3);
      expect(rig.detection.prompt?.kind, CallPromptKind.start);
      expect(rig.detection.prompt?.app, _zoom);
      expect(rig.starts, 0, reason: 'prompt only by default');
    });

    testWidgets('Record starts capture; Not now holds for this call', (
      tester,
    ) async {
      final rig = await _rig(tester);
      await rig.see(tester, [_zoom], seconds: 6);
      rig.detection.notNow();
      await rig.see(tester, [_zoom], seconds: 6);
      await rig.see(tester, [_zoom], seconds: 6);
      expect(rig.detection.prompt, isNull);

      // The call ends, then a new one starts: Duo asks again.
      await rig.see(tester, [], seconds: 10);
      await rig.see(tester, [_zoom], seconds: 6);
      expect(rig.detection.prompt?.kind, CallPromptKind.start);
      await rig.detection.record();
      await tester.pump();
      expect(rig.starts, 1);
      expect(rig.capture.state, DesktopCaptureState.recording);
      expect(rig.detection.prompt, isNull);
    });

    testWidgets('never starts without chosen audio routes', (tester) async {
      final rig = await _rig(tester, autoStart: true, routesReady: false);
      await rig.see(tester, [_zoom], seconds: 6);
      expect(rig.starts, 0);
      expect(rig.detection.prompt?.kind, CallPromptKind.start);
      await rig.detection.record();
      expect(rig.starts, 0);
      expect(rig.setupAsks, 1);
    });

    testWidgets('Never for this app ignores it and saves the choice', (
      tester,
    ) async {
      final settings = (await tester.runAsync(
        () => CallDetectionSettings.open(_temp),
      ))!;
      final rig = await _rig(tester, settings: settings);
      await rig.see(tester, [_chrome], seconds: 6);
      await tester.runAsync(rig.detection.neverForApp);
      expect(rig.detection.prompt, isNull);
      await rig.see(tester, [_chrome], seconds: 6);
      await rig.see(tester, [], seconds: 10);
      await rig.see(tester, [_chrome], seconds: 6);
      expect(rig.detection.prompt, isNull);

      final reopened = (await tester.runAsync(
        () => CallDetectionSettings.open(_temp),
      ))!;
      addTearDown(reopened.dispose);
      expect(reopened.ignored, [_chrome]);

      await tester.runAsync(() => settings.unignore('chrome'));
      await rig.see(tester, [_chrome], seconds: 6);
      expect(rig.detection.prompt?.app, _chrome);
    });

    testWidgets('auto mode starts, then stops 60 s after the call ends', (
      tester,
    ) async {
      final rig = await _rig(tester, autoStart: true);
      expect(rig.detection.stopWhenEnded, isTrue);
      await rig.see(tester, [_zoom], seconds: 6);
      await tester.pump();
      expect(rig.starts, 1);
      expect(rig.detection.prompt?.kind, CallPromptKind.autoStarted);

      await rig.see(tester, [], seconds: 7);
      expect(rig.detection.prompt?.kind, CallPromptKind.ended);
      expect(rig.detection.prompt?.autoStop, isTrue);
      await tester.pump(const Duration(seconds: 57));
      expect(rig.stops, 0);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(rig.stops, 1);
      expect(rig.capture.state, DesktopCaptureState.idle);
      expect(rig.detection.prompt, isNull);
    });

    testWidgets('Keep recording cancels the auto-stop', (tester) async {
      final rig = await _rig(tester, autoStart: true);
      await rig.see(tester, [_zoom], seconds: 6);
      await rig.see(tester, [], seconds: 7);
      rig.detection.dismiss();
      await tester.pump(const Duration(seconds: 90));
      expect(rig.stops, 0);
      expect(rig.capture.state, DesktopCaptureState.recording);
    });

    testWidgets('without auto-stop the end prompt only asks', (tester) async {
      final rig = await _rig(tester);
      await rig.see(tester, [_zoom], seconds: 6);
      await rig.detection.record();
      await rig.see(tester, [], seconds: 7);
      expect(rig.detection.prompt?.kind, CallPromptKind.ended);
      expect(rig.detection.prompt?.autoStop, isFalse);
      await tester.pump(const Duration(seconds: 90));
      expect(rig.stops, 0);
      await rig.detection.stopRecording();
      expect(rig.stops, 1);
    });

    testWidgets('turning auto-stop off in the grace period cancels it', (
      tester,
    ) async {
      final rig = await _rig(tester, autoStart: true);
      await rig.see(tester, [_zoom], seconds: 6);
      await rig.see(tester, [], seconds: 7);
      expect(rig.detection.prompt?.autoStop, isTrue);

      await rig.settings.setStopWhenEnded(false);
      expect(rig.detection.prompt?.kind, CallPromptKind.ended);
      expect(rig.detection.prompt?.autoStop, isFalse);
      await tester.pump(const Duration(seconds: 90));
      expect(rig.stops, 0);
      expect(rig.capture.state, DesktopCaptureState.recording);

      // Back on: a fresh grace period starts.
      await rig.settings.setStopWhenEnded(true);
      expect(rig.detection.prompt?.autoStop, isTrue);
      await tester.pump(const Duration(seconds: 61));
      expect(rig.stops, 1);
    });

    testWidgets('a second call waits for the visible prompt', (tester) async {
      const teams = CallApp('teams', 'Microsoft Teams');
      const slack = CallApp('slack', 'Slack');
      final rig = await _rig(tester);
      await rig.see(tester, [_zoom], seconds: 3);
      await rig.see(tester, [_zoom, teams, slack], seconds: 6);
      expect(rig.detection.prompt?.app, _zoom);

      rig.detection.notNow();
      expect(rig.detection.prompt?.app, teams, reason: 'offered after Not now');

      await tester.runAsync(rig.detection.neverForApp);
      expect(rig.detection.prompt?.app, slack, reason: 'offered after Never');

      // Slack's call ends while its prompt shows; Zoom was declined.
      await rig.see(tester, [_zoom], seconds: 7);
      expect(rig.detection.prompt, isNull);
    });

    testWidgets('a waiting call is offered when the first call ends', (
      tester,
    ) async {
      const teams = CallApp('teams', 'Microsoft Teams');
      final rig = await _rig(tester);
      await rig.see(tester, [_zoom], seconds: 6);
      await rig.see(tester, [_zoom, teams], seconds: 6);
      expect(rig.detection.prompt?.app, _zoom);
      await rig.see(tester, [teams], seconds: 7);
      expect(rig.detection.prompt?.app, teams);
      expect(rig.detection.prompt?.kind, CallPromptKind.start);
    });

    testWidgets('Record does not offer the waiting call', (tester) async {
      const teams = CallApp('teams', 'Microsoft Teams');
      final rig = await _rig(tester);
      await rig.see(tester, [_zoom, teams], seconds: 6);
      await rig.detection.record();
      await tester.pump();
      expect(rig.starts, 1);
      expect(rig.detection.prompt, isNull);
    });

    testWidgets('turning detection off stops watching', (tester) async {
      final rig = await _rig(tester);
      expect(rig.detection.watching, isTrue);
      await rig.settings.setDetect(false);
      expect(rig.detection.watching, isFalse);
      expect(rig.calls.hasListener, isFalse);
    });
  });

  group('UI', () {
    Widget app(Widget child, {Brightness brightness = Brightness.light}) =>
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: UiPreferences.defaults.themeDataFor(brightness),
          home: Scaffold(body: child),
        );

    testWidgets('prompt card buttons and settings rows', (tester) async {
      await _loadFonts(tester);
      tester.view.physicalSize = const Size(1100, 420);
      debugDisableShadows = false;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final rig = await _rig(tester);
      await tester.runAsync(() => rig.settings.ignore(_chrome));
      await rig.see(tester, [_zoom], seconds: 6);

      final shot = GlobalKey();
      await tester.pumpWidget(
        app(
          RepaintBoundary(
            key: shot,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 560,
                    child: CallDetectionSettingsSection(
                      detection: rig.detection,
                      platformNote: 'Duo checks which apps use your mic. Nothing leaves this PC.',
                    ),
                  ),
                  const SizedBox(width: 32),
                  SizedBox(
                    width: 380,
                    child: Column(
                      children: [
                        CallPromptHost(detection: rig.detection),
                        const SizedBox(height: 16),
                        CallPromptCard(
                          prompt: const CallPrompt(
                            CallPromptKind.ended,
                            _zoom,
                            stopAfter: Duration(seconds: 60),
                          ),
                          onRecord: () {},
                          onNotNow: () {},
                          onNever: () {},
                          onStop: () {},
                          onDismiss: () {},
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Zoom call detected'), findsOneWidget);
      expect(find.text('Call ended — stop recording?'), findsOneWidget);
      expect(find.text('Detect calls'), findsOneWidget);
      expect(find.text('Chrome'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, shot, 'call-detection');
      debugDisableShadows = true;

      await tester.tap(find.text('Not now').first);
      await tester.pump();
      expect(rig.detection.prompt, isNull);

      await tester.tap(find.byTooltip('Stop ignoring'));
      await tester.pump();
      expect(rig.settings.ignored, isEmpty);

      await tester.tap(find.text('Start recording automatically'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });
  });
}
