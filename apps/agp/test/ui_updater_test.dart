import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/ui/settings/settings_kit.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp/updater/desktop_updater.dart';
import 'package:agp/updater/update_install.dart';
import 'package:agp/updater/update_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

/// Set to a folder to write PNGs of the update UI.
const _screensEnv = 'AGP_UPDATER_SCREENS';
const _surface = ValueKey('updater-test-surface');
const _base = 'https://github.com/ahnaineh/AGP/releases/download/v0.2.0';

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

/// Taps [finder] in the real async zone, so the file and HTTP work it starts
/// can finish, then waits for [done].
Future<void> _tapAndWait(
  WidgetTester tester,
  Finder finder,
  bool Function() done,
) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    final clock = Stopwatch()..start();
    while (!done() && clock.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(done(), isTrue);
}

Widget _app(DesktopUpdater updater) => RepaintBoundary(
  key: _surface,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAgpThemeData(
      tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
    ),
    builder: (context, child) => MediaQuery(
      // Reduced motion keeps Duo still, so frames settle.
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => ColoredBox(
          color: AgpThemeTokens.of(context).canvas,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SettingsPageHeader(
                        title: 'Advanced',
                        subtitle:
                            'Updates, local search model and workspace '
                            'location.',
                      ),
                      UpdateSettingsGroup(updater),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                SizedBox(width: 400, child: UpdateBanner(updater)),
              ],
            ),
          ),
        ),
      ),
    ),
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

  late Directory temp;
  late List<Uri> requested;
  late String sums;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('duo-ui-updater-');
    requested = [];
    // Deliberately wrong, so a download is refused.
    sums = '${'0' * 64}  duo-linux-x64.tar.gz\n';
  });
  tearDown(() => temp.deleteSync(recursive: true));

  http.Client fakeGitHub() => MockClient((request) async {
    requested.add(request.url);
    final path = request.url.path;
    if (path.endsWith('/releases/latest')) {
      return http.Response(
        jsonEncode({
          'tag_name': 'v0.2.0',
          'html_url': 'https://github.com/ahnaineh/AGP/releases/tag/v0.2.0',
          'body': '',
          'assets': [
            for (final name in [
              'duo-linux-x64.tar.gz',
              'SHA256SUMS',
              'latest.json',
            ])
              {'name': name, 'browser_download_url': '$_base/$name'},
          ],
        }),
        200,
      );
    }
    if (path.endsWith('latest.json')) {
      return http.Response(
        jsonEncode({
          'version': '0.2.0',
          'notes':
              '## What\'s new\n'
              '- Ctrl+K finds meetings, notes and settings\n'
              '- Heads Up cards show the source line\n'
              '- Faster local search on long meetings',
          'assets': {
            'linux-x64': {
              'name': 'duo-linux-x64.tar.gz',
              'url': '$_base/duo-linux-x64.tar.gz',
              'size': 4,
            },
          },
        }),
        200,
      );
    }
    if (path.endsWith('SHA256SUMS')) return http.Response(sums, 200);
    if (path.endsWith('.tar.gz')) return http.Response('fake', 200);
    return http.Response('', 404);
  });

  DesktopUpdater makeUpdater() => DesktopUpdater(
    settingsDirectory: Directory(p.join(temp.path, 'settings')),
    workDirectory: Directory(p.join(temp.path, 'work')),
    client: fakeGitHub(),
    platform: UpdatePlatform.linuxX64,
    current: AppVersion.parse('0.1.0'),
    installable: true,
    layout: InstallLayout(Directory(p.join(temp.path, 'Duo')), 'agp'),
    openFolder: (_) async {},
    startupDelay: Duration.zero,
  );

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(1040, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('Check for updates shows the banner with notes and choices', (
    tester,
  ) async {
    size(tester);
    final updater = makeUpdater();
    addTearDown(updater.dispose);
    await tester.pumpWidget(_app(updater));

    expect(find.text('Duo 0.1.0'), findsOneWidget);
    expect(find.text('Automatically check for updates'), findsOneWidget);
    expect(find.byKey(UpdateBanner.cardKey), findsNothing);

    await _tapAndWait(
      tester,
      find.byKey(UpdateSettingsGroup.checkButtonKey),
      () => updater.status == UpdateStatus.available,
    );

    expect(requested.first.host, 'api.github.com');
    expect(find.byKey(UpdateBanner.cardKey), findsOneWidget);
    expect(find.text('Duo 0.2.0 is ready'), findsNWidgets(2));
    expect(find.textContaining('Ctrl+K finds meetings'), findsNWidgets(2));
    // The banner and the Settings group both offer it; only the banner has
    // "Later", because Later only hides the banner.
    expect(find.byKey(UpdateSettingsGroup.offerKey), findsOneWidget);
    expect(find.text('Download & restart'), findsNWidgets(2));
    expect(find.text('Later'), findsOneWidget);
    expect(find.text('Skip this version'), findsNWidgets(2));
    expect(find.text('Duo 0.2.0 is available.'), findsOneWidget);
    expect(find.textContaining('## '), findsNothing);
    await _capture(tester, 'update-available');

    await tester.tap(find.text('Later'));
    await tester.pump();
    expect(find.byKey(UpdateBanner.cardKey), findsNothing);
    // Settings still offers it after "Later".
    expect(find.text('Duo 0.2.0 is available.'), findsOneWidget);
    expect(find.byKey(UpdateSettingsGroup.offerKey), findsOneWidget);
  });

  testWidgets('A download started in Settings shows its refusal there', (
    tester,
  ) async {
    size(tester);
    final updater = makeUpdater();
    addTearDown(updater.dispose);
    await tester.pumpWidget(_app(updater));
    await _tapAndWait(
      tester,
      find.byKey(UpdateSettingsGroup.checkButtonKey),
      () => updater.status == UpdateStatus.available,
    );

    // The Settings overlay covers the banner, so Settings must show the
    // whole flow on its own.
    await tester.tap(find.text('Later'));
    await tester.pump();
    expect(find.byKey(UpdateBanner.cardKey), findsNothing);
    final inSettings = find.byKey(UpdateSettingsGroup.offerKey);
    await _tapAndWait(
      tester,
      find.descendant(
        of: inSettings,
        matching: find.text('Download & restart'),
      ),
      () => updater.error != null && !updater.busy,
    );

    expect(
      find.descendant(
        of: inSettings,
        matching: find.textContaining("didn't match its published checksum"),
      ),
      findsOneWidget,
    );
    expect(updater.status, UpdateStatus.available);
    expect(
      File(p.join(temp.path, 'work', '0.2.0', 'duo-linux-x64.tar.gz'))
          .existsSync(),
      isFalse,
    );
    await _capture(tester, 'update-checksum-refused');
  });

  testWidgets('Skip this version hides the automatic offer', (tester) async {
    size(tester);
    final updater = makeUpdater();
    addTearDown(updater.dispose);
    await tester.pumpWidget(_app(updater));
    await tester.runAsync(() => updater.check(automatic: true));
    await tester.pump();
    expect(find.byKey(UpdateBanner.cardKey), findsOneWidget);

    await _tapAndWait(
      tester,
      find.descendant(
        of: find.byKey(UpdateBanner.cardKey),
        matching: find.text('Skip this version'),
      ),
      () => updater.skippedVersion == '0.2.0',
    );
    expect(find.byKey(UpdateBanner.cardKey), findsNothing);

    await tester.runAsync(() => updater.check(automatic: true));
    await tester.pump();
    expect(find.byKey(UpdateBanner.cardKey), findsNothing);
  });

  testWidgets('Turning off automatic checks is saved', (tester) async {
    size(tester);
    final updater = makeUpdater();
    addTearDown(updater.dispose);
    await tester.pumpWidget(_app(updater));
    await _tapAndWait(
      tester,
      find.byType(Switch),
      () =>
          File(p.join(temp.path, 'settings', DesktopUpdater.settingsFileName))
              .existsSync(),
    );
    expect(updater.autoCheck, isFalse);
    expect(find.byType(Switch).evaluate().single.widget, isA<Switch>());
    expect((tester.widget<Switch>(find.byType(Switch))).value, isFalse);
  });

  test('plainReleaseNotes drops Markdown headings and bullets', () {
    expect(
      plainReleaseNotes("## What's new\n- **Find** palette\n  * nested"),
      "What's new\n• Find palette\n  • nested",
    );
  });
}
