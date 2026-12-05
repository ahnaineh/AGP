import 'dart:async';
import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../desktop_openrouter.dart';
import '../../desktop_usage.dart';
import '../theme/agp_palettes.dart';
import '../theme/agp_theme_tokens.dart';
import '../duo/duo_loader.dart';

part 'usage_charts.dart';
part 'usage_limits.dart';

enum _UsageTab { cost, tokens, limits }

const _providerNames = {
  LiveProvider.openrouter: 'OpenRouter',
  LiveProvider.openai: 'OpenAI',
  LiveProvider.chatgpt: 'ChatGPT plan',
  LiveProvider.codex: 'Codex',
  LiveProvider.claudeCode: 'Claude Code',
  LiveProvider.antigravity: 'Antigravity',
  LiveProvider.pi: 'Pi',
  LiveProvider.anthropic: 'Anthropic',
  LiveProvider.gemini: 'Gemini',
  LiveProvider.local: 'Ollama',
  LiveProvider.openaiCompatible: 'OpenAI-compatible',
  LiveProvider.deepgram: 'Deepgram',
  LiveProvider.speechmatics: 'Speechmatics',
  LiveProvider.tavily: 'Tavily',
};

const _featureNames = {
  UsageFeature.chat: 'Chat',
  UsageFeature.headsUp: 'Heads Up',
  UsageFeature.summaries: 'Summaries & notes',
  UsageFeature.translation: 'Query translation',
  UsageFeature.transcription: 'Transcription',
  UsageFeature.personalMemory: 'Personal memory learning',
  UsageFeature.webSearch: 'Web search',
};

typedef UsageKey = ({String label, ProviderCredential credential});

class UsagePage extends StatefulWidget {
  const UsagePage({
    super.key,
    required this.ledger,
    this.routerKeys = const [],
    this.manageChatGptUsage,
    this.loadLimit = _loadRouterLimit,
    this.now = DateTime.now,
    this.showTitle = true,
  });

  static const double maxWidth = 960;

  final Future<void> Function()? manageChatGptUsage;
  final DesktopUsage ledger;
  final List<UsageKey> routerKeys;
  final Future<OpenRouterKeyLimit> Function(ProviderCredential) loadLimit;
  final DateTime Function() now;

  /// Settings shows Usage under its own page header, so it hides this one.
  final bool showTitle;

  static Future<OpenRouterKeyLimit> _loadRouterLimit(ProviderCredential key) =>
      OpenRouterCatalog(key).keyLimit();

  @override
  State<UsagePage> createState() => _UsagePageState();
}

typedef _ReportKey = ({
  int revision,
  int range,
  LiveProvider? provider,
  int minute,
});
typedef _ReportWindow = ({UsageReport report, DateTime start, DateTime end});

class _UsagePageState extends State<UsagePage> with WidgetsBindingObserver {
  _UsageTab _tab = _UsageTab.cost;
  LiveProvider? _provider;
  int _range = 30;
  bool _byDay = false;
  bool _showAll = false;

  bool _visible = false, _inActiveSection = false;
  bool _reading = false, _loadFailed = false;
  Timer? _refresh;
  int? _resetRevision;
  _ReportKey? _shownKey;
  _ReportWindow? _window;
  final _reports = <_ReportKey, _ReportWindow>{};

