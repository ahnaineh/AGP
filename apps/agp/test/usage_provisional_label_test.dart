import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_settings_form.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp/ui/settings/usage_page.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FixtureLedger extends DesktopUsage {
  FixtureLedger(super.workspace, {super.now});
  @override
  Future<UsageReport> reportAsync({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) async => report(from: from, through: through, provider: provider);
}

void main() {
  for (final (status, hasId) in [(408, true), (408, false), (200, false)]) {
    testWidgets(
      'Usage displays provisional inline zero for HTTP $status with generation ID=$hasId',
      (tester) async {
        final dt = DateTime(2026, 12, 4, 12);
        final dir = Directory.systemTemp.createTempSync();
        final ledger = FixtureLedger(dir, now: () => dt);
        final journal = RequestJournal.create('${dir.path}/request-journal');
        try {
          await tester.runAsync(() async {
            final reg = LiveModelRegistration(
              ai: Genkit(),
              provider: LiveProvider.openrouter,
              credential: ProviderCredential(
                LiveProvider.openrouter,
                'fixture-cost-label-authorization',
                usageScope: 'unavailable-profile',
              ),
              modelName: 'openai/gpt-5-mini',
              upstream: 'openai',
              beginUsage: ledger.begin,
              journal: journal,
              client: MockClient(
                (req) async => http.Response(
                  jsonEncode({
                    if (hasId) 'id': 'gen-cost-label',
                    'error': {'code': 408},
                    'usage': {'cost': 0},
                  }),
                  status,
                ),
              ),
            );
            await expectLater(
              reg.generate(ModelRequest(messages: [])),
              throwsA(isA<AgentFailure>()),
            );
          });
          await tester.pumpWidget(
            MaterialApp(
              theme: UiPreferences.defaults.themeDataFor(Brightness.light),
              home: Scaffold(
                body: SettingsScroll(
                  child: UsagePage(ledger: ledger, now: () => dt),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final labels = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data)
              .whereType<String>()
              .where((s) => s.contains(r'$') || s.contains('pending'))
              .toSet();
          expect(labels.any((s) => s.startsWith(r'≈$0')), true);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          journal.close();
          ledger.dispose();
          dir.deleteSync(recursive: true);
        }
      },
    );
  }
}
