part of 'usage_page.dart';

Color _providerColor(Brightness brightness, LiveProvider provider) {
  final warm = AgpPalettes.warmEditorial.tokensFor(brightness);
  return switch (provider) {
    LiveProvider.openrouter => warm.accent,
    LiveProvider.openai ||
    LiveProvider.chatgpt ||
    LiveProvider.codex => warm.success,
    LiveProvider.anthropic || LiveProvider.claudeCode => warm.warning,
    LiveProvider.gemini || LiveProvider.antigravity =>
      AgpPalettes.studioNeutral.tokensFor(brightness).accent,
    LiveProvider.pi ||
    LiveProvider.local => AgpPalettes.paperInk.tokensFor(brightness).accent,
    LiveProvider.openaiCompatible =>
      AgpPalettes.forestSage.tokensFor(brightness).accent,
    LiveProvider.deepgram =>
      AgpPalettes.nordicSand.tokensFor(brightness).accent,
    LiveProvider.speechmatics =>
      AgpPalettes.obsidianRose.tokensFor(brightness).accent,
    LiveProvider.tavily => warm.info,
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
    final providers = _providerNames.keys
        .where(report.providers.containsKey)
        .toList();
    final days = <(DateTime, String)>[];
    for (
      var date = DateTime(start.year, start.month, start.day);
      !date.isAfter(end);
      date = DateTime(date.year, date.month, date.day + 1)
    ) {
      days.add((date, date.toIso8601String().substring(0, 10)));
    }

    final totals = days.map((day) => report.days[day.$2]).toList();
    final values = totals.map(_value).whereType<double>().toList();
    final peak = values.fold<double>(0, math.max);
    final step = _tickStep(peak);
    final maxY = math.max(step, (peak / step).ceil() * step);
    final label = cost ? 'Daily cost' : 'Daily tokens';
    final axisWidth = cost ? 60.0 : 50.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceSm,
      children: [
        Text(label, style: text.titleMedium),
        if (values.isEmpty)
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
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final plotWidth = math.max(
                    1,
                    constraints.maxWidth - axisWidth,
                  );
                  final barWidth = (plotWidth / days.length * .56).clamp(
                    1.0,
                    28.0,
                  );
                  final labelInterval = math.max(
                    1,
                    (days.length / math.max(1, plotWidth ~/ 38)).ceil(),
                  );
                  return BarChart(
                    BarChartData(
                      alignment: BarChartAlignment.spaceAround,
                      minY: 0,
                      maxY: maxY,
                      borderData: FlBorderData(show: false),
                      gridData: FlGridData(
                        drawVerticalLine: false,
                        horizontalInterval: step,
                        getDrawingHorizontalLine: (_) =>
                            FlLine(color: tokens.borderSubtle, strokeWidth: 1),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(),
                        rightTitles: const AxisTitles(),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            interval: step,
                            reservedSize: axisWidth,
                            getTitlesWidget: (y, meta) => SideTitleWidget(
                              meta: meta,
                              child: Text(
                                cost
                                    ? _money(
                                        y,
                                        precise:
                                            (y * 100 - (y * 100).round())
                                                .abs() >
                                            1e-7,
                                      )
                                    : _compact(y.round()),
                                style: text.labelSmall,
                              ),
                            ),
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 26,
                            getTitlesWidget: (x, meta) {
                              final index = x.toInt();
                              if (index % labelInterval !=
                                  (days.length - 1) % labelInterval) {
                                return const SizedBox.shrink();
                              }
                              return SideTitleWidget(
                                meta: meta,
                                fitInside: SideTitleFitInsideData.fromTitleMeta(
                                  meta,
                                ),
                                child: Text(
                                  localizations.formatShortMonthDay(
                                    days[index].$1,
                                  ),
                                  style: text.labelSmall,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: [
                        for (final (index, day) in days.indexed)
                          _bar(
                            index,
                            day.$2,
                            providers,
                            tokens.brightness,
                            barWidth,
                          ),
                      ],
                      barTouchData: BarTouchData(
                        touchTooltipData: BarTouchTooltipData(
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipColor: (_) => tokens.surfaceElevated,
                          getTooltipItem: (group, _, rod, _) {
                            if (rod.toY == 0) return null;
                            final (date, day) = days[group.x];
                            return BarTooltipItem(
                              [
                                localizations.formatShortMonthDay(date),
                                for (final provider in providers)
                                  '${_providerNames[provider]}  ${_tooltipValue(report.providerDays[(provider, day)])}',
                                'Total  ${_tooltipValue(totals[group.x])}',
                              ].join('\n'),
                              text.labelMedium!.copyWith(
                                color: tokens.textPrimary,
                              ),
                              textAlign: TextAlign.left,
                            );
                          },
                        ),
                      ),
                    ),
                    duration: Duration.zero,
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  BarChartGroupData _bar(
    int index,
    String day,
    List<LiveProvider> providers,
    Brightness brightness,
    double width,
  ) {
    var total = 0.0;
    final segments = <BarChartRodStackItem>[];
    for (final provider in providers) {
      final amount = _value(report.providerDays[(provider, day)]);
      if (amount == null || amount <= 0) continue;
      segments.add(
        BarChartRodStackItem(
          total,
          total + amount,
          _providerColor(brightness, provider),
        ),
      );
      total += amount;
    }
    return BarChartGroupData(
      x: index,
      barRods: [
        // The zero-height rod keeps the empty day's slot and label.
        BarChartRodData(
          toY: total,
          width: width,
          borderRadius: BorderRadius.zero,
          rodStackItems: segments,
        ),
      ],
    );
  }

  double _tickStep(double peak) {
    final target = peak / 4;
    if (target <= 0 || (!cost && target <= 1)) return 1;
    final power = math
        .pow(10, (math.log(target) / math.ln10).floor())
        .toDouble();
    return [
      1.0,
      2.0,
      2.5,
      5.0,
      10.0,
    ].map((factor) => factor * power).firstWhere((step) => step >= target);
  }

  double? _value(UsageTotals? activity) => activity == null
      ? null
      : cost
      ? activity.cost
      : activity.tokenReports == 0
      ? null
      : activity.tokens.toDouble();

  String _tooltipValue(UsageTotals? activity) {
    if (activity == null) return cost ? _money(0) : '0';
    if (!cost) return _tokenTotal(activity);
    return _money(activity.cost, estimated: activity.approximateCost);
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
        ? [...total.typeCosts, total.unallocatedSpend]
        : [
            total.uncachedInput.toDouble(),
            total.cacheRead.toDouble(),
            total.cacheWrite.toDouble(),
            total.output.toDouble(),
          ];
    final colors = [
      tokens.accent,
      tokens.info,
      tokens.warning,
      tokens.success,
      tokens.textMuted,
    ];
    final labels = [
      'Input',
      'Cache read',
      'Cache write',
      'Output',
      'Not itemized',
    ];
    final segments = [
      for (final (index, value) in values.indexed)
        if (value > 0)
          (
            label: labels[index],
            color: colors[index],
            value: value,
            unallocated: index == 4,
          ),
    ];
    if (segments.isEmpty) return const SizedBox.shrink();
    final sum = segments.fold(0.0, (sum, segment) => sum + segment.value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceSm,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final minimum = math.min(
                  2.0,
                  constraints.maxWidth / segments.length,
                );
                final proportional =
                    constraints.maxWidth - minimum * segments.length;
                return Row(
                  key: const ValueKey('usage-type-bar'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final segment in segments)
                      SizedBox(
                        key: ValueKey('usage-type-${segment.label}'),
                        width: minimum + proportional * segment.value / sum,
                        child: ColoredBox(color: segment.color),
                      ),
                  ],
                );
              },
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
                      estimated:
                          total.incompleteCost ||
                          !segment.unallocated ||
                          total.estimatedCosts > total.typedCosts,
                      // Keep the reconciliation amount comparable to the raw breakdown.
                      precise: segment.unallocated,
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
    );
  }
}
