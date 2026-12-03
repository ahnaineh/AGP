part of 'usage_page.dart';

Color _providerColor(Brightness brightness, LiveProvider provider) {
  final warm = AgpPalettes.warmEditorial.tokensFor(brightness);
  return switch (provider) {
    LiveProvider.openrouter => warm.accent,
    LiveProvider.openai => warm.success,
    LiveProvider.anthropic => warm.warning,
    LiveProvider.gemini =>
      AgpPalettes.studioNeutral.tokensFor(brightness).accent,
    LiveProvider.local => AgpPalettes.paperInk.tokensFor(brightness).accent,
    LiveProvider.deepgram =>
      AgpPalettes.nordicSand.tokensFor(brightness).accent,
    LiveProvider.speechmatics =>
      AgpPalettes.obsidianRose.tokensFor(brightness).accent,
  };
}

class _UsageTrend extends StatelessWidget {
  const _UsageTrend({
    required this.report,
    required this.start,
    required this.end,
    required this.cost,
  });

  final UsageReport report;
  final DateTime start, end;
  final bool cost;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    final localizations = MaterialLocalizations.of(context);
    final dates = <DateTime>[];
    for (
      var date = DateTime(start.year, start.month, start.day);
      !date.isAfter(end);
      date = DateTime(date.year, date.month, date.day + 1)
    ) {
      dates.add(date);
    }

    final providers = _providerNames.keys
        .where((provider) => report.providers.containsKey(provider))
        .toList();
    final dayKeys = dates
        .map((day) => day.toIso8601String().substring(0, 10))
        .toList();
    final cumulative = List<double>.filled(dates.length, 0);
    final bars = <LineChartBarData>[];
    final outlines = <LineChartBarData>[];
    final fills = <BetweenBarsData>[];
    var hasValues = false;
    for (final provider in providers) {
      final points = <FlSpot>[];
      final values = <double>[];
      for (final (index, day) in dayKeys.indexed) {
        final activity = report.providerDays[(provider, day)];
        final value = activity == null ? null : _value(activity);
        hasValues |= value != null;
        values.add(value ?? 0);
        cumulative[index] += values.last;
        points.add(FlSpot(index.toDouble(), cumulative[index]));
      }
      final color = _providerColor(tokens.brightness, provider);
      final fill = color.withValues(alpha: .20);
      if (bars.isNotEmpty) {
        fills.add(
          BetweenBarsData(
            fromIndex: bars.length - 1,
            toIndex: bars.length,
            color: fill,
          ),
        );
      }
      bars.add(
        LineChartBarData(
          spots: points,
          color: Colors.transparent,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(show: bars.isEmpty, color: fill),
        ),
      );
      // Draw a provider-colored edge only where its layer has area.
      final edge = [
        for (final (index, point) in points.indexed)
          if (values[index] > 0 ||
              (index > 0 && values[index - 1] > 0) ||
              (index + 1 < values.length && values[index + 1] > 0))
            point
          else
            FlSpot.nullSpot,
      ];
      if (edge.any((spot) => !spot.isNull())) {
        outlines.add(
          LineChartBarData(
            spots: edge,
            color: color,
            barWidth: 1.5,
            dotData: const FlDotData(show: false),
          ),
        );
      }
    }
    final peak = cumulative.fold<double>(0, math.max);
    final label = cost ? 'Daily cost' : 'Daily tokens';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceSm,
      children: [
        Text(label, style: text.titleMedium),
        if (!hasValues)
          Text(
            cost
                ? 'No priced activity to chart.'
                : 'No reported tokens to chart.',
            style: text.bodySmall,
          )
        else
          Semantics(
            label:
                '$label by provider. Daily totals are also in the breakdown table.',
            child: SizedBox(
              height: 220,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: math.max(1, dates.length - 1).toDouble(),
                  minY: 0,
                  maxY: peak > 0 ? peak * 1.08 : 1,
                  borderData: FlBorderData(show: false),
                  clipData: const FlClipData.all(),
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: peak > 0 ? peak / 3 : 1,
                    getDrawingHorizontalLine: (_) =>
                        FlLine(color: tokens.borderSubtle, strokeWidth: 1),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: peak > 0,
                        maxIncluded: false,
                        interval: peak > 0 ? peak / 3 : 1,
                        reservedSize: cost ? 64 : 50,
                        getTitlesWidget: (y, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            cost ? _money(y) : _compact(y.round()),
                            style: text.labelSmall,
                          ),
                        ),
                      ),
                    ),
                    rightTitles: const AxisTitles(),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: math
                            .max(1, (dates.length - 1) ~/ 5)
                            .toDouble(),
                        reservedSize: 26,
                        getTitlesWidget: (x, meta) {
                          final index = x.toInt();
                          if (index < 0 ||
                              index >= dates.length ||
                              x != index ||
                              (index != dates.length - 1 &&
                                  dates.length - 1 - index <
                                      meta.appliedInterval / 2)) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            fitInside: SideTitleFitInsideData.fromTitleMeta(
                              meta,
                            ),
                            child: Text(
                              localizations.formatShortMonthDay(dates[index]),
                              style: text.labelSmall,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [...bars, ...outlines],
                  betweenBarsData: fills,
                  lineTouchData: LineTouchData(
                    // Use the closest daily sample even on long ranges.
                    touchSpotThreshold: 100,
                    touchTooltipData: LineTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipColor: (_) => tokens.surfaceElevated,
                      getTooltipItems: (spots) {
                        if (spots.isEmpty) return [];
                        final index = spots.first.x.round();
                        return [
                          LineTooltipItem(
                            [
                              localizations.formatShortMonthDay(dates[index]),
                              for (final provider in providers)
                                '${_providerNames[provider]}  ${_tooltipValue(report.providerDays[(provider, dayKeys[index])])}',
                            ].join('\n'),
                            text.labelMedium!.copyWith(
                              color: tokens.textPrimary,
                            ),
                            textAlign: TextAlign.left,
                          ),
                          for (final _ in spots.skip(1)) null,
                        ];
                      },
                    ),
                  ),
                ),
                duration: Duration.zero,
              ),
            ),
          ),
      ],
    );
  }

  double? _value(UsageTotals activity) => cost
      ? activity.cost
      : activity.tokenReports == 0
      ? null
      : activity.tokens.toDouble();

  String _tooltipValue(UsageTotals? activity) {
    if (activity == null) return cost ? _money(0) : '0';
    if (!cost) return _tokenTotal(activity);
    final value = activity.cost;
    return '${activity.estimatedCosts > 0 && value != null ? '≈' : ''}${_money(value)}';
  }
}

