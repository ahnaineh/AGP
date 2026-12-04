import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';
import 'duo_mark.dart';

/// Duo's loading animation: replaces indeterminate spinners and bars.
///
/// Duo's head bobs gently (16–48 px). Like the spinner it replaces, it loops
/// while shown; it stops when [TickerMode] is off and is still under reduced
/// motion. It always exposes a [semanticLabel] ("Loading" by default).
class DuoLoader extends StatefulWidget {
  const DuoLoader({super.key, this.size = 24, this.semanticLabel = 'Loading'})
    : inline = false;

  /// A loader for a spot that used to hold a full-width indeterminate bar:
  /// Duo sits at the start of the row instead of stretching across it.
  const DuoLoader.inline({
    super.key,
    this.size = 20,
    this.semanticLabel = 'Loading',
  }) : inline = true;

  final double size;
  final String semanticLabel;

  /// Whether the loader aligns to the start of a full-width row.
  final bool inline;

  /// One bob, up and back.
  static const Duration period = Duration(milliseconds: 900);

  @override
  State<DuoLoader> createState() => _DuoLoaderState();
}

class _DuoLoaderState extends State<DuoLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bob = AnimationController(
    vsync: this,
    duration: DuoLoader.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (DuoMark.motionAllowed(context)) {
      if (!_bob.isAnimating) _bob.repeat();
    } else {
      _bob
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _bob.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = DuoColors.of(AgpThemeTokens.of(context));
    final loader = Semantics(
      label: widget.semanticLabel,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _bob,
          builder: (context, _) => CustomPaint(
            size: Size.square(widget.size),
            painter: DuoLoaderPainter(
              colors: colors,
              detail: DuoDetail.forSize(widget.size),
              lift: math.sin(_bob.value * math.pi),
            ),
          ),
        ),
      ),
    );
    if (!widget.inline) return loader;
    return Align(alignment: AlignmentDirectional.centerStart, child: loader);
  }
}

/// Paints Duo alone, lifted by [lift] (0 = resting, 1 = top of the bob).
class DuoLoaderPainter extends CustomPainter {
  const DuoLoaderPainter({
    required this.colors,
    required this.detail,
    required this.lift,
  });

  final DuoColors colors;
  final DuoDetail detail;
  final double lift;

  static const Rect crop = Rect.fromLTWH(14, 13, 72, 72);
  static const Offset head = Offset(55, 36);

  /// Highest bob, in design units.
  static const double maxLift = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / crop.width;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-crop.left, -crop.top);
    // A soft shadow that shrinks as Duo rises.
    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(42, 83),
        width: 22 - 6 * lift,
        height: 3,
      ),
      Paint()..color = colors.duo.withValues(alpha: 0.25 - 0.1 * lift),
    );
    DuoMarkPainter(
      colors: colors,
      detail: detail,
      bob: maxLift * lift,
    ).paintSolo(canvas, head);
    canvas.restore();
  }

  @override
  bool shouldRepaint(DuoLoaderPainter old) =>
      old.colors != colors || old.detail != detail || old.lift != lift;
}

/// A determinate progress bar with Duo beside it, in Duo's colour.
///
/// Keeps the real [value] visible (it is a [LinearProgressIndicator]); a null
/// [value] falls back to [DuoLoader.inline].
class DuoProgressBar extends StatelessWidget {
  const DuoProgressBar({
    super.key,
    required this.value,
    this.semanticsLabel,
    this.semanticsValue,
    this.duoSize = 18,
  });

  final double? value;
  final String? semanticsLabel;
  final String? semanticsValue;
  final double duoSize;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    if (value == null) {
      return DuoLoader.inline(
        size: duoSize,
        semanticLabel: semanticsLabel ?? 'Loading',
      );
    }
    final tokens = AgpThemeTokens.of(context);
    return Row(
      children: [
        DuoMark(size: duoSize, animate: false),
        SizedBox(width: tokens.spaceSm),
        Expanded(
          child: LinearProgressIndicator(
            value: value,
            color: tokens.companion,
            backgroundColor: tokens.companion.withValues(alpha: 0.18),
            semanticsLabel: semanticsLabel,
            semanticsValue: semanticsValue,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
          ),
        ),
      ],
    );
  }
}
