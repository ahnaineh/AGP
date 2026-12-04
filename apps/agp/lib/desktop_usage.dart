import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

part 'desktop_usage_pricing.dart';

class UsageTotals {
  int requests = 0, failures = 0, inProgress = 0;
  int pendingCosts = 0, unknownCosts = 0, estimatedCosts = 0;
  int _duplicates = 0;
  int typedCosts = 0;
  int tokenReports = 0, inputReports = 0, outputReports = 0;
  int tokens = 0, input = 0, cacheRead = 0, cacheWrite = 0, output = 0;
  double audioSeconds = 0, knownSpend = 0, unallocatedSpend = 0;
  double? cacheSavings;
  final typeCosts = List<double>.filled(4, 0);

  int get uncachedInput => input - cacheRead - cacheWrite;
  bool get incompleteCost =>
      unknownCosts > 0 || pendingCosts > 0 || inProgress > 0;
  bool get approximateCost => incompleteCost || estimatedCosts > 0;
  double? get cost {
    final distinct = requests - _duplicates;
    return distinct > 0 && unknownCosts + pendingCosts + inProgress == distinct
        ? null
        : knownSpend;
  }

  void _add(Row row) {
    requests += row['requests'] as int;
    failures += row['failures'] as int;
    inProgress += row['in_progress'] as int;
    pendingCosts += row['pending_costs'] as int;
    _duplicates += row['duplicates'] as int;
    unknownCosts += row['unknown_costs'] as int;
    estimatedCosts += row['estimated_costs'] as int;
    typedCosts += row['typed_costs'] as int;
    tokenReports += row['token_reports'] as int;
    inputReports += row['input_reports'] as int;
    outputReports += row['output_reports'] as int;
    tokens += row['tokens'] as int;
    input += row['input'] as int;
    cacheRead += row['cache_read'] as int;
    cacheWrite += row['cache_write'] as int;
    output += row['output'] as int;
    audioSeconds += (row['audio_seconds'] as num).toDouble();
    knownSpend += (row['cost'] as num).toDouble();
    unallocatedSpend += (row['unallocated'] as num).toDouble();
    if (row['cache_savings'] case final num savings) {
      cacheSavings = (cacheSavings ?? 0) + savings;
    }
    for (var i = 0; i < typeCosts.length; i++) {
      typeCosts[i] += (row['type_$i'] as num).toDouble();
    }
  }
}

class UsageReport {
  final total = UsageTotals();
  int? oldestMillis;
  final providers = <LiveProvider, UsageTotals>{};
  final models = <(LiveProvider, String), UsageTotals>{};
  final features = <UsageFeature, UsageTotals>{};
  final days = <String, UsageTotals>{};
  final providerDays = <(LiveProvider, String), UsageTotals>{};
}

/// A workspace-owned ledger with no request or response payload columns.
class DesktopUsage extends ChangeNotifier {
  DesktopUsage(Directory workspace, {DateTime Function()? now})
    : _path = p.join(workspace.path, fileName),
      _now = now ?? DateTime.now;

  static const fileName = 'provider-usage.sqlite';
  final String _path;
  final DateTime Function() _now;
  Database? _database;
  bool _closed = false;
  bool writeFailed = false;
  bool _notificationPending = false;
  int _generation = 0, _revision = 0;
  int get revision => _revision;
  int get resetRevision => _generation;
  final _limits =
      <
        LiveProvider,
        ({String model, DateTime at, ProviderRateLimits values})
      >{};
  ({String model, DateTime at, ProviderRateLimits values})? rateLimits(
    LiveProvider provider,
  ) => _limits[provider];

  Database get _db => _database ??= _open();

