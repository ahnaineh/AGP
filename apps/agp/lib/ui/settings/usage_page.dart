import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../desktop_openrouter.dart';
import '../../desktop_usage.dart';
import '../theme/agp_palettes.dart';
import '../theme/agp_theme_tokens.dart';

part 'usage_charts.dart';
part 'usage_limits.dart';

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

  static const double maxWidth = 960;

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
  bool _showAll = false;

  bool get _cost => _tab == _UsageTab.cost;
  AgpThemeTokens get _tokens => AgpThemeTokens.of(context);
  TextTheme get _text => Theme.of(context).textTheme;
  TextStyle? get _muted => _text.bodySmall?.copyWith(color: _tokens.textMuted);
  double get _sectionGap => _tokens.spaceXl + _tokens.spaceSm;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.ledger,
    builder: (context, _) {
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
        // Keep settings usable when the workspace is inaccessible.
      }
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: UsagePage.maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: _sectionGap,
            children: [
              _header(),
              if (widget.ledger.writeFailed)
                const Text(
                  'Some recent requests could not be saved to usage history.',
                ),
              if (report == null)
                const Text('Usage history is unavailable.')
              else if (_tab == _UsageTab.limits)
                _UsageLimits(
                  provider: _provider,
                  keys: widget.routerKeys,
                  loadLimit: widget.loadLimit,
                  ledger: widget.ledger,
                )
              else
                ..._reportSections(report, start, end),
            ],
          ),
        ),
      );
    },
  );

  Widget _header() => Wrap(
    spacing: _tokens.spaceSm,
    runSpacing: _tokens.spaceSm,
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _HeaderGroup(
        spacing: _tokens.spaceXs,
        children: [
          Text('Usage', style: _text.headlineSmall),
          Text('/', style: _muted),
          PopupMenuButton<String>(
            tooltip: 'Filter by provider',
            onSelected: (name) => setState(() {
              _provider = name.isEmpty
                  ? null
                  : LiveProvider.values.byName(name);
              _showAll = false;
            }),
            itemBuilder: (_) => [
              const PopupMenuItem(value: '', child: Text('All providers')),
              for (final entry in _providerNames.entries)
                PopupMenuItem(value: entry.key.name, child: Text(entry.value)),
            ],
            child: _menuLabel(_providerNames[_provider] ?? 'All providers'),
          ),
        ],
      ),
      _HeaderGroup(
        spacing: _tokens.spaceXs,
        children: [
          PopupMenuButton<int>(
            tooltip: 'Select usage range',
            initialValue: _range,
            onSelected: (range) => setState(() {
              _range = range;
              _showAll = false;
            }),
            itemBuilder: (_) => [
              for (final range in [1, 7, 30, 90])
                PopupMenuItem(
                  value: range,
                  child: Text(range == 1 ? 'Past 24h' : '$range days'),
                ),
            ],
            child: _menuLabel(_rangeLabel(_range)),
          ),
          SegmentedButton<_UsageTab>(
            style: SegmentedButton.styleFrom(
              padding: EdgeInsets.symmetric(horizontal: _tokens.spaceXs),
              visualDensity: VisualDensity.compact,
            ),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _UsageTab.cost, label: Text('Cost')),
              ButtonSegment(value: _UsageTab.tokens, label: Text('Tokens')),
              ButtonSegment(value: _UsageTab.limits, label: Text('Limits')),
            ],
            selected: {_tab},
            onSelectionChanged: (tabs) => setState(() {
              _tab = tabs.single;
              _showAll = false;
            }),
          ),
        ],
      ),
    ],
  );

  Widget _menuLabel(String label) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: _tokens.spaceXs,
      vertical: _tokens.spaceSm,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _tokens.spaceXs,
      children: [
        Text(label, style: _text.labelMedium),
        const Icon(Icons.expand_more, size: 16),
      ],
    ),
  );

  List<Widget> _reportSections(
    UsageReport report,
    DateTime start,
    DateTime end,
  ) {
    final total = report.total;
    return [
      _overview(report, start, end),
      _section(
        'Totals',
        Wrap(
          spacing: _tokens.spaceXl,
          runSpacing: _tokens.spaceSm,
          children: [
            _stat('Processed tokens', Text(_compact(total.tokens))),
            _stat('Cached input', Text(_compact(total.cacheRead))),
            _stat('Uncached input', Text(_compact(total.uncachedInput))),
            if (total.cacheWrite > 0)
              _stat('Cache writes', Text(_compact(total.cacheWrite))),
            _stat('Output', Text(_compact(total.output))),
            _stat(
              'Cache savings',
              _CostValue(total.cacheSavings, estimated: total.typedCosts > 0),
            ),
          ],
        ),
      ),
      _section(
        _cost ? 'Cost by type' : 'Tokens by type',
        _UsageTypeBar(total: total, cost: _cost),
      ),
      _section(
        'Usage by feature',
        Column(
          children: [
            for (final entry in _featureNames.entries)
              _usageRow(
                entry.value,
                report.features[entry.key] ?? UsageTotals(),
                total,
                speech: entry.key == UsageFeature.transcription,
              ),
            if (_provider == null || _provider == LiveProvider.local)
              _UsageRow(
                title: 'Embeddings',
                value: Text('Local · free', style: _muted),
              ),
          ],
        ),
      ),
      _section(
        'Breakdown',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: _tokens.spaceSm,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Model')),
                ButtonSegment(value: true, label: Text('Day')),
              ],
              selected: {_byDay},
              onSelectionChanged: (values) => setState(() {
                _byDay = values.single;
                _showAll = false;
              }),
            ),
            _breakdown(report),
          ],
        ),
      ),
    ];
  }

  Widget _overview(UsageReport report, DateTime start, DateTime end) {
    final total = report.total;
    final providers = report.providers.entries.toList()
      ..sort((a, b) => _compare(a.value, b.value));
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_cost ? 'Total cost' : 'Processed tokens', style: _muted),
        if (_cost)
          _CostValue(
            total.cost,
            estimated: total.estimatedCosts > 0,
            style: _text.displaySmall,
          )
        else
          Text(_tokenTotal(total), style: _text.displaySmall),
        Text(
          '${_count(total.requests)} requests${_cost ? ' · API estimate' : ''}',
          style: _muted,
        ),
        if (_cost && total.unknownCosts > 0)
          Text(
            '${_count(total.unknownCosts)} with unavailable costs',
            style: _muted,
          ),
        SizedBox(height: _tokens.spaceSm),
        if (providers.isEmpty)
          Text('No provider activity in this range.', style: _muted),
        for (final entry in providers)
          _usageRow(
            _providerNames[entry.key]!,
            entry.value,
            total,
            color: _providerColor(_tokens.brightness, entry.key),
            speech:
                entry.key.speechOnly ||
                (entry.value.audioSeconds > 0 && entry.value.tokenReports == 0),
          ),
      ],
    );
    final chart = _UsageTrend(
      report: report,
      start: start,
      end: end,
      cost: _cost,
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 840
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: _sectionGap,
              children: [
                SizedBox(width: 300, child: summary),
                Expanded(child: chart),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _tokens.spaceLg,
              children: [summary, chart],
            ),
    );
  }

  Widget _section(String title, Widget body) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: _tokens.spaceSm,
    children: [
      Text(title, style: _text.titleMedium),
      body,
    ],
  );

  Widget _stat(String label, Widget value) => Container(
    constraints: const BoxConstraints(minWidth: 100),
    padding: _tokens.cardPadding,
    decoration: BoxDecoration(
      color: _tokens.surfaceSubtle,
      borderRadius: BorderRadius.circular(_tokens.radiusMd),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DefaultTextStyle(style: _text.titleLarge!, child: value),
        Text(label, style: _muted),
      ],
    ),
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
    if (amount == null || value.requests == 0) return _dash;
    return _percent(whole == null || whole == 0 ? 0 : amount / whole);
  }

  Widget _usageRow(
    String title,
    UsageTotals value,
    UsageTotals total, {
    Color? color,
    bool speech = false,
  }) {
    final detail = value.requests == 0
        ? null
        : speech
        ? _audio(value.audioSeconds)
        : _cost && value.tokenReports > 0
        ? '${_tokenTotal(value)} tokens'
        : null;
    return _UsageRow(
      key: ValueKey('usage-row-$title'),
      title: title,
      color: color,
      detail: detail,
      value: value.requests == 0
          ? const Text(_dash)
          : _cost
          ? _CostValue(value.cost, estimated: value.estimatedCosts > 0)
          : Text(_tokenTotal(value)),
      share: _share(value, total),
    );
  }

  Widget _breakdown(UsageReport report) {
    final rows = _byDay
        ? (report.days.entries.toList()..sort((a, b) => b.key.compareTo(a.key)))
              .map((e) => (e.key, _provider, e.value))
              .toList()
        : (report.models.entries.toList()
                ..sort((a, b) => _compare(a.value, b.value)))
              .map((e) => (e.key.$2, e.key.$1, e.value))
              .toList();
    if (rows.isEmpty) return const Text('No activity to break down.');
    final shown = _showAll ? rows : rows.take(10);
    final audio = rows.any(
      (row) => row.$2?.speechOnly == true || row.$3.audioSeconds > 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: DataTable(
                horizontalMargin: _tokens.spaceSm,
                columnSpacing: _tokens.spaceMd,
                headingRowHeight: 44,
                dataRowMinHeight: 44,
                dataRowMaxHeight: 44,
                headingTextStyle: _text.labelMedium?.copyWith(
                  color: _tokens.textMuted,
                ),
                dividerThickness: 1,
                columns: [
                  const DataColumn(label: Text('#'), numeric: true),
                  DataColumn(
                    label: Text(_byDay ? 'Day' : 'Model'),
                    columnWidth: const MaxColumnWidth(
                      FixedColumnWidth(120),
                      FlexColumnWidth(),
                    ),
                  ),
                  const DataColumn(label: Text('Provider')),
                  const DataColumn(label: Text('Cost'), numeric: true),
                  const DataColumn(label: Text('Share'), numeric: true),
                  DataColumn(
                    label: Text(audio ? 'Tokens / min' : 'Tokens'),
                    numeric: true,
                  ),
                ],
                rows: [
                  for (final (index, (name, provider, value)) in shown.indexed)
                    DataRow(
                      cells: [
                        DataCell(Text('${index + 1}')),
                        DataCell(
                          Tooltip(
                            message: name,
                            child: Text(
                              name,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        ),
                        DataCell(
                          Text(
                            _providerNames[provider] ?? _dash,
                            style: _muted,
                          ),
                        ),
                        DataCell(
                          _CostValue(
                            value.cost,
                            estimated: value.estimatedCosts > 0,
                          ),
                        ),
                        DataCell(Text(_share(value, report.total))),
                        DataCell(
                          Text(
                            provider?.speechOnly == true ||
                                    (value.audioSeconds > 0 &&
                                        value.tokenReports == 0)
                                ? _audio(value.audioSeconds, suffix: 'min')
                                : _tokenTotal(value),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        if (!_showAll && rows.length > 10)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _showAll = true),
              child: const Text('Show all'),
            ),
          ),
      ],
    );
  }
}

class _HeaderGroup extends StatelessWidget {
  const _HeaderGroup({required this.spacing, required this.children});

  final double spacing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: spacing,
      children: children,
    ),
  );
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    super.key,
    required this.title,
    required this.value,
    this.detail,
    this.color,
    this.share,
  });

  final String title;
  final Widget value;
  final String? detail, share;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: Row(
          spacing: tokens.spaceSm,
          children: [
            if (color case final dot?) Icon(Icons.circle, size: 8, color: dot),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title),
                  if (detail case final label?)
                    Text(
                      label,
                      style: text.bodySmall?.copyWith(color: tokens.textMuted),
                    ),
                ],
              ),
            ),
            value,
            if (share case final percentage?)
              SizedBox(
                width: 42,
                child: Text(
                  percentage,
                  textAlign: TextAlign.right,
                  style: text.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CostValue extends StatelessWidget {
  const _CostValue(this.amount, {this.estimated = false, this.style});

  final double? amount;
  final bool estimated;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => !estimated || amount == null
      ? Text(_money(amount), style: style)
      : Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '≈',
                style: TextStyle(
                  fontSize:
                      (style?.fontSize ??
                          DefaultTextStyle.of(context).style.fontSize ??
                          14) *
                      0.75,
                ),
              ),
              TextSpan(text: _money(amount)),
            ],
          ),
          style: style,
        );
}