  bool get _cost => _tab == _UsageTab.cost;
  AgpThemeTokens get _tokens => AgpThemeTokens.of(context);
  TextTheme get _text => Theme.of(context).textTheme;
  TextStyle? get _muted => _text.bodySmall?.copyWith(color: _tokens.textMuted);
  double get _sectionGap => _tokens.spaceXl + _tokens.spaceSm;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inActiveSection = TickerMode.valuesOf(context).enabled;
    _updateVisibility(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _updateVisibility(state));
  }

  void _updateVisibility(AppLifecycleState? state) {
    final visible =
        _inActiveSection &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    if (_visible == visible) return;
    _visible = visible;
    if (visible) {
      widget.ledger.addListener(_ledgerChanged);
      _load();
    } else {
      widget.ledger.removeListener(_ledgerChanged);
      _refresh?.cancel();
    }
  }

  @override
  void didUpdateWidget(UsagePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ledger != widget.ledger) {
      if (_visible) {
        oldWidget.ledger.removeListener(_ledgerChanged);
        widget.ledger.addListener(_ledgerChanged);
      }
      _resetRevision = null;
      _reports.clear();
      _shownKey = null;
      _window = null;
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresh?.cancel();
    if (_visible) widget.ledger.removeListener(_ledgerChanged);
    super.dispose();
  }

  void _ledgerChanged() => setState(_load);

  _ReportKey _key(DateTime end) => (
    revision: widget.ledger.revision,
    range: _range,
    provider: _provider,
    minute: end.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute,
  );

  int? _expiration(UsageReport report) => switch (report.oldestMillis) {
    final int oldest => oldest + Duration(days: _range).inMilliseconds + 1,
    null => null,
  };

  bool _covers(_ReportWindow window, DateTime end) {
    final expires = _expiration(window.report);
    return !end.isBefore(window.end) &&
        (expires == null || expires > end.millisecondsSinceEpoch);
  }

  void _scheduleRefresh(DateTime end) {
    _refresh?.cancel();
    final millis = end.millisecondsSinceEpoch;
    const minute = Duration.millisecondsPerMinute;
    var delay = minute - (millis % minute);
    if (_window case final window?
        when _shownKey?.range == _range && _shownKey?.provider == _provider) {
      final expires = _expiration(window.report);
      if (expires != null && expires > millis) {
        delay = math.min(delay, expires - millis);
      }
    }
    _refresh = Timer(Duration(milliseconds: delay), () => setState(_load));
  }

  void _load() {
    if (!_visible) return;
    final ledger = widget.ledger;
    if (_resetRevision != ledger.resetRevision) {
      _resetRevision = ledger.resetRevision;
      _window = null;
      _shownKey = null;
    }
    final end = widget.now().toLocal();
    final key = _key(end);
    _scheduleRefresh(end);
    if (_shownKey == key && !_loadFailed && _covers(_window!, end)) return;
    _reports.removeWhere(
      (cached, _) =>
          cached.revision != key.revision || cached.minute != key.minute,
    );
    if (_reports[key] case final cached? when _covers(cached, end)) {
      _window = cached;
      _shownKey = key;
      _loadFailed = false;
      _scheduleRefresh(end);
      return;
    }
    if (_reading) return;

    final start = end.subtract(Duration(days: key.range));
    _reading = true;
    _loadFailed = false;
    Future<void> read() async {
      UsageReport? report;
      try {
        report = await ledger.reportAsync(
          from: start,
          through: end,
          provider: key.provider,
        );
      } catch (_) {
        // The settings page stays usable if the workspace cannot be read.
      }
      if (!mounted) return;
      _reading = false;
      if (!_visible) return;
      setState(() {
        if (ledger == widget.ledger && ledger.revision == key.revision) {
          if (report != null) {
            _reports[key] = (report: report, start: start, end: end);
          }
          final currentEnd = widget.now().toLocal();
          if (key == _key(currentEnd) &&
              (report == null || _covers(_reports[key]!, currentEnd))) {
            _loadFailed = report == null;
            if (report != null) {
              _shownKey = key;
              _window = _reports[key];
              _scheduleRefresh(currentEnd);
            }
            return;
          }
        }
        _load();
      });
    }

    unawaited(read());
  }

  @override
  Widget build(BuildContext context) {
    final end = _window?.end ?? widget.now().toLocal();
    final start = _window?.start ?? end.subtract(Duration(days: _range));
    final matching =
        _shownKey?.provider == _provider && _shownKey?.range == _range;
    final report = _window?.report ?? UsageReport();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: UsagePage.maxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(),
            SizedBox(
              height: _sectionGap,
              // A refresh of what is already shown keeps a small mark; the
              // first read of a range shows Duo in the chart area below.
              child: _reading && matching
                  ? const DuoLoader.inline(
                      size: 18,
                      semanticLabel: 'Reading usage',
                    )
                  : null,
            ),
            if (widget.ledger.writeFailed)
              const Text(
                'Some recent requests could not be saved to usage history.',
              ),
            if (_loadFailed) const Text('Usage history is unavailable.'),
            if (_tab == _UsageTab.limits)
              _UsageLimits(
                provider: _provider,
                keys: widget.routerKeys,
                loadLimit: widget.loadLimit,
                ledger: widget.ledger,
                report: matching ? report : null,
                now: widget.now(),
                visible: _visible,
              )
            else if (!_loadFailed || matching)
              Stack(
                children: [
                  ExcludeSemantics(
                    excluding: _reading && !matching,
                    child: IgnorePointer(
                      ignoring: _reading && !matching,
                      child: Opacity(
                        opacity: _reading && !matching ? 0 : 1,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: _sectionGap,
                          children: _reportSections(report, start, end),
                        ),
                      ),
                    ),
                  ),
                  if (_reading && !matching)
                    const Positioned(
                      left: 0,
                      right: 0,
                      top: 72,
                      child: Center(
                        child: DuoLoader(
                          size: 56,
                          semanticLabel: 'Reading usage',
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _header() => Wrap(
    spacing: _tokens.spaceSm,
    runSpacing: _tokens.spaceSm,
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _HeaderGroup(
        spacing: _tokens.spaceXs,
        children: [
          if (widget.showTitle) ...[
            Text('Usage', style: _text.headlineSmall),
            Text('/', style: _muted),
          ],
          if (widget.manageChatGptUsage case final manage?)
            TextButton(
              onPressed: () async {
                try {
                  await manage();
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not open ChatGPT usage settings.'),
                      ),
                    );
                  }
                }
              },
              child: const Text('Manage ChatGPT usage'),
            ),
          PopupMenuButton<String>(
            tooltip: 'Filter by provider',
            onSelected: (name) => setState(() {
              _provider = name.isEmpty
                  ? null
                  : LiveProvider.values.byName(name);
              _showAll = false;
              _load();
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
              _load();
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
              _load();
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
    final featureShares = _shares(report.features.values);
    return [
      _overview(report, start, end),
      _section(
        'Totals',
        Wrap(
          spacing: _tokens.spaceXl,
          runSpacing: _tokens.spaceSm,
          children: [
            _stat('Processed tokens', Text(_compact(total.tokens))),
            _stat(
              'Cached input',
              Text(total.inputReports > 0 ? _compact(total.cacheRead) : _dash),
            ),
            _stat(
              'Uncached input',
              Text(
                total.inputReports > 0 ? _compact(total.uncachedInput) : _dash,
              ),
            ),
            if (total.cacheWrite > 0)
              _stat('Cache writes', Text(_compact(total.cacheWrite))),
            _stat(
              'Output',
              Text(total.outputReports > 0 ? _compact(total.output) : _dash),
            ),
            _stat(
              'Cache savings',
              _CostValue(
                total.cacheSavings,
                estimated: total.approximateCost || total.typedCosts > 0,
              ),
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
                featureShares[report.features[entry.key]],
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
    final shares = _shares(providers.map((entry) => entry.value));
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_cost ? 'Total cost' : 'Processed tokens', style: _muted),
        if (_cost)
          _CostValue(
            total.cost,
            estimated: total.approximateCost,
            style: _text.displaySmall,
          )
        else
          Text(_tokenTotal(total), style: _text.displaySmall),
        Text(
          '${_count(total.requests - total.failures - total.inProgress)} requests${_cost ? ' · API estimate' : ''}',
          style: _muted,
        ),
        if (total.failures > 0)
          Text(
            '${_count(total.failures)} failed request${total.failures == 1 ? '' : 's'}',
            style: _muted,
          ),
        if (total.inProgress > 0)
          Text('${_count(total.inProgress)} in progress', style: _muted),
        if (_cost && total.pendingCosts > 0)
          Text('${_count(total.pendingCosts)} cost pending', style: _muted),
        if (_cost && total.unknownCosts > 0)
          Text(
            '${_count(total.unknownCosts)} request${total.unknownCosts == 1 ? '' : 's'} with unknown cost',
            style: _muted,
          ),
        SizedBox(height: _tokens.spaceSm),
        if (providers.isEmpty)
          Text('No provider activity in this range.', style: _muted),
        for (final entry in providers)
          _usageRow(
            _providerNames[entry.key]!,
            entry.value,
            shares[entry.value],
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

  Map<UsageTotals, String> _shares(Iterable<UsageTotals> rows) {
    final amounts = <UsageTotals, double>{
      for (final row in rows) row: ?_amount(row),
    };
    final approximate = _cost && rows.any((row) => row.approximateCost);
    final sum = amounts.values.fold(0.0, (total, amount) => total + amount);
    final rankings = [
      for (final (index, entry) in amounts.entries.indexed)
        (
          row: entry.key,
          index: index,
          exact: sum == 0 ? 0.0 : entry.value / sum * 100,
        ),
    ];
    final points = {
      for (final entry in rankings) entry.row: entry.exact.floor(),
    };
    rankings.sort((a, b) {
      final order = (b.exact - b.exact.floor()).compareTo(
        a.exact - a.exact.floor(),
      );
      return order != 0 ? order : a.index.compareTo(b.index);
    });
    if (sum > 0) {
      final remaining =
          100 - points.values.fold<int>(0, (total, point) => total + point);
      for (final entry in rankings.take(remaining)) {
        points.update(entry.row, (value) => value + 1);
      }
    }
    return {
      for (final entry in rankings)
        entry.row:
            '${approximate ? '≈' : ''}'
            '${entry.exact > 0 && entry.exact < 1 ? '<1' : points[entry.row]}%',
    };
  }

  Widget _usageRow(
    String title,
    UsageTotals value,
    String? share, {
    Color? color,
    bool speech = false,
  }) {
    final detail = value.requests == 0
        ? null
        : value.searchReports > 0 && value.tokenReports == 0
        ? _credits(value.searchCredits)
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
          ? Text('No usage', style: _muted)
          : _cost
          ? _CostValue(value.cost, estimated: value.approximateCost)
          : Text(_tokenTotal(value)),
      share: value.requests == 0 ? null : share ?? _dash,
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
    final shares = _shares(rows.map((row) => row.$3));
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
                  const DataColumn(label: Text('Usage'), numeric: true),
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
                            estimated: value.approximateCost,
                          ),
                        ),
                        DataCell(Text(shares[value] ?? _dash)),
                        DataCell(Text(_usageLabel(provider, value))),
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
                width: 50,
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
  const _CostValue(
    this.amount, {
    this.estimated = false,
    this.precise = false,
    this.style,
  });

  final double? amount;
  final bool estimated, precise;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text(
    _money(amount, estimated: estimated, precise: precise),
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
String _audio(double seconds) =>
    '${(seconds / 60).toStringAsFixed(1)} min audio';

String _credits(double credits) {
  final shown = credits == credits.roundToDouble()
      ? _count(credits.round())
      : credits.toStringAsFixed(1);
  return '$shown search credit${credits == 1 ? '' : 's'}';
}

String _usageLabel(LiveProvider? provider, UsageTotals totals) {
  final values = [
    if (totals.tokenReports > 0) '${_tokenTotal(totals)} tokens',
    if (provider?.speechOnly == true || totals.audioSeconds > 0)
      _audio(totals.audioSeconds),
    if (provider?.searchOnly == true || totals.searchReports > 0)
      _credits(totals.searchCredits),
  ];
  return values.isEmpty ? _dash : values.join(' · ');
}

String _compact(int n) {
  for (final (unit, label) in [
    (1000000000, 'B'),
    (1000000, 'M'),
    (1000, 'K'),
  ]) {
    if (n < (unit == 1000 ? unit : unit * .9995)) continue;
    final scaled = math.max(1.0, n / unit);
    return '${scaled.toStringAsFixed(scaled >= 100
        ? 0
        : scaled >= 10
        ? 1
        : 2)}$label';
  }
  return _count(n);
}

String _money(double? amount, {bool estimated = false, bool precise = false}) {
  if (amount == null) return _dash;
  final prefix = estimated ? '≈' : '';
  if (amount == 0) return '$prefix\$0';
  final absolute = amount.abs();
  if (amount > 0 && absolute < .0001) return '$prefix<\$0.0001';
  final decimals = absolute < 1 && (precise || absolute < .01) ? 4 : 2;
  return '$prefix${amount < 0 ? '−' : ''}\$${absolute.toStringAsFixed(decimals)}';
}

String _percent(double fraction) =>
    '${(fraction * 100).toStringAsFixed(fraction > 0 && fraction < 0.01 ? 1 : 0)}%';