class _UsageTypeBar extends StatelessWidget {
  const _UsageTypeBar({required this.total, required this.cost});

  final UsageTotals total;
  final bool cost;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    final values = cost
        ? total.typeCosts
        : [
            total.uncachedInput.toDouble(),
            total.cacheRead.toDouble(),
            total.cacheWrite.toDouble(),
            total.output.toDouble(),
          ];
    final colors = [tokens.accent, tokens.info, tokens.warning, tokens.success];
    final labels = ['Input', 'Cache read', 'Cache write', 'Output'];
    final segments = [
      for (final (index, value) in values.indexed)
        if (value > 0)
          (label: labels[index], color: colors[index], value: value),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceSm,
      children: [
        if (segments.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final segment in segments)
                    Expanded(
                      flex: math.max(
                        1,
                        (segment.value / values.reduce(math.max) * 10000)
                            .round(),
                      ),
                      child: ColoredBox(color: segment.color),
                    ),
                ],
              ),
            ),
          ),
          Wrap(
            spacing: tokens.spaceLg,
            runSpacing: tokens.spaceXs,
            children: [
              for (final segment in segments)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: tokens.spaceXs,
                  children: [
                    Icon(Icons.circle, size: 8, color: segment.color),
                    Text(segment.label, style: text.bodySmall),
                    if (cost)
                      _CostValue(
                        segment.value,
                        estimated: true,
                        style: text.bodySmall,
                      )
                    else
                      Text(
                        _compact(segment.value.round()),
                        style: text.bodySmall,
                      ),
                  ],
                ),
            ],
          ),
        ],
        if (cost && total.unallocatedSpend > 0)
          Text(
            'Provider total without a breakdown: '
            '${total.estimatedCosts > total.typedCosts ? '≈' : ''}${_money(total.unallocatedSpend)}',
            style: text.bodySmall?.copyWith(color: tokens.textMuted),
          ),
      ],
    );
  }
}