const _dash = '—';
String _rangeLabel(int days) => days == 1 ? 'Past 24h' : 'Past $days days';
String _count(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
String _tokenTotal(UsageTotals totals) =>
    totals.tokenReports == 0 && totals.requests > 0
    ? _dash
    : _count(totals.tokens);
String _audio(double seconds, {String suffix = 'min audio'}) =>
    '${(seconds / 60).toStringAsFixed(1)} $suffix';

String _compact(int n) {
  for (final (unit, label) in [
    (1000000000, 'B'),
    (1000000, 'M'),
    (1000, 'K'),
  ]) {
    if (n < unit) continue;
    final scaled = n / unit;
    final value = scaled
        .toStringAsFixed(scaled >= 100 ? 1 : 2)
        .replaceFirst(RegExp(r'\.?0+$'), '');
    return '$value$label';
  }
  return _count(n);
}

String _money(double? amount) {
  if (amount == null) return _dash;
  if (amount == 0) return r'$0';
  final absolute = amount.abs();
  return '${amount < 0 ? '−' : ''}\$${absolute.toStringAsFixed(absolute < 1 ? 4 : 2)}';
}

String _percent(double fraction) =>
    '${(fraction * 100).toStringAsFixed(fraction > 0 && fraction < 0.01 ? 1 : 0)}%';
