import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

part 'desktop_usage_pricing.dart';

class UsageTotals {
  int requests = 0, failures = 0, unknownCosts = 0, estimatedCosts = 0;
  int typedCosts = 0;
  int tokenReports = 0, input = 0, cacheRead = 0, cacheWrite = 0, output = 0;
  double audioSeconds = 0, knownSpend = 0, unallocatedSpend = 0;
  double? cacheSavings;
  final typeCosts = List<double>.filled(4, 0);

  int get tokens => input + output;
  int get uncachedInput => input - cacheRead - cacheWrite;
  double? get cost =>
      requests > 0 && unknownCosts == requests ? null : knownSpend;

  void _add(Row row) {
    requests += row['requests'] as int;
    failures += row['failures'] as int;
    unknownCosts += row['unknown_costs'] as int;
    estimatedCosts += row['estimated_costs'] as int;
    typedCosts += row['typed_costs'] as int;
    tokenReports += row['token_reports'] as int;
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
  int _generation = 0;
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
        PRAGMA secure_delete = ON;
        CREATE TABLE IF NOT EXISTS provider_usage (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          occurred_ms INTEGER NOT NULL,
          provider TEXT NOT NULL,
          model TEXT NOT NULL,
          feature TEXT NOT NULL,
          success INTEGER NOT NULL DEFAULT 0,
          input_tokens INTEGER,
          cache_read_tokens INTEGER,
          cache_write_tokens INTEGER,
          output_tokens INTEGER,
          audio_seconds REAL,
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
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void _changed() {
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
        'INSERT INTO provider_usage (occurred_ms, provider, model, feature) '
        'VALUES (?, ?, ?, ?)',
        [occurredAt.millisecondsSinceEpoch, provider.name, model, feature.name],
      );
      id = _db.lastInsertRowId;
      _changed();
    } on SqliteException {
      writeFailed = true;
      _changed();
      return null;
    }
    return (success, usage, {audioSeconds}) {
      if (_closed || generation != _generation) return;
      if (usage.rateLimits case final limits?) {
        _limits[provider] = (model: model, at: _now(), values: limits);
      }
      final sent = audioSeconds ?? usage.audioSeconds;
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
        validCache: validCache,
        audioSeconds: sent,
        audioUsdPerMinute: audioUsdPerMinute,
      );
      try {
        _db.execute(
          '''
          UPDATE provider_usage SET
            success = ?, input_tokens = ?, cache_read_tokens = ?,
            cache_write_tokens = ?, output_tokens = ?, audio_seconds = ?,
            cost = ?, estimated = ?, cache_savings = ?, input_cost = ?,
            read_cost = ?, write_cost = ?, output_cost = ?
          WHERE id = ?
        ''',
          [
            success ? 1 : 0,
            input,
            validCache ? read : null,
            validCache ? write : null,
            usage.outputTokens,
            sent,
            cost.total,
            cost.estimated ? 1 : 0,
            cost.savings,
            ...cost.types,
            id,
          ],
        );
      } on SqliteException {
        writeFailed = true;
      }
      _changed();
    };
  }

  UsageReport report({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) {
    final result = UsageReport();
    final rows = _db.select(
      '''
      SELECT date(occurred_ms / 1000.0, 'unixepoch', 'localtime') AS day,
        provider, model, feature, count(*) AS requests,
        sum(1 - success) AS failures,
        count(*) - count(cost) AS unknown_costs,
        sum(estimated) AS estimated_costs,
        count(input_cost) AS typed_costs,
        sum(input_tokens IS NOT NULL OR output_tokens IS NOT NULL) AS token_reports,
        coalesce(sum(input_tokens), 0) AS input,
        coalesce(sum(cache_read_tokens), 0) AS cache_read,
        coalesce(sum(cache_write_tokens), 0) AS cache_write,
        coalesce(sum(output_tokens), 0) AS output,
        coalesce(sum(audio_seconds), 0) AS audio_seconds,
        coalesce(sum(cost), 0) AS cost,
        coalesce(sum(CASE WHEN input_cost IS NULL THEN cost END), 0) AS unallocated,
        sum(cache_savings) AS cache_savings,
        coalesce(sum(input_cost), 0) AS type_0,
        coalesce(sum(read_cost), 0) AS type_1,
        coalesce(sum(write_cost), 0) AS type_2,
        coalesce(sum(output_cost), 0) AS type_3
      FROM provider_usage
      WHERE occurred_ms BETWEEN ? AND ? ${provider == null ? '' : 'AND provider = ?'}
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
      result.total._add(row);
      result.providers.putIfAbsent(id, UsageTotals.new)._add(row);
      result.models.putIfAbsent((id, model), UsageTotals.new)._add(row);
      result.features.putIfAbsent(feature, UsageTotals.new)._add(row);
      result.days.putIfAbsent(day, UsageTotals.new)._add(row);
      result.providerDays.putIfAbsent((id, day), UsageTotals.new)._add(row);
    }
    return result;
  }

  /// Data reset entry point. In-flight completions cannot recreate deleted rows.
  void clear() {
    _db.execute('DELETE FROM provider_usage');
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
