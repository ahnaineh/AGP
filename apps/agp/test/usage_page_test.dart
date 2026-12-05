import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_openrouter.dart';
import 'package:agp/desktop_settings_form.dart';
import 'package:agp/desktop_settings_page.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp/ui/duo/duo_loader.dart';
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
import 'package:sqlite3/sqlite3.dart' show sqlite3;

class _ProbeUsage extends DesktopUsage {
  _ProbeUsage(super.workspace, {super.now});

  int queries = 0;

  @override
  UsageReport report({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) {
    queries++;
    return super.report(from: from, through: through, provider: provider);
  }

  @override
  Future<UsageReport> reportAsync({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) async => report(from: from, through: through, provider: provider);
}

class _UnreadableUsage extends DesktopUsage {
  _UnreadableUsage(super.workspace);

  @override
  Future<UsageReport> reportAsync({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) async => throw StateError('simulated ledger read failure');
}

void main() {
  late Directory workspace;
  late DesktopUsage ledger;
  final today = DateTime(2026, 12, 3, 16);
  late DateTime clock;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync();
    clock = today;
    ledger = _ProbeUsage(workspace, now: () => clock);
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

  for (final provisional in [false, true]) {
    testWidgets(
      'subtotals and shares are approximate with ${provisional ? 'provisional' : 'unknown'} costs',
      (tester) async {
        ledger.begin(
          LiveProvider.openrouter,
          'openai/gpt-5-mini',
          UsageFeature.chat,
        )!(true, const ProviderUsage(cost: .50, cacheSavings: .05));
        ledger.begin(
          LiveProvider.openai,
          'gpt-6.1-terra',
          UsageFeature.headsUp,
        )!(
          false,
          provisional
              ? const ProviderUsage(cost: 0).withUnconfirmedCharge()
              : const ProviderUsage(unconfirmedCharge: true),
        );

        await tester.pumpWidget(
          app(
            SettingsScroll(
              child: UsagePage(ledger: ledger, now: () => today),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(r'≈$0.50'), findsWidgets);
        final notItemized = find
            .ancestor(of: find.text('Not itemized'), matching: find.byType(Row))
            .first;
        final savings = find
            .ancestor(
              of: find.text('Cache savings'),
              matching: find.byType(Column),
            )
            .first;
        final router = find.byKey(const ValueKey('usage-row-OpenRouter'));
        expect(
          find.descendant(of: router, matching: find.text('≈100%')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: notItemized, matching: find.text(r'≈$0.5000')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: savings, matching: find.text(r'≈$0.05')),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('a failed first ledger read shows an error without zero totals', (
    tester,
  ) async {
    ledger.dispose();
    ledger = _UnreadableUsage(workspace);
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Usage history is unavailable.'), findsOneWidget);
    expect(find.text(r'$0'), findsNothing);
    expect(find.textContaining('0 requests'), findsNothing);
    expect(find.text('No provider activity in this range.'), findsNothing);
    expect(find.text('Totals'), findsNothing);
  });

  for (final (name, charge, opened, after) in [
    (
      'expires a 24-hour charge without switching tabs',
      DateTime.utc(2026, 12, 3),
      DateTime.utc(2026, 12, 3, 23, 59, 59),
      DateTime.utc(2026, 12, 4, 0, 0, 1),
    ),
    (
      'expires a 24-hour charge across the DST repeated hour',
      DateTime.parse('2026-10-31T02:00:00-04:00'),
      DateTime.parse('2026-11-01T01:59:59-04:00'),
      DateTime.parse('2026-11-01T01:00:01-05:00'),
    ),
  ]) {
    testWidgets(name, (tester) async {
      clock = charge;
      ledger.begin(
        LiveProvider.openrouter,
        'openai/gpt-5-mini',
        UsageFeature.chat,
      )!(true, const ProviderUsage(cost: 12));
      clock = opened;
      await tester.pumpWidget(
        app(
          SettingsScroll(
            child: UsagePage(ledger: ledger, now: () => clock),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select usage range'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Past 24h'));
      await tester.pumpAndSettle();
      expect(find.text(r'$12.00'), findsWidgets);
      clock = after;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(r'$12.00'), findsNothing);
      await tester.tap(find.text('Tokens'));
      await tester.pumpAndSettle();
      expect(find.text('0 requests'), findsOneWidget);
    });
  }

  testWidgets('shows an active transcription as in progress', (tester) async {
    ledger.begin(LiveProvider.deepgram, 'nova-3', UsageFeature.transcription);
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 in progress'), findsOneWidget);
    expect(find.text('1 failed request'), findsNothing);
  });

  testWidgets('labels a true share below 1% even if allocated one point', (
    tester,
  ) async {
    ledger.begin(
      LiveProvider.openrouter,
      'openai/gpt-5-mini',
      UsageFeature.chat,
    )!(true, const ProviderUsage(cost: .991));
    ledger.begin(LiveProvider.openai, 'gpt-6.1-terra', UsageFeature.chat)!(
      true,
      const ProviderUsage(cost: .009),
    );
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rows = find.byType(DataTable);
    expect(
      find.descendant(of: rows, matching: find.text('<1%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rows, matching: find.text('99%')),
      findsOneWidget,
    );
  });

  testWidgets('refreshes an observation age while Limits stays open', (
    tester,
  ) async {
    ledger.begin(LiveProvider.openai, 'gpt-6.1-terra', UsageFeature.chat)!(
      true,
      const ProviderUsage(
        rateLimits: (
          requests: 100,
          requestsRemaining: 90,
          tokens: null,
          tokensRemaining: null,
        ),
      ),
    );
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => clock),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    expect(find.text('gpt-6.1-terra · observed just now'), findsOneWidget);
    clock = today.add(const Duration(minutes: 15));
    await tester.pump(const Duration(minutes: 15));
    await tester.pumpAndSettle();
    expect(find.text('gpt-6.1-terra · observed 15m ago'), findsOneWidget);
  });

  testWidgets('minimizing the native window suppresses report queries', (
    tester,
  ) async {
    final probe = ledger as _ProbeUsage;
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => clock),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(probe.queries, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.pumpAndSettle();
    ledger.clear();
    clock = today.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
    expect(probe.queries, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(probe.queries, 2);
  });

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
    await tester.tap(find.text('Privacy & data').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usage').first);
    await tester.pump();
    // The ledger is read with real I/O, and Duo animates until it is done.
    // A loaded CI runner can take well over a fixed sleep, so wait (bounded)
    // for the read to finish before settling.
    final clock = Stopwatch()..start();
    do {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    } while (find.byType(DuoLoader).evaluate().isNotEmpty &&
        clock.elapsed < const Duration(seconds: 30));
    expect(find.byType(DuoLoader), findsNothing);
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
      expect(find.byType(BarChart), findsOneWidget);
      await tester.tap(find.byTooltip('Filter by provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI').last);
      await tester.pumpAndSettle();
      expect(find.text('OpenRouter'), findsNothing);
      await tester.tap(find.byTooltip('Filter by provider'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All providers').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('usage-row-OpenRouter')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Select usage range'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Past 24h'));
      await tester.pumpAndSettle();
      expect(find.text('9 requests · API estimate'), findsOneWidget);
      await tester.tap(find.text('Tokens').first);
      await tester.pumpAndSettle();
      expect(find.text('Tokens by type'), findsOneWidget);
      await tester.ensureVisible(find.text('Day').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day').first);
      await tester.pumpAndSettle();
      expect(find.text('2026-12-03'), findsOneWidget);
    },
  );

  testWidgets(
    'Limits shows credit used and falls back when limits are unavailable',
    (tester) async {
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
      expect(find.text('75% left', findRichText: true), findsOneWidget);
      expect(find.text(r'$50.00 of $200.00 used'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.25,
      );
      expect(find.text('No limit data from this provider.'), findsNWidgets(4));
      expect(find.text('Codex'), findsNothing);
      expect(find.text('2.1 min audio used in this period'), findsOneWidget);
      expect(find.text('0.0 min audio used in this period'), findsOneWidget);
      expect(find.textContaining('Resets'), findsNothing);
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('No limit data from this provider.'), findsNWidgets(5));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(requests, 2);
    },
  );

  testWidgets('Limits names the model and age of a saved observation', (
    tester,
  ) async {
    clock = today.subtract(const Duration(minutes: 5));
    ledger.begin(LiveProvider.codex, 'agent-default', UsageFeature.chat)!(
      true,
      const ProviderUsage(inputTokens: 20),
    );
    ledger.begin(LiveProvider.openai, 'gpt-6.1-terra', UsageFeature.chat)!(
      false,
      const ProviderUsage(
        rateLimits: (
          requests: 100,
          requestsRemaining: 90,
          tokens: null,
          tokensRemaining: null,
        ),
      ),
    );
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    expect(find.text('gpt-6.1-terra · observed 5m ago'), findsOneWidget);
    expect(find.text('10 of 100 requests used'), findsOneWidget);
    expect(find.text('Codex'), findsOneWidget);
  });

  testWidgets('hides unused buckets and marks zero-activity feature rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    final row = find.byKey(const ValueKey('usage-row-Heads Up'));
    expect(
      find.descendant(of: row, matching: find.text('No usage')),
      findsOneWidget,
    );
    expect(find.descendant(of: row, matching: find.text('—')), findsNothing);
    expect(
      find.descendant(of: row, matching: find.byType(Text)),
      findsNWidgets(2),
    );
    expect(find.text('Cache writes'), findsNothing);
    expect(find.text('Cache write'), findsNothing);
    expect(find.text('Cache read'), findsNothing);
    expect(find.text('Not itemized'), findsNothing);
    expect(find.text('Local · free'), findsOneWidget);

    ledger.begin(
      LiveProvider.anthropic,
      'claude-sonnet-4-6',
      UsageFeature.headsUp,
    )!(
      true,
      const ProviderUsage(
        inputTokens: 1000,
        cacheWriteTokens: 500,
        outputTokens: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cache writes'), findsOneWidget);
    expect(find.text('Cache write'), findsOneWidget);
    expect(find.text('Cache read'), findsNothing);
  });

  testWidgets(
    'formats known, unknown and estimated prices and displays speech minutes',
    (tester) async {
      void record(
        LiveProvider provider,
        String model,
        UsageFeature feature,
        ProviderUsage usage,
      ) {
        ledger.begin(provider, model, feature)!(true, usage);
      }

      record(
        LiveProvider.openrouter,
        'model/sub-dollar',
        UsageFeature.chat,
        const ProviderUsage(cost: 0.3411),
      );
      record(
        LiveProvider.openrouter,
        'model/over-dollar',
        UsageFeature.chat,
        const ProviderUsage(cost: 12.4),
      );
      record(
        LiveProvider.openrouter,
        'model/below-a-cent',
        UsageFeature.chat,
        const ProviderUsage(cost: 0.0049),
      );
      record(
        LiveProvider.openrouter,
        'model/less-than-a-cent',
        UsageFeature.chat,
        const ProviderUsage(cost: 0.009),
      );
      record(
        LiveProvider.openrouter,
        'model/zero',
        UsageFeature.chat,
        const ProviderUsage(cost: 0),
      );
      record(
        LiveProvider.openai,
        'unpriced-model',
        UsageFeature.headsUp,
        const ProviderUsage(outputTokens: 5),
      );
      record(
        LiveProvider.deepgram,
        'nova-3',
        UsageFeature.transcription,
        const ProviderUsage(audioSeconds: 1080),
      );
      record(
        LiveProvider.gemini,
        'gemini-2.5-flash',
        UsageFeature.summaries,
        const ProviderUsage(inputTokens: 1000, outputTokens: 8),
      );
      await tester.pumpWidget(
        app(
          SettingsScroll(
            child: UsagePage(ledger: ledger, now: () => today),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(r'$0.34'), findsAtLeastNWidgets(1));
      expect(find.text(r'$12.40'), findsAtLeastNWidgets(1));
      expect(find.text(r'$0.0049'), findsAtLeastNWidgets(1));
      expect(find.text(r'$0.0090'), findsAtLeastNWidgets(1));
      expect(find.text(r'$0.00'), findsNothing);
      expect(find.text(r'$0'), findsAtLeastNWidgets(1));
      expect(
        find.text(r'≈$0.0003', findRichText: true),
        findsAtLeastNWidgets(1),
      );
      final unknown = find.byKey(const ValueKey('usage-row-Heads Up'));
      expect(
        find.descendant(of: unknown, matching: find.text('—')),
        findsNWidgets(2),
      );
      expect(find.text('18.0 min audio'), findsNWidgets(3));
      final table = find.byType(DataTable);
      expect(
        find.descendant(of: table, matching: find.text('Usage')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: table, matching: find.text('5 tokens')),
        findsOneWidget,
      );
      expect(find.textContaining('n/a tokens'), findsNothing);
    },
  );

  testWidgets('stacks below 840 and uses a 300 px summary at 840', (
    tester,
  ) async {
    seed();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [839.0, 840.0, 1280.0]) {
      tester.view.physicalSize = Size(width, 850);
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: UsagePage(ledger: ledger, now: () => today),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final summary = tester.getTopLeft(find.text('Total cost'));
      final chart = tester.getTopLeft(find.text('Daily cost'));
      if (width < 840) {
        expect(chart.dx, summary.dx);
        expect(chart.dy, greaterThan(summary.dy));
      } else {
        expect(chart.dx - summary.dx, 332);
        expect(chart.dy, summary.dy);
      }
      expect(tester.getSize(find.byType(BarChart)).height, 220);

      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'daily bars use round ticks, preserve empty days and show day totals',
    (tester) async {
      seed();
      await tester.pumpWidget(
        app(
          SettingsScroll(
            child: UsagePage(ledger: ledger, now: () => today),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Select usage range'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('7 days'));
      await tester.pumpAndSettle();

      BarChartData chart() =>
          tester.widget<BarChart>(find.byType(BarChart)).data;
      final cost = chart();
      expect(cost.gridData.horizontalInterval, .05);
      expect(cost.maxY, closeTo(.20, 1e-10));
      final bar = cost.barGroups.last;
      final rod = bar.barRods.single;
      expect(rod.rodStackItems, hasLength(3));
      final dots = [
        for (final provider in ['OpenRouter', 'OpenAI', 'Deepgram'])
          tester
              .widget<Icon>(
                find.descendant(
                  of: find.byKey(ValueKey('usage-row-$provider')),
                  matching: find.byType(Icon),
                ),
              )
              .color,
      ];
      expect(rod.rodStackItems.map((item) => item.color), dots);
      final tooltip = cost.barTouchData.touchTooltipData
          .getTooltipItem(bar, bar.x, rod, 0)!
          .text;
      expect(tooltip, startsWith('Dec 3\n'));
      expect(tooltip, contains(r'Deepgram  ≈$0.0090'));
      expect(tooltip, contains(r'Total  ≈$0.07'));
      final blank = cost.barGroups[3];
      expect(blank.barRods.single.toY, 0);
      expect(blank.barRods.single.rodStackItems, isEmpty);
      expect(find.text('Nov 29'), findsOneWidget);

      await tester.tap(find.text('Tokens'));
      await tester.pumpAndSettle();
      expect(find.text('Daily tokens'), findsOneWidget);
      final tokens = chart();
      expect(tokens.gridData.horizontalInterval, 50000);
      expect(tokens.barGroups[3].barRods.single.toY, 0);
      expect(tokens.barGroups.last.barRods.single.rodStackItems, hasLength(2));
    },
  );

  testWidgets(
    'includes not-itemized spend and gives tiny cost segments at least two pixels',
    (tester) async {
      seed();
      await tester.pumpWidget(
        app(
          SettingsScroll(
            child: UsagePage(ledger: ledger, now: () => today),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(r'≈$0.34'), findsAtLeastNWidgets(1));
      for (final tile in ['232K', '15.4K', '188K', '28.7K']) {
        expect(find.text(tile), findsOneWidget);
      }
      expect(find.text('Not itemized'), findsOneWidget);
      expect(find.text(r'≈$0.1861'), findsOneWidget);
      expect(
        find.textContaining('Provider total without a breakdown'),
        findsNothing,
      );
      final bar = find.byKey(const ValueKey('usage-type-bar'));
      final total = tester.getSize(bar).width;
      double width(String segment) =>
          tester.getSize(find.byKey(ValueKey('usage-type-$segment'))).width;
      expect(width('Cache read'), greaterThanOrEqualTo(2));
      expect(
        width('Input') +
            width('Cache read') +
            width('Output') +
            width('Not itemized'),
        closeTo(total, 1e-7),
      );
    },
  );

  testWidgets('shows ten breakdown rows before expanding', (tester) async {
    for (var i = 0; i < 12; i++) {
      ledger.begin(
        LiveProvider.openrouter,
        'model/fixture-$i',
        UsageFeature.chat,
      )!(true, ProviderUsage(cost: i + 1.0));
    }
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<DataTable>(find.byType(DataTable)).rows,
      hasLength(10),
    );
    final showAll = find.text('Show all');
    await tester.ensureVisible(showAll);
    await tester.pumpAndSettle();
    await tester.tap(showAll);
    await tester.pumpAndSettle();
    expect(
      tester.widget<DataTable>(find.byType(DataTable)).rows,
      hasLength(12),
    );
    expect(showAll, findsNothing);
  });

  testWidgets('shows reported totals, tiny costs, and allocated shares', (
    tester,
  ) async {
    final providers = [
      LiveProvider.openrouter,
      LiveProvider.openai,
      LiveProvider.anthropic,
      LiveProvider.gemini,
    ];
    for (final (index, provider) in providers.indexed) {
      ledger.begin(provider, 'fixture-$index', UsageFeature.chat)!(
        true,
        ProviderUsage(totalTokens: 1500, cost: index == 3 ? .00003 : .02),
      );
    }
    ledger.begin(LiveProvider.deepgram, 'nova-3', UsageFeature.transcription)!(
      false,
      const ProviderUsage(),
      audioSeconds: 60,
    );
    await tester.pumpWidget(
      app(
        SettingsScroll(
          child: UsagePage(ledger: ledger, now: () => today),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rows = find.byType(DataTable);
    expect(
      find.descendant(of: rows, matching: find.text('34%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rows, matching: find.text('33%')),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: rows, matching: find.text('<1%')),
      findsOneWidget,
    );
    expect(find.text(r'<$0.0001'), findsAtLeastNWidgets(2));
    await tester.tap(find.byTooltip('Filter by provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini').last);
    await tester.pumpAndSettle();
    final chart = tester.widget<BarChart>(find.byType(BarChart)).data;
    final bar = chart.barGroups.last;
    final tooltip = chart.barTouchData.touchTooltipData
        .getTooltipItem(bar, bar.x, bar.barRods.single, 0)!
        .text;
    expect(tooltip, contains(r'Total  <$0.0001'));
    expect(
      find.descendant(
        of: find.byType(BarChart),
        matching: find.text(r'<$0.0001'),
      ),
      findsWidgets,
    );
    await tester.tap(find.byTooltip('Filter by provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All providers').last);
    await tester.pumpAndSettle();
    expect(find.text('1 failed request'), findsOneWidget);
    await tester.tap(find.text('Tokens'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data == '6,000' &&
            (widget.style?.fontSize ?? 0) >= 25,
      ),
      findsOneWidget,
    );
    for (final label in ['Cached input', 'Uncached input', 'Output']) {
      final tile = find
          .ancestor(of: find.text(label).first, matching: find.byType(Column))
          .first;
      expect(
        find.descendant(of: tile, matching: find.text('—')),
        findsOneWidget,
      );
    }
  });

  testWidgets('Usage reuses reports and never queries while hidden', (
    tester,
  ) async {
    final probe = _ProbeUsage(workspace);
    final unrelated = ChangeNotifier();
    addTearDown(probe.dispose);
    addTearDown(unrelated.dispose);
    var visible = true;
    Widget tree() => app(
      ListenableBuilder(
        listenable: unrelated,
        builder: (context, _) => TickerMode(
          enabled: visible,
          child: SettingsScroll(
            child: UsagePage(ledger: probe, now: () => today),
          ),
        ),
      ),
    );

    await tester.pumpWidget(tree());
    await tester.pumpAndSettle();
    expect(probe.queries, 1);
    unrelated.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tokens'));
    await tester.pumpAndSettle();
    expect(
      probe.queries,
      1,
      reason: 'the same period and provider reuse the report',
    );

    visible = false;
    unrelated.notifyListeners();
    await tester.pumpAndSettle();
    probe.clear();
    unrelated.notifyListeners();
    await tester.pumpAndSettle();
    expect(probe.queries, 1, reason: 'no hidden queries');

    visible = true;
    unrelated.notifyListeners();
    await tester.pumpAndSettle();
    expect(probe.queries, 2, reason: 'reload the changed ledger when visible');
  });

  if (Platform.environment['AGP_USAGE_BENCHMARK'] != null) {
    testWidgets('measures warmed Usage rebuilds with 100000 entries in 30 days', (
      tester,
    ) async {
      ledger.dispose();
      ledger = DesktopUsage(workspace);
      ledger.report(from: today, through: today);
      final db = sqlite3.open('${workspace.path}/${DesktopUsage.fileName}');
      db.execute(
        '''
        WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n<100000)
        INSERT INTO provider_usage
          (occurred_ms, provider, model, feature, success, input_tokens, output_tokens, cost)
        SELECT ? - (n % 30) * 86400000 - (n % 1000) * 1000,
          'openai', 'gpt-6.1-terra', 'chat', 1, 2000, 100, .002 FROM seq
      ''',
        [today.millisecondsSinceEpoch],
      );
      db.close();
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      await tester.pumpWidget(
        app(
          ValueListenableBuilder<int>(
            valueListenable: rebuild,
            builder: (context, _, _) => SettingsScroll(
              child: UsagePage(ledger: ledger, now: () => today),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 800)),
      );
      await tester.pumpAndSettle();
      expect(find.text('100,000 requests · API estimate'), findsOneWidget);
      final samples = <int>[];
      for (var i = 0; i < 7; i++) {
        rebuild.value++;
        final clock = Stopwatch()..start();
        await tester.pump();
        samples.add(clock.elapsedMicroseconds);
      }
      samples.sort();
      stdout.writeln(
        'Usage rebuild median: ${samples[3] / 1000} ms (7 samples, 100000 rows)',
      );
    });
  }

  final screenPath = Platform.environment['AGP_USAGE_SCREEN_DIR'];
  if (screenPath != null) {
    testWidgets('capture the populated Usage page', (tester) async {
      seed();
      tester.view.devicePixelRatio = 1;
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
      for (final width in [1280, 720]) {
        tester.view.physicalSize = Size(
          width.toDouble(),
          width == 1280 ? 1250 : 1520,
        );
        for (final brightness in Brightness.values) {
          final key = GlobalKey();
          await tester.pumpWidget(
            app(
              RepaintBoundary(
                key: key,
                child: SettingsScroll(
                  maxWidth: UsagePage.maxWidth,
                  alignment: Alignment.topCenter,
                  child: UsagePage(ledger: ledger, now: () => today),
                ),
              ),
              brightness: brightness,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Select usage range'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('7 days'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final render =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await render.toImage();
            try {
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              File('$screenPath/usage-${brightness.name}-$width.png')
                  .writeAsBytesSync(png!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
      }
    });
  }
}
