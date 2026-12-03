import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_openrouter.dart';
import 'package:agp/desktop_settings_form.dart';
import 'package:agp/desktop_settings_page.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/settings/usage_page.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory workspace;
  late DesktopUsage ledger;
  final today = DateTime(2026, 12, 3, 16);
  late DateTime clock;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync();
    clock = today;
    ledger = DesktopUsage(workspace, now: () => clock);
  });

  tearDown(() {
    ledger.dispose();
    workspace.deleteSync(recursive: true);
  });

  void seed() {
    for (final (day, count) in [4, 1, 0, 7, 15, 3, 8].indexed) {
      clock = today.subtract(Duration(days: 6 - day, hours: 1));
      for (var i = 0; i < count; i++) {
        final provider = i.isEven
            ? LiveProvider.openrouter
            : LiveProvider.openai;
        ledger.begin(
          provider,
          i.isEven ? 'openai/gpt-5-mini' : 'gpt-6.1-terra',
          i % 3 == 0 ? UsageFeature.headsUp : UsageFeature.chat,
        )!(
          true,
          ProviderUsage(
            inputTokens: 3200 + i * 500,
            cacheReadTokens: i % 3 == 0 ? 1024 : 0,
            outputTokens: 520 + i * 55,
            cost: i.isEven ? 0.004837 + i * 0.0009 : null,
          ),
        );
      }
    }
    ledger.begin(
      LiveProvider.deepgram,
      'nova-3',
      UsageFeature.transcription,
      audioUsdPerMinute: 0.0043,
    )!(true, const ProviderUsage(), audioSeconds: 125);
  }

  Widget app(Widget child, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: UiPreferences.defaults.themeDataFor(brightness),
        home: Scaffold(body: child),
      );

  testWidgets('Usage is reachable from workspace settings', (tester) async {
    final controller = await tester.runAsync(
      () => DesktopController.open(workspace),
    );
    addTearDown(() => controller!.close());
    await tester.pumpWidget(
      app(
        DesktopSettingsPage(
          controller: controller!,
          profiles: null,
          capture: null,
          leave: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usage').first);
    await tester.pumpAndSettle();
    expect(find.text('All providers'), findsOneWidget);
    expect(find.text('No provider activity in this range.'), findsOneWidget);
  });

  testWidgets(
    'filters provider and range, switches metrics and groups by day',
    (tester) async {
      seed();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        app(
          SettingsScroll(
            child: UsagePage(ledger: ledger, now: () => today),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Total cost'), findsOneWidget);
      expect(find.byType(LineChart), findsOneWidget);
      await tester.tap(find.byTooltip('Filter by provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI').last);
      await tester.pumpAndSettle();
      expect(find.text('OpenRouter'), findsNothing);
      await tester.tap(find.byTooltip('Filter by provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All providers').last);
      await tester.pumpAndSettle();
      expect(find.text('OpenRouter'), findsOneWidget);
      await tester.tap(find.byTooltip('Select usage range'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Past 24h'));
      await tester.pumpAndSettle();
      expect(
        find.text('9 requests or sessions  ·  API estimate'),
        findsOneWidget,
      );
      await tester.tap(find.text('Tokens').first);
      await tester.pumpAndSettle();
      expect(find.text('Tokens by type'), findsOneWidget);
      await tester.ensureVisible(find.text('Day').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day').first);
      await tester.pumpAndSettle();
      expect(find.text('2026-12-03'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Limits shows live key values and in-range audio minutes', (
    tester,
  ) async {
    seed();
    const token = 'fixture-openrouter-key-only';
    final credential = ProviderCredential(LiveProvider.openrouter, token);
    var requests = 0;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url, Uri.https('openrouter.ai', '/api/v1/key'));
      expect(request.headers['authorization'], 'Bearer $token');
      expect(request.followRedirects, isFalse);
      requests++;
      return http.Response(
        requests == 1
            ? '{"data":{"limit":200,"limit_remaining":150,"label":"ignored"}}'
            : '{"data":{"limit":null,"limit_remaining":null}}',
        200,
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(
            ledger: ledger,
            now: () => today,
            routerKeys: [(label: 'Work key', credential: credential)],
            loadLimit: (credential) =>
                OpenRouterCatalog(credential, client: client).keyLimit(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    expect(find.text('75% left'), findsOneWidget);
    expect(find.text(r'$150.00 remaining  ·  $200.00 limit'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('2.08 audio min used'), findsOneWidget);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('n/a remaining  ·  No key limit'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(requests, 2);
  });

  final screenPath = Platform.environment['AGP_USAGE_SCREEN_DIR'];
  if (screenPath != null) {
    testWidgets('capture the populated Usage page', (tester) async {
      seed();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 1450);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(() async {
        final font = FontLoader('Lato');
        for (final weight in ['Regular', 'Semibold', 'Bold']) {
          font.addFont(
            File('assets/fonts/Lato-$weight.ttf')
                .readAsBytes()
                .then(ByteData.sublistView),
          );
        }
        await font.load();
        final iconPath = Platform.environment['AGP_USAGE_ICON_FONT'];
        if (iconPath != null) {
          await (FontLoader('MaterialIcons')..addFont(
                File(iconPath).readAsBytes().then(ByteData.sublistView),
              ))
              .load();
        }
      });
      for (final brightness in Brightness.values) {
        final key = GlobalKey();
        await tester.pumpWidget(
          app(
            RepaintBoundary(
              key: key,
              child: SettingsScroll(
                maxWidth: 1002,
                child: UsagePage(ledger: ledger, now: () => today),
              ),
            ),
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Select usage range'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Past 7 days'));
        await tester.pumpAndSettle();
        final render =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage();
          try {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File('$screenPath/usage-${brightness.name}.png')
                .writeAsBytesSync(png!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }
    });
  }
}
