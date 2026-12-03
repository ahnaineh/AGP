part of 'usage_page.dart';

Color _providerColor(AgpThemeTokens tokens, LiveProvider provider) =>
    switch (provider) {
      LiveProvider.openrouter => tokens.accent,
      LiveProvider.openai => tokens.success,
      LiveProvider.anthropic => tokens.warning,
      LiveProvider.gemini => tokens.info,
      LiveProvider.local => tokens.textSecondary,
      LiveProvider.deepgram => tokens.recording,
      LiveProvider.speechmatics => Color.lerp(
        tokens.info,
        tokens.danger,
        0.55,
      )!,
    };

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
    final dates = <DateTime>[];
    for (
      var date = DateTime(start.year, start.month, start.day);
      !date.isAfter(end);
      date = DateTime(date.year, date.month, date.day + 1)
    ) {
      dates.add(date);
    }
    String dayKey(DateTime date) => date.toIso8601String().substring(0, 10);

    final bars = <LineChartBarData>[];
    final providers = <LiveProvider>[];
    var peak = 0.0;
    for (final provider in report.providers.keys) {
      final plotted = report.providers[provider]!;
      if (cost ? plotted.cost == null : plotted.tokenReports == 0) continue;
      final points = <FlSpot>[];
      for (final (i, day) in dates.indexed) {
        final total = report.providerDays[(provider, dayKey(day))];
        final value = total == null
            ? 0.0
            : cost
            ? total.cost
            : total.tokenReports == 0
            ? null
            : total.tokens.toDouble();
        if (value != null) peak = math.max(peak, value);
        points.add(
          value == null ? FlSpot.nullSpot : FlSpot(i.toDouble(), value),
        );
      }
      final color = _providerColor(tokens, provider);
      providers.add(provider);
      bars.add(
        LineChartBarData(
          spots: points,
          color: color,
          barWidth: 2,
          isCurved: true,
          preventCurveOverShooting: true,
          dotData: FlDotData(
            show: dates.length <= 2 || points.contains(FlSpot.nullSpot),
          ),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: .25),
                color.withValues(alpha: .03),
              ],
            ),
          ),
        ),
      );
    }
    final label = cost ? 'Daily cost' : 'Daily tokens';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: text.titleMedium),
        const SizedBox(height: 10),
        if (bars.isEmpty)
          Text(
            cost
                ? 'No priced activity to chart.'
                : 'No reported tokens to chart.',
          )
        else
          Semantics(
            label:
                '$label by provider. Daily values are also in the breakdown table.',
            child: SizedBox(
              height: 175,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: math.max(1, dates.length - 1).toDouble(),
                  minY: 0,
                  maxY: peak > 0 ? peak * 1.22 : 1,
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
                        interval: peak > 0 ? peak / 3 : 1,
                        maxIncluded: false,
                        reservedSize: cost ? 66 : 53,
                        getTitlesWidget: (y, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            cost ? _money(y) : _count(y.round()),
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
                            .max(1, (dates.length - 1) ~/ 4)
                            .toDouble(),
                        reservedSize: 26,
                        getTitlesWidget: (x, meta) {
                          final i = x.toInt();
                          if (i < 0 || i >= dates.length || x != i) {
                            return const SizedBox.shrink();
                          }
                          if (dates.length > 6 &&
                              i != dates.length - 1 &&
                              dates.length - 1 - i < meta.appliedInterval / 2) {
                            return const SizedBox.shrink();
                          }
                          final date = dates[i];
                          return SideTitleWidget(
                            meta: meta,
                            fitInside: SideTitleFitInsideData.fromTitleMeta(
                              meta,
                            ),
                            child: Text(
                              '${date.month}/${date.day}',
                              style: text.labelSmall,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: bars,
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipColor: (_) => tokens.surfaceElevated,
                      getTooltipItems: (spots) => [
                        for (final spot in spots)
                          LineTooltipItem(
                            '${_providerNames[providers[spot.barIndex]]}'
                            '  ${cost ? _money(spot.y) : _count(spot.y.round())}',
                            text.labelMedium!,
                          ),
                      ],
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
    final entries = ['Input', 'Cache read', 'Cache write', 'Output'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          child: SizedBox(
            height: 13,
            child: ColoredBox(
              color: tokens.surfaceSubtle,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, value) in values.indexed)
                    if (value > 0)
                      Expanded(
                        flex: math.max(
                          1,
                          (value / values.reduce(math.max) * 10000).round(),
                        ),
                        child: ColoredBox(color: colors[i]),
                      ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [
            for (final (i, title) in entries.indexed)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 8, color: colors[i]),
                  const SizedBox(width: 6),
                  Text(
                    '$title  ${cost ? _money(total.typedCosts == 0 && total.requests > 0 ? null : values[i]) : _tokenMetric(total, values[i].round())}',
                    style: text.bodySmall,
                  ),
                ],
              ),
          ],
        ),
        if (cost && total.unallocatedSpend > 0)
          Text(
            '${_money(total.unallocatedSpend)} without a token cost split.',
            style: text.bodySmall,
          ),
      ],
    );
  }
}
