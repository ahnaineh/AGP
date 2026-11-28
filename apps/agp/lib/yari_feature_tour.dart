import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A finite welcome animation, so it settles and never competes with reading.
class YariFeatureTour extends StatefulWidget {
  const YariFeatureTour({
    super.key,
    required this.onClose,
    required this.onExplore,
  });
  final VoidCallback onClose, onExplore;
  @override
  State<YariFeatureTour> createState() => _YariFeatureTourState();
}

class _YariFeatureTourState extends State<YariFeatureTour>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 6200),
  );
  bool _started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
    } else if (!_started) {
      _animation.forward();
    }
    _started = true;
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colors.secondaryContainer.withValues(alpha: .65),
              colors.surfaceContainerLowest,
            ],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Meet. Remember. Ask.',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          'A little tour of your meeting companion',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Replay feature tour',
                    icon: const Icon(Icons.replay_rounded, size: 19),
                    onPressed: () {
                      if (!MediaQuery.disableAnimationsOf(context)) {
                        _animation.forward(from: 0);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Dismiss feature tour',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AnimatedBuilder(
                animation: _animation,
                builder: (context, _) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: _feature(context, i)),
                    ],
                  ],
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: widget.onExplore,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                  label: const Text('Explore Meetings'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _feature(BuildContext context, int index) {
    final colors = Theme.of(context).colorScheme;
    final value = Curves.easeOutCubic.transform(
      ((_animation.value - index * .20) / .30).clamp(0, 1),
    );
    final active =
        _animation.value < 1 &&
        _animation.value >= index * .25 &&
        _animation.value < (index + 1) * .30;
    final (title, subtitle, icon) = switch (index) {
      0 => ('Capture', 'App audio + your mic', Icons.mic_rounded),
      1 => (
        'Organize',
        'Recordings + notes',
        Icons.auto_awesome_motion_rounded,
      ),
      _ => ('Recall', 'Answers with sources', Icons.auto_awesome_rounded),
    };
    return Opacity(
      opacity: .25 + .75 * value,
      child: Transform.translate(
        offset: Offset(0, (1 - value) * 9),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? colors.primary.withValues(alpha: .5)
                  : colors.outlineVariant,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 30,
                child: Row(
                  children: [
                    Icon(icon, color: colors.primary, size: 24),
                    const SizedBox(width: 8),
                    Expanded(
                      child: CustomPaint(
                        size: const Size(double.infinity, 24),
                        painter: _FeatureMotion(
                          index,
                          active ? _animation.value * 12 : 0,
                          colors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureMotion extends CustomPainter {
  const _FeatureMotion(this.kind, this.phase, this.color);
  final int kind;
  final double phase;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: .45);
    if (kind == 0) {
      for (var i = 0; i < 7; i++) {
        final height = 5 + 15 * (math.sin(phase * 5 + i * .9).abs());
        final x = size.width * i / 8;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, (size.height - height) / 2, 3, height),
            const Radius.circular(2),
          ),
          paint,
        );
      }
    } else {
      for (var i = 0; i < 3; i++) {
        final width = size.width * (i == 2 ? .5 : .85);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 3 + i * 7, width, 3),
            const Radius.circular(2),
          ),
          paint..color = color.withValues(alpha: .2 + .15 * i),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_FeatureMotion oldDelegate) =>
      kind != oldDelegate.kind ||
      phase != oldDelegate.phase ||
      color != oldDelegate.color;
}
