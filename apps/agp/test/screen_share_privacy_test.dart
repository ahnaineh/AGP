import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_retention.dart';
import 'package:agp/desktop_screen_privacy.dart';
import 'package:agp/desktop_settings_page.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/settings/screen_share_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _screensEnv = 'AGP_SCREEN_SHARE_SCREENS';
const _surface = ValueKey('screen-share-test-surface');
const _channel = MethodChannel(ScreenSharePrivacy.channelName);

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

/// Stands in for the Windows runner: records every call and answers the way
/// screen_privacy_win.cpp does for [windows] windows.
class _FakeRunner {
  _FakeRunner({this.windows = 2, this.missing = false});

  String mode = 'excludeFromCapture';
  int windows;
  int failures = 0;
  bool missing;
  final calls = <MethodCall>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, _handle);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
  }

  Future<Object?> _handle(MethodCall call) async {
    if (missing) throw MissingPluginException();
    calls.add(call);
    final hidden = (call.arguments as Map)['hidden'] as bool;
    return {
      'mode': hidden ? mode : 'none',
      'hidden': hidden,
      'windows': windows,
      'failures': failures,
      'build': 22631,
    };
  }

  List<bool> get hiddenValues => [
    for (final call in calls) (call.arguments as Map)['hidden'] as bool,
  ];
}

Future<void> _capture(WidgetTester tester, String name) async {
  final dir = Platform.environment[_screensEnv];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject(find.byKey(_surface)) as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

Widget _themed(UiPreferencesStore store, Widget child, {Brightness? mode}) =>
    RepaintBoundary(
      key: _surface,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: store.value.themeDataFor(mode ?? Brightness.light),
        home: Scaffold(body: child),
      ),
    );

