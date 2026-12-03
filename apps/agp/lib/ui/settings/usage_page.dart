import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../desktop_openrouter.dart';
import '../../desktop_usage.dart';
import '../theme/agp_theme_tokens.dart';

part 'usage_charts.dart';

enum _UsageTab { cost, tokens, limits }

const _providerNames = {
  LiveProvider.openrouter: 'OpenRouter',
  LiveProvider.openai: 'OpenAI',
  LiveProvider.anthropic: 'Anthropic',
  LiveProvider.gemini: 'Gemini',
  LiveProvider.local: 'Ollama',
  LiveProvider.deepgram: 'Deepgram',
  LiveProvider.speechmatics: 'Speechmatics',
};

const _featureNames = {
  UsageFeature.chat: 'Chat',
  UsageFeature.headsUp: 'Heads Up',
  UsageFeature.summaries: 'Summaries & notes',
  UsageFeature.translation: 'Query translation',
  UsageFeature.transcription: 'Transcription',
};

typedef UsageKey = ({String label, ProviderCredential credential});

class UsagePage extends StatefulWidget {
  const UsagePage({
    super.key,
    required this.ledger,
    this.routerKeys = const [],
    this.loadLimit = _loadRouterLimit,
    this.now = DateTime.now,
  });

  final DesktopUsage ledger;
  final List<UsageKey> routerKeys;
  final Future<OpenRouterKeyLimit> Function(ProviderCredential) loadLimit;
  final DateTime Function() now;