  Database _open() {
    final db = sqlite3.open(_path);
    try {
      db.execute('''
        PRAGMA busy_timeout = 2000;
        PRAGMA journal_mode = WAL;
        PRAGMA secure_delete = ON;
        CREATE TABLE IF NOT EXISTS provider_usage (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          occurred_ms INTEGER NOT NULL,
          provider TEXT NOT NULL,
          model TEXT NOT NULL,
          feature TEXT NOT NULL,
          success INTEGER NOT NULL DEFAULT 0,
          state TEXT NOT NULL DEFAULT 'complete',
          generation_id TEXT,
          generation_scope TEXT,
          input_tokens INTEGER,
          cache_read_tokens INTEGER,
          cache_write_tokens INTEGER,
          output_tokens INTEGER,
          total_tokens INTEGER,
          audio_seconds REAL,
          reported_audio INTEGER,
          cost REAL,
          estimated INTEGER NOT NULL DEFAULT 0,
          cache_savings REAL,
          input_cost REAL,
          read_cost REAL,
          write_cost REAL,
          output_cost REAL
        );
        CREATE INDEX IF NOT EXISTS provider_usage_time
          ON provider_usage(occurred_ms);
      ''');
      final columns = db
          .select('PRAGMA table_info(provider_usage)')
          .map((row) => row['name'])
          .toSet();
      for (final name in ['total_tokens', 'reported_audio']) {
        if (!columns.contains(name)) {
          db.execute('ALTER TABLE provider_usage ADD COLUMN $name INTEGER');
        }
      }
      if (!columns.contains('state')) {
        db.execute(
          "ALTER TABLE provider_usage ADD COLUMN state TEXT NOT NULL DEFAULT 'complete'",
        );
      }
      for (final name in ['generation_id', 'generation_scope']) {
        if (!columns.contains(name)) {
          db.execute('ALTER TABLE provider_usage ADD COLUMN $name TEXT');
        }
      }
      db.execute("""
        CREATE UNIQUE INDEX IF NOT EXISTS provider_usage_generation
          ON provider_usage(generation_id) WHERE generation_id IS NOT NULL;
        UPDATE provider_usage SET state = 'complete'
          WHERE state = 'active'
             OR (state = 'reconciling' AND generation_scope IS NULL);
      """);
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void _changed() {
    _revision++;
    if (_notificationPending) return;
    _notificationPending = true;
    // Settings can attach or detach listeners while an async request ends.
    Future<void>.microtask(() {
      _notificationPending = false;
      if (!_closed) notifyListeners();
    });
  }

  CompleteProviderUsage? begin(
    LiveProvider provider,
    String model,
    UsageFeature feature, {
    double? audioUsdPerMinute,
  }) {
    if (_closed) return null;
    final generation = _generation;
    final occurredAt = _now();
    late final int id;
    try {
      _db.execute(
        'INSERT INTO provider_usage (occurred_ms, provider, model, feature, state) '
        "VALUES (?, ?, ?, ?, 'active')",
        [occurredAt.millisecondsSinceEpoch, provider.name, model, feature.name],
      );
      id = _db.lastInsertRowId;
      _changed();
    } on SqliteException {
      writeFailed = true;
      _changed();
      return null;
    }
    bool finish(
      bool success,
      ProviderUsage usage, {
      double? audioSeconds,
      bool pending = false,
      ({String id, String? scope})? receipt,
    }) {
      if (_closed || generation != _generation) return false;
      if (usage.rateLimits case final limits?) {
        _limits[provider] = (model: model, at: _now(), values: limits);
      }
      final billable = success || usage.hasReportedUsage;
      final sent = usage.audioSeconds ?? (success ? audioSeconds : null);
      final read = usage.cacheReadTokens;
      final write = usage.cacheWriteTokens;
      final input = usage.inputTokens;
      // Preserve known input and keep invalid cache details out of totals.
      final validCache = input != null && (read ?? 0) + (write ?? 0) <= input;
      final cost = _calculateCost(
        provider,
        model,
        usage,
        occurredAt: occurredAt,
        billable: billable,
        validCache: validCache,
        audioSeconds: sent,
        audioUsdPerMinute: audioUsdPerMinute,
      );
      try {
        if (receipt != null) {
          final existing = _db.select(
            'SELECT id FROM provider_usage WHERE generation_id = ?',
            [receipt.id],
          );
          if (existing.isNotEmpty && existing.single['id'] != id) {
            // Keep the second dispatch/outcome, but no second copy of billing.
            _db.execute(
              "UPDATE provider_usage SET success = ?, state = 'duplicate', cost = 0 WHERE id = ?",
              [success ? 1 : 0, id],
            );
            if (usage.cost != null) {
              _db.execute(
                "UPDATE provider_usage SET cost = ?, state = 'complete' "
                'WHERE id = ? AND cost IS NULL',
                [usage.cost, existing.single['id']],
              );
            }
            _changed();
            return false;
          }
        }
        _db.execute(
          '''
          UPDATE provider_usage SET
            success = ?, state = ?, generation_id = ?, generation_scope = ?,
            input_tokens = ?, cache_read_tokens = ?,
            cache_write_tokens = ?, output_tokens = ?, total_tokens = ?, audio_seconds = ?, reported_audio = ?,
            cost = ?, estimated = ?, cache_savings = ?, input_cost = ?,
            read_cost = ?, write_cost = ?, output_cost = ?
          WHERE id = ? AND (cost IS NULL OR ? IS NOT NULL)
        ''',
          [
            success ? 1 : 0,
            pending ? 'reconciling' : 'complete',
            receipt?.id,
            receipt?.scope,
            input,
            validCache ? read : null,
            validCache ? write : null,
            usage.outputTokens,
            usage.totalTokens,
            sent,
            usage.audioSeconds == null ? 0 : 1,
            if (usage.cost == null &&
                (pending || (usage.unconfirmedCharge && !billable))) ...[
              null,
              0,
              null,
              null,
              null,
              null,
              null,
            ] else ...[
              cost.total,
              cost.estimated ? 1 : 0,
              cost.savings,
              ...cost.types,
            ],
            id,
            usage.cost,
          ],
        );
      } on SqliteException {
        writeFailed = true;
        _changed();
        return false;
      }
      _changed();
      return true;
    }

    return (success, usage, {audioSeconds}) {
      final reconcile = usage.reconciliation;
      final receipt = usage.generation;
      final recorded = finish(
        success,
        usage,
        audioSeconds: audioSeconds,
        pending: reconcile != null && usage.cost == null,
        receipt: receipt,
      );
      if (!recorded || reconcile == null) return;
      unawaited(() async {
        ProviderUsage? reported;
        try {
          reported = await reconcile();
        } catch (_) {
          // An unavailable lookup does not overwrite reported usage.
        }
        if (reported == null && receipt?.scope != null) return;
        finish(
          success,
          reported ?? usage,
          audioSeconds: audioSeconds,
          receipt: receipt,
        );
      }());
    };
  }

  /// Make one fresh, bounded lookup session for interrupted saved-key receipts.
  Future<void> resumePendingOpenRouter(
    Future<ProviderCredential?> Function(String scope) authorize, {
    http.Client? transport,
  }) async {
    if (_closed) return;
    final generation = _generation;
    try {
      final pending = _db.select("""
        SELECT id, generation_id, generation_scope
        FROM provider_usage
        WHERE state = 'reconciling' AND generation_scope IS NOT NULL
        ORDER BY id
      """);
      for (final row in pending) {
        if (_closed || generation != _generation) return;
        ProviderUsage? usage;
        try {
          final credential = await authorize(row['generation_scope'] as String);
          usage = await credential?.reconcileOpenRouterGeneration(
            row['generation_id'] as String,
            transport: transport,
          );
        } catch (_) {
          // A missing key or unsuccessful second session leaves cost unknown.
        }
        if (_closed || generation != _generation) return;
        _db.execute(
          """
          UPDATE provider_usage SET state = 'complete',
            cost = coalesce(?, cost), input_tokens = coalesce(?, input_tokens),
            output_tokens = coalesce(?, output_tokens),
            audio_seconds = coalesce(?, audio_seconds),
            reported_audio = CASE WHEN ? IS NOT NULL THEN 1 ELSE reported_audio END,
            cache_savings = coalesce(?, cache_savings)
          WHERE id = ? AND state = 'reconciling'
        """,
          [
            usage?.cost,
            usage?.inputTokens,
            usage?.outputTokens,
            usage?.audioSeconds,
            usage?.audioSeconds,
            usage?.cacheSavings,
            row['id'],
          ],
        );
        _changed();
      }
    } on SqliteException {
      writeFailed = true;
      _changed();
    }
  }

  // Synchronous snapshots remain useful to the ledger's offline callers.
  UsageReport report({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) => _readUsage(_db, from: from, through: through, provider: provider);

  Future<UsageReport> reportAsync({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) {
    // Initialize or migrate the file once on the writer connection.
    _db;
    return _readUsageAsync(_path, from, through, provider);
  }

  /// Data reset entry point. In-flight completions cannot recreate deleted rows.
  void clear() {
    _db.execute('DELETE FROM provider_usage');
    _db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    _generation++;
    _limits.clear();
    writeFailed = false;
    _changed();
  }

  @override
  void dispose() {
    _closed = true;
    _database?.close();
    super.dispose();
  }
}

Future<UsageReport> _readUsageAsync(
  String path,
  DateTime from,
  DateTime through,
  LiveProvider? provider,
) => Isolate.run(() {
  final reader = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    reader.execute('PRAGMA busy_timeout = 2000;');
    return _readUsage(reader, from: from, through: through, provider: provider);
  } finally {
    reader.close();
  }
});

UsageReport _readUsage(
  Database db, {
  required DateTime from,
  required DateTime through,
  LiveProvider? provider,
}) {
  final result = UsageReport();
  final rows = db.select(
    '''
      WITH metered AS (
        SELECT *,
          CASE WHEN success = 1 OR reported_audio = 1 THEN audio_seconds END AS billable_audio,
          success = 0 AND reported_audio IS NULL AND coalesce(audio_seconds, 0) > 0
            AND estimated = 1 AND input_cost IS NULL AS legacy_audio_estimate
        FROM provider_usage
        WHERE occurred_ms BETWEEN ? AND ? ${provider == null ? '' : 'AND provider = ?'}
      )
      SELECT date(occurred_ms / 1000.0, 'unixepoch', 'localtime') AS day,
        provider, model, feature, count(*) AS requests,
        min(occurred_ms) AS oldest_ms,
        sum(success = 0 AND state != 'active') AS failures,
        sum(state = 'active') AS in_progress,
        sum(state = 'reconciling') AS pending_costs,
        sum(state = 'duplicate') AS duplicates,
        sum(cost IS NULL AND state = 'complete') AS unknown_costs,
        sum(CASE WHEN legacy_audio_estimate THEN 0 ELSE estimated END) AS estimated_costs,
        count(input_cost) AS typed_costs,
        sum(total_tokens IS NOT NULL OR input_tokens IS NOT NULL OR output_tokens IS NOT NULL) AS token_reports,
        count(input_tokens) AS input_reports,
        count(output_tokens) AS output_reports,
        coalesce(sum(coalesce(total_tokens, coalesce(input_tokens, 0) + coalesce(output_tokens, 0))), 0) AS tokens,
        coalesce(sum(input_tokens), 0) AS input,
        coalesce(sum(cache_read_tokens), 0) AS cache_read,
        coalesce(sum(cache_write_tokens), 0) AS cache_write,
        coalesce(sum(output_tokens), 0) AS output,
        coalesce(sum(billable_audio), 0) AS audio_seconds,
        coalesce(sum(CASE WHEN NOT legacy_audio_estimate THEN cost END), 0) AS cost,
        coalesce(sum(CASE WHEN input_cost IS NULL AND NOT legacy_audio_estimate THEN cost END), 0) AS unallocated,
        sum(cache_savings) AS cache_savings,
        coalesce(sum(input_cost), 0) AS type_0,
        coalesce(sum(read_cost), 0) AS type_1,
        coalesce(sum(write_cost), 0) AS type_2,
        coalesce(sum(output_cost), 0) AS type_3
      FROM metered
      GROUP BY day, provider, model, feature
      ORDER BY day, provider, model, feature
    ''',
    [
      from.millisecondsSinceEpoch,
      through.millisecondsSinceEpoch,
      if (provider != null) provider.name,
    ],
  );
  for (final row in rows) {
    final id = LiveProvider.values.byName(row['provider'] as String);
    final feature = UsageFeature.values.byName(row['feature'] as String);
    final model = row['model'] as String;
    final day = row['day'] as String;
    final oldest = row['oldest_ms'] as int;
    if (result.oldestMillis == null || oldest < result.oldestMillis!) {
      result.oldestMillis = oldest;
    }
    result.total._add(row);
    result.providers.putIfAbsent(id, UsageTotals.new)._add(row);
    result.models.putIfAbsent((id, model), UsageTotals.new)._add(row);
    result.features.putIfAbsent(feature, UsageTotals.new)._add(row);
    result.days.putIfAbsent(day, UsageTotals.new)._add(row);
    result.providerDays.putIfAbsent((id, day), UsageTotals.new)._add(row);
  }
  return result;
}