void main() {
  if (Platform.environment[_screensEnv] == null) {
    TestWidgetsFlutterBinding.ensureInitialized();
  } else {
    _ScreenshotBinding();
  }
  setUpAll(() async {
    if (Platform.environment[_screensEnv] == null) return;
    final lato = FontLoader('Lato');
    for (final style in ['Regular', 'Semibold', 'Bold']) {
      lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
    }
    await lato.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  group('Saved setting', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('agp-screen-share-');
    });
    tearDown(() => dir.delete(recursive: true));

    test('is on by default and survives a restart', () async {
      final first = await UiPreferencesStore.open(dir);
      expect(first.value.hideFromScreenShare, isTrue);
      await first.setHideFromScreenShare(false);
      await first.flush();
      first.dispose();

      final second = await UiPreferencesStore.open(dir);
      expect(second.value.hideFromScreenShare, isFalse);
      second.dispose();
    });

    test('an old file without the field stays hidden', () async {
      await File('${dir.path}/${UiPreferencesStore.fileName}')
          .writeAsString('{"version":1,"themeMode":"dark"}');
      final store = await UiPreferencesStore.open(dir);
      expect(store.value.themeMode, ThemeMode.dark);
      expect(store.value.hideFromScreenShare, isTrue);
      store.dispose();
    });

    test('Appearance reset keeps the screen sharing choice', () async {
      final store = UiPreferencesStore.inMemory();
      await store.update(themeMode: ThemeMode.dark, hideFromScreenShare: false);
      await store.resetToDefaults();
      expect(store.value.themeMode, ThemeMode.system);
      expect(store.value.hideFromScreenShare, isFalse);
      store.dispose();
    });
  });

  group('Runner channel', () {
    test('hides every window and reports the mode Windows used', () async {
      final runner = _FakeRunner(windows: 3)..install();
      final privacy = ScreenSharePrivacy(supported: true);
      addTearDown(privacy.dispose);

      expect(await privacy.apply(true), ScreenShareProtection.hidden);
      expect(privacy.windowsBuild, 22631);

      runner.mode = 'monitor';
      expect(await privacy.apply(true), ScreenShareProtection.blackBox);
      expect(
        ScreenShareProtection.blackBox.label,
        'Shown as a black box on this Windows version',
      );

      expect(await privacy.apply(false), ScreenShareProtection.visible);
      expect(runner.hiddenValues, [true, true, false]);
    });

    test('a window Windows refused shows as failed', () async {
      final runner = _FakeRunner()..install();
      runner.failures = 1;
      final privacy = ScreenSharePrivacy(supported: true);
      addTearDown(privacy.dispose);
      expect(await privacy.apply(true), ScreenShareProtection.failed);
      expect(await privacy.apply(false), ScreenShareProtection.failed);
    });

    test('a runner without the channel is unsupported', () async {
      _FakeRunner(missing: true).install();
      final privacy = ScreenSharePrivacy(supported: true);
      addTearDown(privacy.dispose);
      expect(await privacy.apply(true), ScreenShareProtection.unsupported);
    });

    test('Linux and macOS send nothing and say it is unsupported', () async {
      final runner = _FakeRunner()..install();
      final privacy = ScreenSharePrivacy(supported: false);
      addTearDown(privacy.dispose);
      expect(privacy.status, ScreenShareProtection.unsupported);
      expect(await privacy.apply(true), ScreenShareProtection.unsupported);
      expect(runner.calls, isEmpty);
      expect(privacy.status.label, 'Not supported on this system');
    });

    test('follows the saved setting from startup', () async {
      final runner = _FakeRunner()..install();
      final store = UiPreferencesStore.inMemory(
        initial: const UiPreferences(hideFromScreenShare: false),
      );
      addTearDown(store.dispose);
      final privacy = ScreenSharePrivacy(supported: true);
      addTearDown(privacy.dispose);

      // Startup sends the saved value before the first frame.
      await privacy.follow(store);
      expect(runner.hiddenValues, [false]);
      expect(privacy.status, ScreenShareProtection.visible);

      await store.setHideFromScreenShare(true);
      await pumpEventQueue();
      expect(runner.hiddenValues, [false, true]);
      expect(privacy.status, ScreenShareProtection.hidden);

      // Unrelated changes do not resend.
      await store.setThemeMode(ThemeMode.dark);
      await pumpEventQueue();
      expect(runner.hiddenValues, [false, true]);

      privacy.unfollow();
      await store.setHideFromScreenShare(false);
      await pumpEventQueue();
      expect(runner.hiddenValues, [false, true]);
    });

    test('a slow answer does not overwrite a newer toggle', () async {
      final gate = Completer<void>();
      var first = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            final hidden = (call.arguments as Map)['hidden'] as bool;
            if (first) {
              first = false;
              await gate.future;
            }
            return {
              'mode': hidden ? 'excludeFromCapture' : 'none',
              'failures': 0,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(_channel, null),
      );
      final privacy = ScreenSharePrivacy(supported: true);
      addTearDown(privacy.dispose);
      final slow = privacy.apply(true);
      await privacy.apply(false);
      gate.complete();
      await slow;
      expect(privacy.status, ScreenShareProtection.visible);
    });
  });

  group('Settings row', () {
    testWidgets('the switch saves the choice and updates the status', (
      tester,
    ) async {
      final runner = _FakeRunner()..install();
      final store = UiPreferencesStore.inMemory();
      addTearDown(store.dispose);
      final privacy = ScreenSharePrivacy(supported: true);
      addTearDown(privacy.dispose);
      await tester.runAsync(() => privacy.follow(store));

      await tester.pumpWidget(
        _themed(store, ScreenShareSettings(privacy: privacy, store: store)),
      );
      expect(find.text('Hide Duo when sharing your screen'), findsOneWidget);
      expect(find.text('Hidden from screen share'), findsOneWidget);

      await tester.tap(find.byKey(ScreenShareSettings.switchKey));
      await tester.pump();
      await tester.pump();
      expect(store.value.hideFromScreenShare, isFalse);
      expect(runner.hiddenValues, [true, false]);
      expect(find.text('Visible when you share your screen'), findsOneWidget);

      // Tapping the label toggles too.
      await tester.tap(find.text('Hide Duo when sharing your screen'));
      await tester.pump();
      await tester.pump();
      expect(store.value.hideFromScreenShare, isTrue);
      expect(find.text('Hidden from screen share'), findsOneWidget);
    });

    testWidgets('unsupported systems show the message and lock the switch', (
      tester,
    ) async {
      final store = UiPreferencesStore.inMemory();
      addTearDown(store.dispose);
      final privacy = ScreenSharePrivacy(supported: false);
      addTearDown(privacy.dispose);
      await tester.pumpWidget(
        _themed(store, ScreenShareSettings(privacy: privacy, store: store)),
      );
      expect(find.text('Not supported on this system'), findsOneWidget);
      final toggle = tester.widget<Switch>(
        find.byKey(ScreenShareSettings.switchKey),
      );
      expect(toggle.onChanged, isNull);
      await tester.tap(find.text('Hide Duo when sharing your screen'));
      await tester.pump();
      expect(store.value.hideFromScreenShare, isTrue);
    });
  });

  testWidgets('Settings → Privacy & data shows the switch', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(980, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final runner = _FakeRunner()..install();

    final (workspace, controller, retention, store) = (await tester.runAsync(
      () async {
        final workspace = await Directory.systemTemp.createTemp(
          'agp-screen-share-settings-',
        );
        final store = UiPreferencesStore.inMemory();
        final controller = await DesktopController.open(
          workspace,
          uiPreferences: store,
        );
        final capture = await DesktopCaptureHost.open(controller.directory);
        final headsUp = DesktopHeadsUp(
          controller.directory,
          connection: () => null,
        );
        final retention = DesktopRetention(
          controller: controller,
          capture: capture,
          headsUp: headsUp,
          transcribing: () => false,
        );
        addTearDown(() async {
          await retention.stop();
          retention.dispose();
          headsUp.dispose();
          await capture.close();
          await controller.close();
          store.dispose();
          await workspace.delete(recursive: true);
        });
        return (workspace, controller, retention, store);
      },
    ))!;
    expect(workspace.existsSync(), isTrue);
    final privacy = ScreenSharePrivacy(supported: true);
    addTearDown(privacy.dispose);
    await tester.runAsync(() => privacy.follow(store));

    await tester.pumpWidget(
      _themed(
        store,
        DesktopSettingsPage(
          controller: controller,
          profiles: null,
          capture: null,
          uiPreferences: store,
          screenPrivacy: privacy,
          retention: retention,
          resetWorkspace: (_) async {},
          leave: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Privacy & data').first);
    // Storage sizes load from disk.
    await tester.runAsync(() async {
      final clock = Stopwatch()..start();
      while (find.text('Retention').evaluate().isEmpty &&
          clock.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Screen sharing'), findsOneWidget);
    expect(find.text('Hide Duo when sharing your screen'), findsOneWidget);
    expect(find.text('Hidden from screen share'), findsOneWidget);
    expect(runner.hiddenValues, [true]);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'privacy-data-screen-share');

    await tester.pumpWidget(const SizedBox());
  });
}
