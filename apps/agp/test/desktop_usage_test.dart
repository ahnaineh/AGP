import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

// Models a transport waiting for a connection before it pulls the request body.
class _HeldConnection extends http.BaseClient {
  _HeldConnection(this.destination);

  final Uri destination;
  final entered = Completer<void>();
  final release = Completer<void>();
  final finished = Completer<void>();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request.finalize();
    entered.complete();
    await release.future;
    try {
      final bytes = await body.toBytes();
      if (bytes.isNotEmpty) {
        await http.post(destination, body: bytes);
      }
    } on http.RequestAbortedException {
      // Cancellation while waiting must prevent the first body write.
    } finally {
      finished.complete();
    }
    return http.StreamedResponse(const Stream.empty(), 408);
  }
}

void main() {
  late Directory workspace;
  late DateTime now;
  late DesktopUsage ledger;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync();
    now = DateTime(2026, 12, 3, 12);
    ledger = DesktopUsage(workspace, now: () => now);
  });
  tearDown(() {
    ledger.dispose();
    workspace.deleteSync(recursive: true);
  });

  UsageReport report({LiveProvider? provider}) => ledger.report(
    from: DateTime(2026, 12, 2),
    through: DateTime(2026, 12, 3, 23, 59),
    provider: provider,
  );

  test('Stop prevents a POST waiting on a connection', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var posts = 0;
    server.listen((request) async {
      posts++;
      await request.drain<void>();
      await request.response.close();
    });
    final client = _HeldConnection(Uri.http('127.0.0.1:${server.port}', '/'));

    final journal = RequestJournal.create(p.join(workspace.path, 'held'));
    addTearDown(journal.close);
    final registration = LiveModelRegistration(
      ai: Genkit(),
      provider: LiveProvider.openrouter,
      credential: ProviderCredential(
        LiveProvider.openrouter,
        'fixture-key-for-accounting',
      ),
      journal: journal,
      modelName: 'openai/gpt-5-mini',
      upstream: 'openai',
      client: client,
      beginUsage: ledger.begin,
    );
    final cancel = CancellationController();
    final cancelled = expectLater(
      registration.generate(ModelRequest(messages: []), cancel: cancel.token),
      throwsA(isA<AgentFailure>().having((e) => e.code, 'code', 'cancelled')),
    );
    await client.entered.future;
    cancel.cancel();
    await cancelled;
    client.release.complete();
    await client.finished.future;
    expect(posts, 0);
    expect(report().total.cost, 0);
    expect(report().total.failures, 1);
  });

  for (final status in [408, 422]) {
    test('HTTP $status with a generation ID is reconciled', () async {
      final client = MockClient(
        (request) async => request.method == 'POST'
            ? http.Response(
                '{"error":{"metadata":{"generation_id":"gen-error"}}}',
                status,
              )
            : http.Response('{"data":{"total_cost":0.047}}', 200),
      );
      final journal = RequestJournal.create(p.join(workspace.path, 'error'));
      addTearDown(journal.close);
      final registration = LiveModelRegistration(
        ai: Genkit(),
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(
          LiveProvider.openrouter,
          'fixture-key-for-accounting',
        ),
        journal: journal,
        modelName: 'openai/gpt-5-mini',
        upstream: 'openai',
        client: client,
        beginUsage: ledger.begin,
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(report().total.cost, .047);
    });
  }

  test(
    'duplicate generation charges count once after reopening the ledger',
    () async {
      final client = MockClient(
        (_) async =>
            http.Response('{"id":"gen-duplicate","usage":{"cost":0.047}}', 422),
      );
      final journal = RequestJournal.create(p.join(workspace.path, 'dedup'));
      addTearDown(journal.close);
      LiveModelRegistration registration() => LiveModelRegistration(
        ai: Genkit(),
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(
          LiveProvider.openrouter,
          'fixture-key-for-accounting',
        ),
        journal: journal,
        modelName: 'openai/gpt-5-mini',
        upstream: 'openai',
        client: client,
        beginUsage: ledger.begin,
      );
      await expectLater(
        registration().generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>()),
      );
      ledger.dispose();
      ledger = DesktopUsage(workspace, now: () => now);
      await expectLater(
        registration().generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>()),
      );
      expect(report().total.cost, .047);
      expect(report().total.requests, 2);
    },
  );

  test(
    'pending generation survives reopening before a second lookup session',
    () async {
      await ledger.resumePendingOpenRouter(
        (scope) async => ProviderCredential(
          LiveProvider.openrouter,
          'fixture-key-for-accounting',
        ),
      );
      final delayed = Completer<http.Response>();
      final lookup = Completer<void>();
      final client = MockClient((request) {
        if (request.method == 'POST') {
          return Future.value(http.Response('{"id":"gen-reopen"}', 408));
        }
        if (!lookup.isCompleted) lookup.complete();
        return delayed.future;
      });
      final journal = RequestJournal.create(p.join(workspace.path, 'reopen'));
      addTearDown(journal.close);
      final registration = LiveModelRegistration(
        ai: Genkit(),
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(
          LiveProvider.openrouter,
          'fixture-key-for-accounting',
          usageScope: 'saved-fixture',
        ),
        journal: journal,
        modelName: 'openai/gpt-5-mini',
        upstream: 'openai',
        client: client,
        beginUsage: ledger.begin,
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>()),
      );
      await lookup.future;
      expect(report().total.pendingCosts, 1);
      ledger.dispose();
      ledger = DesktopUsage(workspace, now: () => now);
      delayed.complete(http.Response('{"data":{"total_cost":0.047}}', 200));
      expect(report().total.pendingCosts, 1);
      final retry = MockClient((request) async {
        expect(request.url.queryParameters, {'id': 'gen-reopen'});
        return http.Response('{"data":{"total_cost":0.047}}', 200);
      });
      addTearDown(retry.close);
      await ledger.resumePendingOpenRouter((scope) async {
        expect(scope, 'saved-fixture');
        return ProviderCredential(
          LiveProvider.openrouter,
          'fixture-key-for-accounting',
        );
      }, transport: retry);
      expect(report().total.cost, .047);
      expect(report().total.pendingCosts, 0);
    },
  );

  for (final reachable in [true, false]) {
    test(
      reachable
          ? 'cancelled OpenRouter generation reconciles the billed 0.047'
          : 'timed-out OpenRouter generation reports unknown after lookup retries',
      () async {
        final journal = RequestJournal.create(
          p.join(workspace.path, 'journal'),
        );
        addTearDown(journal.close);
        final delivered = Completer<void>();
        final body = StreamController<List<int>>(onListen: delivered.complete);
        var lookups = 0;
        final client = MockClient.streaming((request, requestBody) async {
          await requestBody.drain<void>();
          if (request.method == 'POST') {
            return http.StreamedResponse(
              body.stream,
              200,
              headers: {'x-generation-id': 'gen-fixture-123'},
            );
          }
          expect(request.url.path, '/api/v1/generation');
          expect(request.url.queryParameters, {'id': 'gen-fixture-123'});
          if (++lookups > 1 && reachable) {
            return http.StreamedResponse(
              Stream.value(utf8.encode('{"data":{"total_cost":0.047}}')),
              200,
            );
          }
          final status = lookups >= 3 ? 404 : 503;
          return http.StreamedResponse(Stream.value(utf8.encode('{}')), status);
        });
        addTearDown(client.close);
        final registration = LiveModelRegistration(
          ai: Genkit(),
          provider: LiveProvider.openrouter,
          credential: ProviderCredential(
            LiveProvider.openrouter,
            'fixture-key-for-accounting',
          ),
          journal: journal,
          modelName: 'openai/gpt-5-mini',
          upstream: 'openai',
          client: client,
          beginUsage: ledger.begin,
          limits: ProviderLimits(
            timeout: Duration(milliseconds: reachable ? 10000 : 40),
          ),
        );
        final cancel = CancellationController();
        final request = expectLater(
          registration.generate(
            ModelRequest(messages: []),
            cancel: cancel.token,
          ),
          throwsA(
            isA<AgentFailure>().having(
              (e) => e.code,
              'code',
              reachable ? 'cancelled' : 'provider_timeout',
            ),
          ),
        );
        await delivered.future;
        if (reachable) cancel.cancel();
        await request;
        expect(
          report().total.cost,
          isNull,
          reason: 'dispatch is not evidence of zero cost',
        );
        expect(report().total.pendingCosts, 1);
        expect(report().total.unknownCosts, 0);
        await body.close();
        final start = now;
        final deadline = Stopwatch()..start();
        while (lookups < (reachable ? 2 : 3) &&
            deadline.elapsed < const Duration(seconds: 4)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          now = start.add(deadline.elapsed);
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(lookups, reachable ? 2 : 3);
        expect(report().total.cost, reachable ? .047 : null);
        expect(report().total.unknownCosts, reachable ? 0 : 1);
        expect(report().total.failures, 1);
        expect(report().total.pendingCosts, 0);
      },
    );
  }

  test('legacy failed uploads omit unsupported estimates and keep reported charges', () {
    ledger.report(from: now, through: now);
    final db = sqlite3.open(p.join(workspace.path, DesktopUsage.fileName));
    try {
      for (final (provider, cost, estimated) in [
        ('deepgram', .0043, 1),
        ('openrouter', .032, 0),
      ]) {
        db.execute(
          '''
          INSERT INTO provider_usage
            (occurred_ms, provider, model, feature, success, audio_seconds, cost, estimated)
          VALUES (?, ?, 'fixture', 'transcription', 0, 60, ?, ?)
        ''',
          [now.millisecondsSinceEpoch, provider, cost, estimated],
        );
      }
    } finally {
      db.close();
    }
    ledger.begin(
      LiveProvider.deepgram,
      'confirmed',
      UsageFeature.transcription,
      audioUsdPerMinute: .0043,
    )!(false, const ProviderUsage(audioSeconds: 15), audioSeconds: 60);
    final total = report().total;
    expect(total.failures, 3);
    expect(total.audioSeconds, 15);
    expect(total.knownSpend, closeTo(.032 + .0043 / 4, 1e-10));
    expect(total.estimatedCosts, 1);
  });

  test('async report retains total-only billing on failed responses', () async {
    final old = ledger.report(from: now, through: now);
    expect(old.total.requests, 0);
    ledger.begin(
      LiveProvider.openrouter,
      'model/total-only',
      UsageFeature.chat,
    )!(
      false,
      ProviderUsage.fromResponse(LiveProvider.openrouter, {
        'usage': {'total_tokens': 1234, 'cost': 0.0312},
      }),
    );
    ledger.begin(LiveProvider.openrouter, 'model/rejected', UsageFeature.chat)!(
      false,
      const ProviderUsage(),
      audioSeconds: 60,
    );
    final total = (await ledger.reportAsync(from: now, through: now)).total;
    expect(total.tokens, 1234);
    expect(total.inputReports, 0);
    expect(total.outputReports, 0);
    expect(total.failures, 2);
    expect(total.audioSeconds, 0);
    expect(total.knownSpend, .0312);
  });

  test(
    'aggregates the selected window by provider, model, feature and day',
    () {
      now = DateTime(2026, 12, 1, 23, 59);
      ledger.begin(LiveProvider.openrouter, 'openai/test', UsageFeature.chat)!(
        true,
        const ProviderUsage(cost: 7),
      );
      now = DateTime(2026, 12, 2);
      ledger.begin(LiveProvider.openrouter, 'openai/test', UsageFeature.chat)!(
        true,
        const ProviderUsage(inputTokens: 400, outputTokens: 100, cost: 0.01),
      );
      ledger.begin(
        LiveProvider.openrouter,
        'openai/test',
        UsageFeature.translation,
      )!(
        false,
        const ProviderUsage(inputTokens: 50, outputTokens: 20, cost: 0.02),
      );
      now = DateTime(2026, 12, 3, 23, 59);
      ledger.begin(
        LiveProvider.deepgram,
        'nova-3',
        UsageFeature.transcription,
        audioUsdPerMinute: 0.0043,
      )!(true, const ProviderUsage(), audioSeconds: 75);
      now = now.add(const Duration(milliseconds: 1));
      ledger.begin(LiveProvider.openrouter, 'openai/test', UsageFeature.chat)!(
        true,
        const ProviderUsage(cost: 7),
      );

      final all = report();
      expect(all.total.requests, 3);
      expect(all.total.failures, 1);
      expect(all.total.knownSpend, closeTo(0.035375, 1e-10));
      expect(all.total.estimatedCosts, 1);
      expect(all.providers[LiveProvider.deepgram]?.audioSeconds, 75);
      expect(all.models[(LiveProvider.openrouter, 'openai/test')]?.tokens, 570);
      expect(all.features[UsageFeature.translation]?.knownSpend, 0.02);
      expect(all.days['2026-12-02']?.requests, 2);
      expect(
        all.providerDays[(LiveProvider.deepgram, '2026-12-03')]?.requests,
        1,
      );
      expect(report(provider: LiveProvider.openrouter).providers.keys, [
        LiveProvider.openrouter,
      ]);
    },
  );

  test(
    'counts disjoint cache buckets, prices each, keeps unknown separate',
    () {
      ledger.begin(
        LiveProvider.anthropic,
        'claude-sonnet-4-6',
        UsageFeature.headsUp,
      )!(
        true,
        const ProviderUsage(
          inputTokens: 3000,
          cacheReadTokens: 2000,
          cacheWriteTokens: 500,
          outputTokens: 200,
        ),
      );
      ledger.begin(
        LiveProvider.openai,
        'arbitrary-model',
        UsageFeature.summaries,
      )!(true, const ProviderUsage(inputTokens: 3, outputTokens: 2));
      ledger.begin(LiveProvider.local, 'qwen2.5:7b', UsageFeature.chat)!(
        true,
        const ProviderUsage(inputTokens: 7, outputTokens: 2),
      );
      ledger.begin(LiveProvider.openrouter, 'model/free', UsageFeature.chat)!(
        true,
        const ProviderUsage(inputTokens: 9, outputTokens: 1, cost: 0),
      );

      final total = report().total;
      expect(total.tokens, 3224);
      expect(total.uncachedInput, 519);
      expect(total.cacheRead, 2000);
      expect(total.cacheWrite, 500);
      expect(total.typeCosts, [0.0015, 0.0006, 0.001875, 0.003]);
      expect(total.knownSpend, closeTo(0.006975, 1e-10));
      expect(total.cacheSavings, closeTo(0.005025, 1e-10));
      expect(total.unknownCosts, 1);
      expect(report(provider: LiveProvider.openai).total.cost, isNull);
      expect(report(provider: LiveProvider.local).total.cost, 0);
      expect(report(provider: LiveProvider.openrouter).total.cost, 0);
    },
  );

  test(
    'persists only accounting rows, retains unfinished requests, and resets',
    () async {
      final controller = await DesktopController.open(workspace);
      try {
        final finish = controller.usage.begin(
          LiveProvider.openrouter,
          'openai/test',
          UsageFeature.chat,
        )!;
        final raw = sqlite3.open(p.join(workspace.path, DesktopUsage.fileName));
        try {
          final row = raw.select('SELECT * FROM provider_usage').single;
          expect(row['success'], 0);
          expect(row['cost'], isNull);
          expect(
            row.keys,
            unorderedEquals([
              'id',
              'occurred_ms',
              'provider',
              'model',
              'feature',
              'success',
              'state',
              'generation_id',
              'generation_scope',
              'generation_hash',
              'cost_authority',
              'lookup_attempts',
              'next_attempt_at',
              'input_tokens',
              'cache_read_tokens',
              'cache_write_tokens',
              'output_tokens',
              'total_tokens',
              'audio_seconds',
              'reported_audio',
              'cost',
              'estimated',
              'cache_savings',
              'input_cost',
              'read_cost',
              'write_cost',
              'output_cost',
            ]),
          );
          controller.clearUsageHistory();
          finish(true, const ProviderUsage(cost: 1));
          expect(raw.select('SELECT * FROM provider_usage'), isEmpty);
        } finally {
          raw.close();
        }
      } finally {
        await controller.close();
      }
    },
  );
}
