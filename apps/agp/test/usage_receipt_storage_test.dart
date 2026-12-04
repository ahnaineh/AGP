import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

const _rawId = 'gen-session-with-active-reader';
final _credential = ProviderCredential(
  LiveProvider.openrouter,
  'session-fixture-receipt-key',
);

void main() {
  late Directory workspace;
  late DesktopUsage ledger;
  setUp(() {
    workspace = Directory.systemTemp.createTempSync();
    ledger = DesktopUsage(workspace);
  });
  tearDown(() {
    ledger.dispose();
    workspace.deleteSync(recursive: true);
  });

  String dbPath() => '${workspace.path}/${DesktopUsage.fileName}';
  UsageTotals total(DesktopUsage ledger) =>
      ledger.report(from: DateTime(2020), through: DateTime(2040)).total;

  void dispatch(MockClient client) {
    addTearDown(client.close);
    ledger.begin(
      LiveProvider.openrouter,
      'openai/gpt-5-mini',
      UsageFeature.chat,
    )!(
      false,
      const ProviderUsage().withOpenRouterReceipt(
        _credential,
        _rawId,
        lookup: true,
        successfulBody: false,
        transport: client,
      ),
    );
  }

  test(
    'a crash snapshot opens pending rows as unknown without a restart lookup',
    () async {
      final hit = Completer<void>();
      var gets = 0;
      dispatch(
        MockClient((_) async {
          gets++;
          if (!hit.isCompleted) hit.complete();
          return http.Response('{}', 429, headers: {'retry-after': '3600'});
        }),
      );
      await hit.future;
      expect(total(ledger).pendingCosts, 1);
      final crashed = Directory('${workspace.path}/snapshot')..createSync();
      final original = sqlite3.open(dbPath());
      try {
        original.execute('VACUUM INTO ?', [
          '${crashed.path}/${DesktopUsage.fileName}',
        ]);
      } finally {
        original.close();
      }
      await http.runWithClient(
        () async {
          final reopened = await DesktopController.open(
            crashed,
            providerKeyring: ControlledKeyring(),
          );
          try {
            final db = sqlite3.open('${crashed.path}/${DesktopUsage.fileName}');
            try {
              expect(
                db.select('SELECT state FROM provider_usage').single['state'],
                'complete',
              );
            } finally {
              db.close();
            }
            final report = total(reopened.usage);
            expect(report.pendingCosts, 0);
            expect(report.unknownCosts, 1);
            expect(report.approximateCost, isTrue);
            expect(gets, 1);
          } finally {
            await reopened.close();
          }
        },
        () => MockClient((_) async {
          gets++;
          return http.Response('{"data":{"total_cost":0.047}}', 200);
        }),
      );
    },
  );

  test('opening a workspace leaves existing tables intact and adds no lookup columns', () {
    final existing = sqlite3.open(dbPath());
    try {
      existing.execute('CREATE TABLE workspace_fixture (value TEXT NOT NULL)');
      existing.execute("INSERT INTO workspace_fixture VALUES ('keep')");
    } finally {
      existing.close();
    }
    ledger.begin(LiveProvider.local, 'fixture', UsageFeature.chat)!(
      true,
      const ProviderUsage(),
    );
    final db = sqlite3.open(dbPath());
    try {
      final columns = db
          .select('PRAGMA table_info(provider_usage)')
          .map((r) => r['name']);
      expect(
        columns,
        isNot(
          contains(
            anyOf(
              'next_attempt_at',
              'generation_id',
              'generation_scope',
              'lookup_attempts',
            ),
          ),
        ),
      );
      expect(db.select('SELECT cost FROM provider_usage').single['cost'], 0);
      expect(
        db.select('SELECT value FROM workspace_fixture').single['value'],
        'keep',
      );
    } finally {
      db.close();
    }
  });

  test(
    'settlement retries the WAL checkpoint after a report releases its reader',
    () async {
      final started = Completer<void>(), response = Completer<http.Response>();
      dispatch(
        MockClient((_) async {
          started.complete();
          return response.future;
        }),
      );
      await started.future;
      final reader = sqlite3.open(dbPath(), mode: OpenMode.readOnly);
      try {
        reader.execute('BEGIN');
        reader.select('SELECT count(*) FROM provider_usage');
        response.complete(http.Response('{"data":{"total_cost":0.047}}', 200));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(total(ledger).cost, .047);
        reader.execute('COMMIT');
      } finally {
        reader.close();
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final wal = File('${dbPath()}-wal');
      expect(wal.existsSync() ? wal.lengthSync() : 0, 0);
      expect(
        workspace.listSync().whereType<File>().any(
          (file) => latin1.decode(file.readAsBytesSync()).contains(_rawId),
        ),
        isFalse,
      );
    },
  );

  test('overflowing decimal Retry-After waits one hour', () async {
    var gets = 0;
    dispatch(
      MockClient((_) async {
        gets++;
        return gets == 1
            ? http.Response('{}', 429, headers: {'retry-after': '9' * 40})
            : http.Response('{"data":{"total_cost":0.047}}', 200);
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 410));
    expect(gets, 1);
    expect(total(ledger).pendingCosts, 1);
  });
}
