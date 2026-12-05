part of 'usage_page.dart';

class _UsageLimits extends StatefulWidget {
  const _UsageLimits({
    required this.provider,
    required this.keys,
    required this.loadLimit,
    required this.ledger,
    required this.report,
    required this.now,
    required this.visible,
  });

  final LiveProvider? provider;
  final List<UsageKey> keys;
  final Future<OpenRouterKeyLimit> Function(ProviderCredential) loadLimit;
  final DesktopUsage ledger;
  final UsageReport? report;
  final DateTime now;
  final bool visible;

  @override
  State<_UsageLimits> createState() => _UsageLimitsState();
}

class _UsageLimitsState extends State<_UsageLimits> {
  final _limits = <ProviderCredential, Future<OpenRouterKeyLimit>>{};

  @override
  void didUpdateWidget(_UsageLimits oldWidget) {
    super.didUpdateWidget(oldWidget);
    _limits.removeWhere(
      (credential, _) =>
          !widget.keys.any((key) => key.credential == credential),
    );
  }

  bool _showProvider(LiveProvider provider) {
    if (widget.provider != null) return provider == widget.provider;
    // Self-hosted servers report no limits; show them once they have usage.
    return !provider.foregroundChat &&
            provider != LiveProvider.openaiCompatible ||
        (widget.report?.providers.containsKey(provider) ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceMd,
      children: [
        for (final entry in _providerNames.entries)
          if (_showProvider(entry.key))
            Card(
              child: Padding(
                padding: tokens.cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: tokens.spaceSm,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(entry.value, style: text.titleMedium),
                        ),
                        if (entry.key == LiveProvider.openrouter &&
                            widget.keys.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(_limits.clear),
                            child: const Text('Refresh'),
                          ),
                      ],
                    ),
                    ..._details(entry.key),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  List<Widget> _details(LiveProvider provider) {
    if (provider == LiveProvider.openrouter && widget.keys.isNotEmpty) {
      return [
        for (final key in widget.keys)
          FutureBuilder<OpenRouterKeyLimit>(
            key: ObjectKey(key.credential),
            future: !widget.visible
                ? _limits[key.credential]
                : _limits.putIfAbsent(
                    key.credential,
                    () => widget.loadLimit(key.credential),
                  ),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Text('Loading key limit…');
              }
              final data = snapshot.data;
              final limit = data?.limit;
              final remaining = data?.remaining;
              if (limit == null || limit <= 0 || remaining == null) {
                return _unavailable();
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.keys.length > 1) Text(key.label),
                  _LimitMeter(
                    limit: limit,
                    remaining: remaining,
                    format: _money,
                  ),
                ],
              );
            },
          ),
      ];
    }
    if (widget.ledger.rateLimits(provider) case final sample?) {
      final values = sample.values;
      final meters = [
        for (final (label, limit, remaining) in [
          ('requests', values.requests, values.requestsRemaining),
          ('tokens', values.tokens, values.tokensRemaining),
        ])
          if (limit != null && limit > 0 && remaining != null)
            _LimitMeter(
              limit: limit.toDouble(),
              remaining: remaining.toDouble(),
              format: (n) => _count(n.round()),
              unit: label,
            ),
      ];
      if (meters.isNotEmpty) {
        return [
          _muted('${sample.model} · observed ${_observedAgo(sample.at)}'),
          ...meters,
        ];
      }
    }
    if (provider.searchOnly) {
      final usage = widget.report?.providers[provider];
      return [
        _muted(
          widget.report == null
              ? 'Loading search credits…'
              : '${_credits(usage?.searchCredits ?? 0)} used in this period',
        ),
      ];
    }
    if (provider.speechOnly) {
      final usage = widget.report?.providers[provider];
      return [
        _muted(
          widget.report == null
              ? 'Loading audio minutes…'
              : '${_audio(usage?.audioSeconds ?? 0)} used in this period',
        ),
      ];
    }
    return [_unavailable()];
  }

  String _observedAgo(DateTime at) {
    final ago = widget.now.difference(at);
    if (ago.inDays > 0) return '${ago.inDays}d ago';
    if (ago.inHours > 0) return '${ago.inHours}h ago';
    if (ago.inMinutes > 0) return '${ago.inMinutes}m ago';
    return 'just now';
  }

  Widget _unavailable() => _muted('No limit data from this provider.');

  Widget _muted(String label) => Text(
    label,
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: AgpThemeTokens.of(context).textMuted),
  );
}

class _LimitMeter extends StatelessWidget {
  const _LimitMeter({
    required this.limit,
    required this.remaining,
    required this.format,
    this.unit,
  });

  final double limit, remaining;
  final String Function(double) format;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: tokens.textMuted);
    final fraction = (remaining / limit).clamp(0.0, 1.0);
    final used = math.max(0.0, limit - remaining);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.spaceSm,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: _percent(fraction), style: text.displaySmall),
              TextSpan(text: ' left', style: muted),
            ],
          ),
        ),
        LinearProgressIndicator(
          value: 1 - fraction,
          semanticsLabel: unit == null ? 'Credit used' : '$unit used',
          borderRadius: BorderRadius.circular(tokens.radiusSm),
        ),
        Text(
          '${format(used)} of ${format(limit)}${unit == null ? '' : ' $unit'} used',
          textAlign: TextAlign.right,
          style: muted,
        ),
      ],
    );
  }
}
