import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'yari_meeting_companion.dart';
import 'yari_creature_cursor.dart';

/// The opening page. Motion remains visible while this page is open and stops
/// when the user navigates away. All animation honors reduced-motion settings.
class YariFeatureTour extends StatefulWidget {
  const YariFeatureTour({
    super.key,
    required this.onClose,
    required this.onExplore,
    this.onRecord,
    this.onImport,
  });
  final VoidCallback onClose, onExplore;
  final VoidCallback? onRecord, onImport;
  @override
  State<YariFeatureTour> createState() => _YariFeatureTourState();
}

class _YariFeatureTourState extends State<YariFeatureTour>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  bool _reduced = false, _paused = false;
  int? _chosen;
  static const titles = [
    'Capture the conversation',
    'Keep what matters',
    'Find the answer',
  ];
  static const details = [
    'Record app audio and your microphone into your meeting library.',
    'Keep recordings, transcripts and your notes together.',
    'Ask about your meetings and follow answers back to their sources.',
  ];
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced || _paused) {
      _motion.stop();
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _motion,
    builder: (context, _) {
      final index = _chosen ?? (_motion.value * 3).floor().clamp(0, 2);
      final colors = Theme.of(context).colorScheme;
      return LayoutBuilder(
        builder: (context, size) {
          final wide = size.maxWidth >= 940;
          final small = size.maxWidth < 560;
          final pad = small ? 20.0 : 40.0;
          final heading = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    'YOUR MEETING COMPANION',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.7,
                      color: colors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text(
                'Your meetings,',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: small ? 35 : 48,
                  height: 1.12,
                  letterSpacing: -1.8,
                ),
              ),
              Text(
                'a little lighter.',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: small ? 35 : 48,
                  height: 1.12,
                  letterSpacing: -1.8,
                  color: colors.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Be in the conversation.\nBring the important bits back with you.',
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurfaceVariant, height: 1.65),
              ),
              const SizedBox(height: 28),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: widget.onRecord ?? widget.onExplore,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    icon: Icon(
                      widget.onRecord == null
                          ? Icons.folder_open_rounded
                          : Icons.mic_rounded,
                      size: 19,
                    ),
                    label: Text(
                      widget.onRecord == null
                          ? 'Open my meetings'
                          : 'Record a meeting',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onClose,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: const Text('Open chat'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (widget.onImport != null)
                TextButton.icon(
                  onPressed: widget.onImport,
                  icon: const Icon(Icons.note_add_outlined, size: 16),
                  label: const Text('Or import a transcript'),
                ),
            ],
          );
          final stage = _DemoStage(
            index: index,
            phase: _motion.value,
            paused: _paused || _reduced,
            onPause: _reduced
                ? null
                : () => setState(() {
                    _paused = !_paused;
                    if (_paused) {
                      _motion.stop();
                    } else {
                      _chosen = null;
                      _motion.repeat();
                    }
                  }),
          );
          return SingleChildScrollView(
            key: const PageStorageKey('yari-welcome-scroll'),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, small ? 28 : 38, pad, 26),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(flex: 10, child: heading),
                            const SizedBox(width: 40),
                            Expanded(flex: 12, child: stage),
                          ],
                        )
                      else ...[
                        heading,
                        const SizedBox(height: 28),
                        stage,
                      ],
                      const SizedBox(height: 26),
                      if (small) ...[
                        for (var i = 0; i < 3; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _featureTab(context, i, index),
                          ),
                      ] else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < 3; i++) ...[
                              if (i > 0) const SizedBox(width: 12),
                              Expanded(child: _featureTab(context, i, index)),
                            ],
                          ],
                        ),
                      const SizedBox(height: 12),
                      const Align(
                        alignment: Alignment.centerRight,
                        child: YariCursorToggle(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );

  Widget _featureTab(BuildContext context, int index, int active) {
    final colors = Theme.of(context).colorScheme;
    final selected = index == active;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected
            ? colors.secondaryContainer.withValues(alpha: .55)
            : colors.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected
                ? colors.primary.withValues(alpha: .35)
                : colors.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _chosen = index),
          child: Container(
            constraints: const BoxConstraints(minHeight: 104),
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '0${index + 1}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titles[index],
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        details[index],
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DemoStage extends StatelessWidget {
  const _DemoStage({
    required this.index,
    required this.phase,
    required this.paused,
    this.onPause,
  });
  final int index;
  final double phase;
  final bool paused;
  final VoidCallback? onPause;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final compact = MediaQuery.sizeOf(context).width < 560;
    final float = math.sin(phase * math.pi * 8) * 6;
    final ink = dark ? const Color(0xffEAD8FC) : const Color(0xff472A64);
    return Container(
      height: 355,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [const Color(0xff38254D), const Color(0xff24182F)]
              : [const Color(0xffEAD9FB), const Color(0xffF9F3FF)],
        ),
        border: Border.all(
          color: dark ? const Color(0xff654282) : const Color(0xffE8D9F4),
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: CustomPaint(painter: _OrbitPainter(phase, dark)),
            ),
          ),
          Positioned(
            left: 22,
            top: 17,
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: ink, size: 15),
                const SizedBox(width: 7),
                Text(
                  'FEATURE PREVIEW',
                  style: TextStyle(
                    fontFamily: 'Manrope',
                    color: ink,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: 10,
            top: 7,
            child: IconButton(
              onPressed: onPause,
              tooltip: paused
                  ? 'Play welcome animation'
                  : 'Pause welcome animation',
              icon: Icon(
                paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                color: ink,
                size: 20,
              ),
            ),
          ),
          Positioned(
            left: 22,
            right: 22,
            top: 67 + float,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 400),
              child: _DemoCard(
                key: ValueKey(index),
                index: index,
                phase: phase,
              ),
            ),
          ),
          Positioned(
            left: 24,
            bottom: 31,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: dark
                    ? const Color(0xff49325F)
                    : Colors.white.withValues(alpha: .85),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                [
                  'Audio stays in your library',
                  'The details, all together',
                  'An answer. And its source.',
                ][index],
                style: TextStyle(
                  color: ink,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Positioned(
            right: 17,
            bottom: 10 + float * .5,
            child: Transform.rotate(
              angle: math.sin(phase * math.pi * 4) * .035,
              child: SizedBox(
                width: compact ? 84 : 116,
                height: compact ? 80 : 110,
                child: FittedBox(child: const YariMeetingCompanion()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DemoCard extends StatelessWidget {
  const _DemoCard({super.key, required this.index, required this.phase});
  final int index;
  final double phase;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: const Color(0xff75429E).withValues(alpha: .12),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: switch (index) {
        0 => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _icon(Icons.graphic_eq_rounded, colors),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Meeting audio',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'App sound + microphone',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 19),
            SizedBox(
              height: 46,
              width: double.infinity,
              child: CustomPaint(painter: _WavePainter(phase, colors.primary)),
            ),
            const SizedBox(height: 12),
            Text(
              'Be present. Keep the conversation.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        1 => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _icon(Icons.auto_awesome_motion_rounded, colors),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Your meeting, organized',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            for (final label in [
              'Decisions worth keeping',
              'Ideas to come back to',
              'Your notes and next steps',
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: colors.primary.withValues(alpha: .6),
                      size: 15,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        _ => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _icon(Icons.chat_bubble_rounded, colors),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '“What did we decide?”',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 17),
            Text(
              'Find the decision.\nGo back to where it was said.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Icons.link_rounded, color: colors.primary, size: 16),
                const SizedBox(width: 6),
                Text(
                  'Answers with sources',
                  style: TextStyle(
                    color: colors.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      },
    );
  }

  Widget _icon(IconData icon, ColorScheme colors) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: colors.secondaryContainer,
      borderRadius: BorderRadius.circular(13),
    ),
    child: Icon(icon, color: colors.primary, size: 21),
  );
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.phase, this.color);
  final double phase;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    const count = 38;
    final step = size.width / count;
    for (var i = 0; i < count; i++) {
      final envelope = math.sin(math.pi * (i + 1) / (count + 1));
      final height =
          5 +
          envelope *
              34 *
              (.25 + .75 * math.sin(phase * math.pi * 50 + i * .65).abs());
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            i * step,
            (size.height - height) / 2,
            math.max(2, step * .45),
            height,
          ),
          const Radius.circular(3),
        ),
        Paint()..color = color.withValues(alpha: .4 + .5 * envelope),
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) =>
      phase != oldDelegate.phase || color != oldDelegate.color;
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter(this.phase, this.dark);
  final double phase;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = (dark ? Colors.white : const Color(0xff9B68C7)).withValues(
        alpha: .10,
      );
    final center = Offset(size.width * .74, size.height * .65);
    for (final radius in [90.0, 150.0, 215.0]) {
      canvas.drawCircle(center, radius, paint);
    }
    for (var i = 0; i < 3; i++) {
      final angle = phase * math.pi * 2 + i * 2.1;
      final radius = 90.0 + i * 60;
      canvas.drawCircle(
        center + Offset(math.cos(angle) * radius, math.sin(angle) * radius),
        4,
        Paint()..color = const Color(0xffB88AE0).withValues(alpha: .45),
      );
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) =>
      phase != oldDelegate.phase || dark != oldDelegate.dark;
}