  static Future<OpenRouterKeyLimit> _loadRouterLimit(ProviderCredential key) =>
      OpenRouterCatalog(key).keyLimit();

  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> {
  _UsageTab _tab = _UsageTab.cost;
  LiveProvider? _provider;
  int _range = 30;
  bool _byDay = false;
  final _limits = <ProviderCredential, Future<OpenRouterKeyLimit>>{};

  @override
  void didUpdateWidget(UsagePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _limits.removeWhere(
      (credential, _) =>
          !widget.routerKeys.any((key) => key.credential == credential),
    );
  }

  bool get _cost => _tab == _UsageTab.cost;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.ledger,
    builder: (context, _) {
      final theme = Theme.of(context);
      final end = widget.now().toLocal();
      final start = end.subtract(Duration(days: _range));
      UsageReport? report;
      try {
        report = widget.ledger.report(
          from: start,
          through: end,
          provider: _provider,
        );
      } catch (_) {
        // An inaccessible workspace must leave Settings usable.
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Usage', style: theme.textTheme.headlineSmall),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Text('/'),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Filter by provider',
                    onSelected: (name) => setState(
                      () => _provider = name.isEmpty
                          ? null
                          : LiveProvider.values.byName(name),
                    ),
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: '',
                        child: Text('All providers'),
                      ),
                      for (final entry in _providerNames.entries)
                        PopupMenuItem(
                          value: entry.key.name,
                          child: Text(entry.value),
                        ),
                    ],
                    child: _menuLabel(
                      _providerNames[_provider] ?? 'All providers',
                    ),
                  ),
                ],
              ),
              PopupMenuButton<int>(
                tooltip: 'Select usage range',
                initialValue: _range,
                onSelected: (range) => setState(() => _range = range),
                itemBuilder: (_) => [
                  for (final range in [1, 7, 30, 90])
                    PopupMenuItem(
                      value: range,
                      child: Text(_rangeLabel(range)),
                    ),
                ],
                child: _menuLabel(_rangeLabel(_range)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<_UsageTab>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _UsageTab.cost, label: Text('Cost')),
                ButtonSegment(value: _UsageTab.tokens, label: Text('Tokens')),
                ButtonSegment(value: _UsageTab.limits, label: Text('Limits')),
              ],
              selected: {_tab},
              onSelectionChanged: (tabs) => setState(() => _tab = tabs.single),
            ),
          ),
          const SizedBox(height: 22),
          if (widget.ledger.writeFailed)
            const Text(
              'Some recent requests could not be saved to usage history.',
            ),
          if (report == null)
            const Text('Usage history is unavailable.')
          else if (_tab == _UsageTab.limits)
            ..._buildLimits(report)
          else
            ..._buildReport(report, start, end),
        ],
      );
    },
  );

  Widget _menuLabel(String label) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(width: 5),
        const Icon(Icons.expand_more, size: 17),
      ],
    ),
  );

  List<Widget> _buildReport(UsageReport report, DateTime start, DateTime end) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final total = report.total;
    final entries = report.providers.entries.toList()
      ..sort((a, b) => _compare(a.value, b.value));
    return [
      Text(
        _cost ? 'Total cost' : 'Processed tokens',
        style: theme.textTheme.titleSmall,
      ),
      Text(
        _cost ? _money(total.cost) : _tokenTotal(total),
        style: theme.textTheme.displaySmall,
      ),
      Text(
        '${_count(total.requests)} requests or sessions'
        '${_cost ? '  ·  API estimate' : ''}',
        style: theme.textTheme.bodySmall,
      ),
      if (_cost && total.unknownCosts > 0)
        Text(
          '${_count(total.unknownCosts)} with unavailable costs',
          style: theme.textTheme.bodySmall,
        ),
      if (entries.isEmpty) ...[
        const SizedBox(height: 16),
        Text(
          'No provider activity in this range.',
          style: theme.textTheme.bodySmall,
        ),
      ] else ...[
        const SizedBox(height: 14),
        for (final entry in entries)
          _usageRow(
            _providerNames[entry.key]!,
            entry.value,
            total,
            color: _providerColor(tokens, entry.key),
          ),
        const SizedBox(height: 20),
        _UsageTrend(report: report, start: start, end: end, cost: _cost),
      ],
      _heading('Totals'),
      Wrap(
        spacing: 22,
        runSpacing: 12,
        children: [
          _metric('Processed tokens', _tokenTotal(total)),
          _metric('Cached input', _tokenMetric(total, total.cacheRead)),
          _metric('Uncached input', _tokenMetric(total, total.uncachedInput)),
          _metric('Cache writes', _tokenMetric(total, total.cacheWrite)),
          _metric('Output', _tokenMetric(total, total.output)),
          _metric('Cache savings', _money(total.cacheSavings)),
        ],
      ),
      _heading(_cost ? 'Cost by type' : 'Tokens by type'),
      _UsageTypeBar(total: total, cost: _cost),
      _heading('Usage by feature'),
      for (final entry in _featureNames.entries)
        _usageRow(
          entry.value,
          report.features[entry.key] ?? UsageTotals(),
          total,
        ),
      if (_provider == null || _provider == LiveProvider.local)
        _splitRow('Embeddings', const [Text('Local · Free')]),
      _heading('Breakdown'),
      Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: Text('Model')),
            ButtonSegment(value: true, label: Text('Day')),
          ],
          selected: {_byDay},
          onSelectionChanged: (values) =>
              setState(() => _byDay = values.single),
        ),
      ),
      const SizedBox(height: 10),
      _breakdown(report),
    ];
  }

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _metric(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: Theme.of(context).textTheme.titleMedium),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  double? _amount(UsageTotals totals) => _cost
      ? totals.cost
      : totals.tokenReports == 0 && totals.requests > 0
      ? null
      : totals.tokens.toDouble();

  int _compare(UsageTotals a, UsageTotals b) =>
      (_amount(b) ?? -1).compareTo(_amount(a) ?? -1);

  String _share(UsageTotals value, UsageTotals total) {
    final amount = _amount(value);
    final whole = _amount(total);
    if (amount == null) return 'n/a';
    return _percent(whole == null || whole == 0 ? 0 : amount / whole);
  }

  Widget _usageRow(
    String title,
    UsageTotals value,
    UsageTotals total, {
    Color? color,
  }) => _splitRow(title, [
    if (_cost) Text(_money(value.cost)),
    Text(_share(value, total)),
    Text('${_tokenTotal(value)} tokens'),
  ], color: color);

  Widget _splitRow(String title, List<Widget> values, {Color? color}) =>
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (color != null) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Icon(Icons.circle, size: 9, color: color),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(child: Text(title)),
              const SizedBox(width: 6),
              Flexible(
                flex: 2,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 14,
                  runSpacing: 4,
                  children: values,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _breakdown(UsageReport report) {
    final rows = _byDay
        ? (report.days.entries.toList()..sort((a, b) => b.key.compareTo(a.key)))
              .map((e) => (e.key, e.value))
              .toList()
        : (report.models.entries.toList()
                ..sort((a, b) => _compare(a.value, b.value)))
              .map(
                (e) => ('${e.key.$2} · ${_providerNames[e.key.$1]}', e.value),
              )
              .toList();
    if (rows.isEmpty) return const Text('No activity to break down.');
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        horizontalMargin: 0,
        columnSpacing: 21,
        dataRowMinHeight: 34,
        dataRowMaxHeight: 58,
        columns: [
          const DataColumn(label: Text('#'), numeric: true),
          DataColumn(label: Text(_byDay ? 'Day' : 'Model')),
          const DataColumn(label: Text('Cost'), numeric: true),
          const DataColumn(label: Text('Share'), numeric: true),
          const DataColumn(label: Text('Tokens'), numeric: true),
        ],
        rows: [
          for (final (index, (name, value)) in rows.indexed)
            DataRow(
              cells: [
                DataCell(Text('${index + 1}')),
                DataCell(
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(name),
                  ),
                ),
                DataCell(Text(_money(value.cost))),
                DataCell(Text(_share(value, report.total))),
                DataCell(Text(_tokenTotal(value))),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> _buildLimits(UsageReport report) => [
    if (_provider == null || _provider == LiveProvider.openrouter) ...[
      Row(
        children: [
          const Expanded(child: Text('OpenRouter key limits')),
          if (widget.routerKeys.isNotEmpty)
            TextButton(
              onPressed: () => setState(_limits.clear),
              child: const Text('Refresh'),
            ),
        ],
      ),
      if (widget.routerKeys.isEmpty)
        const Text(
          'Connect an OpenRouter key to see its limit and remaining credit.',
        )
      else
        for (final key in widget.routerKeys)
          FutureBuilder<OpenRouterKeyLimit>(
            key: ObjectKey(key.credential),
            future: _limits.putIfAbsent(
              key.credential,
              () => widget.loadLimit(key.credential),
            ),
            builder: (context, snapshot) => Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 16),
              child: _keyLimit(key.label, snapshot),
            ),
          ),
      if (report.providers[LiveProvider.openrouter]?.audioSeconds
          case final seconds? when seconds > 0)
        Text('${(seconds / 60).toStringAsFixed(2)} audio min used'),
    ],
    for (final provider in _providerNames.keys)
      if (provider != LiveProvider.openrouter &&
          (_provider == null || provider == _provider))
        _splitRow(_providerNames[provider]!, [
          if (provider.speechOnly)
            Text(
              '${((report.providers[provider]?.audioSeconds ?? 0) / 60).toStringAsFixed(2)} audio min used',
            )
          else if (widget.ledger.rateLimits(provider) case final sample?)
            Text(
              [
                if (sample.values.requests case final int limit)
                  '${_remaining(sample.values.requestsRemaining, limit)} requests',
                if (sample.values.tokens case final int limit)
                  '${_remaining(sample.values.tokensRemaining, limit)} tokens',
                '${sample.model} at ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(sample.at.toLocal()))}',
              ].join('  ·  '),
            )
          else
            const Text('Not available'),
        ]),
  ];

  String _remaining(int? remaining, int limit) => remaining == null
      ? _count(limit)
      : '${_count(remaining)} / ${_count(limit)}';

  Widget _keyLimit(String name, AsyncSnapshot<OpenRouterKeyLimit> snapshot) {
    final data = snapshot.connectionState == ConnectionState.done
        ? snapshot.data
        : null;
    final limit = data?.limit;
    final remaining = data?.remaining;
    final fraction = limit != null && limit > 0 && remaining != null
        ? (remaining / limit).clamp(0.0, 1.0)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: Theme.of(context).textTheme.titleSmall),
        if (data != null)
          Text(
            '${remaining == null ? 'n/a' : _money(remaining)} remaining'
            '  ·  ${limit == null ? 'No key limit' : '${_money(limit)} limit'}',
          )
        else
          Text(
            snapshot.connectionState == ConnectionState.done
                ? 'Not available'
                : 'Loading key limit…',
          ),
        if (fraction != null) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: fraction,
            semanticsLabel: 'Key credit remaining',
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 5),
          Text('${_percent(fraction)} left'),
        ],
      ],
    );
  }
}

String _rangeLabel(int days) => days == 1 ? 'Past 24h' : 'Past $days days';
String _count(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
String _tokenTotal(UsageTotals totals) => _tokenMetric(totals, totals.tokens);
String _tokenMetric(UsageTotals totals, int value) =>
    totals.tokenReports == 0 && totals.requests > 0 ? 'n/a' : _count(value);
String _money(double? n) {
  if (n == null) return 'n/a';
  if (n != 0 && n.abs() < 0.0001) return n < 0 ? r'−<$0.0001' : r'<$0.0001';
  return '\$${n.toStringAsFixed(n != 0 && n.abs() < 1 ? 4 : 2)}';
}

String _percent(double fraction) =>
    '${(fraction * 100).toStringAsFixed(fraction > 0 && fraction < 0.01 ? 1 : 0)}%';
