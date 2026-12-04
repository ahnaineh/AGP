import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';
import 'duo_geometry.dart';

/// What Duo is doing.
enum DuoPose {
  /// Resting beside you. Blinks now and then and leans toward you.
  idle,
}

/// How much of Duo's face is drawn at a given size.
enum DuoDetail {
  /// 16 px and below: the two marks only.
  marksOnly,

  /// Up to 24 px: larger eyes, no smile.
  small,

  /// Larger sizes: the full face.
  full;

  static DuoDetail forSize(double size) {
    if (size <= 16) return DuoDetail.marksOnly;
    if (size <= 24) return DuoDetail.small;
    return DuoDetail.full;
  }
}

/// The Duo logo and character: "you" and Duo, two quote marks forming a heart.
///
/// Drawn in code from the shared [DuoGeometry]; colours come from the theme
/// ("you" is [AgpThemeTokens.accent], Duo is [AgpThemeTokens.companion]).
///
/// When idle, Duo blinks about every 4 s and leans toward you every ~6 s.
/// The motion is a short one-shot animation started by a timer, so nothing
/// loops between blinks; it stops when [TickerMode] is off, when [animate] is
/// false, and under reduced motion (`MediaQuery.disableAnimationsOf`).
class DuoMark extends StatefulWidget {
  const DuoMark({
    super.key,
    this.size = 24,
    this.pose = DuoPose.idle,
    this.animate = true,
    this.semanticLabel,
  });

  /// Width and height of the square mark.
  final double size;

  final DuoPose pose;

  /// Whether Duo may blink and lean. False draws a still mark.
  final bool animate;

  /// Accessible label. When null the mark is decorative and hidden from
  /// assistive technology.
  final String? semanticLabel;

  /// Interval between blinks.
  static const Duration blinkEvery = Duration(seconds: 4);

  /// Interval between leans toward "you".
  static const Duration leanEvery = Duration(seconds: 6);

  @override
  State<DuoMark> createState() => _DuoMarkState();
}

class _DuoMarkState extends State<DuoMark> with TickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final AnimationController _lean = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  Timer? _blinkTimer;
  Timer? _leanTimer;
  bool _motionAllowed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant DuoMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  void _syncMotion() {
    final allowed =
        widget.animate &&
        widget.pose == DuoPose.idle &&
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (allowed == _motionAllowed) return;
    _motionAllowed = allowed;
    _blinkTimer?.cancel();
    _leanTimer?.cancel();
    _blinkTimer = null;
    _leanTimer = null;
    if (allowed) {
      _blinkTimer = Timer.periodic(DuoMark.blinkEvery, (_) {
        if (mounted && !_blink.isAnimating) _blink.forward(from: 0);
      });
      _leanTimer = Timer.periodic(DuoMark.leanEvery, (_) {
        if (mounted && !_lean.isAnimating) _lean.forward(from: 0);
      });
    } else {
      _blink.value = 0;
      _lean.value = 0;
    }
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _leanTimer?.cancel();
    _blink.dispose();
    _lean.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final mark = SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: Listenable.merge([_blink, _lean]),
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.size),
          painter: DuoMarkPainter(
            you: tokens.accent,
            duo: tokens.companion,
            ink: tokens.companionInk,
            pose: widget.pose,
            detail: DuoDetail.forSize(widget.size),
            blink: _blinkCurve(_blink.value),
            lean: _leanCurve(_lean.value),
          ),
        ),
      ),
    );
    final label = widget.semanticLabel;
    if (label == null) return ExcludeSemantics(child: mark);
    return Semantics(label: label, image: true, child: mark);
  }

  /// 0 = open, 1 = closed: closes fast and reopens.
  static double _blinkCurve(double t) => t < 0.5 ? t * 2 : (1 - t) * 2;

  /// Matches the sheet's keyframes: rest, ease into the lean, hold, return.
  static double _leanCurve(double t) {
    if (t < 0.15) return Curves.easeInOut.transform(t / 0.15);
    if (t < 0.75) return 1;
    return Curves.easeInOut.transform(1 - (t - 0.75) / 0.25);
  }
}

/// Paints the Duo mark into a square canvas.
class DuoMarkPainter extends CustomPainter {
  const DuoMarkPainter({
    required this.you,
    required this.duo,
    required this.ink,
    this.pose = DuoPose.idle,
    this.detail = DuoDetail.full,
    this.blink = 0,
    this.lean = 0,
    this.highlight = const Color(0xFFFFFFFF),
  });

  final Color you;
  final Color duo;
  final Color ink;
  final Color highlight;
  final DuoPose pose;
  final DuoDetail detail;

  /// 0 = eyes open, 1 = eyes closed.
  final double blink;

  /// 0 = upright, 1 = full lean toward "you".
  final double lean;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / DuoGeometry.box;
    canvas.save();
    canvas.scale(scale);

    canvas.drawPath(DuoGeometry.youMark(), Paint()..color = you);

    canvas.save();
    if (lean > 0) {
      canvas.transform(
        DuoGeometry.leanTransform(
          DuoGeometry.leanDegrees * lean,
          amount: lean,
        ).storage,
      );
    }
    canvas.drawPath(DuoGeometry.duoMark(), Paint()..color = duo);
    canvas.translate(DuoGeometry.duoHead.dx, DuoGeometry.duoHead.dy);
    _paintIdleFace(canvas);
    canvas.restore();

    canvas.restore();
  }

  void _paintIdleFace(Canvas canvas) {
    final fill = Paint()..color = ink;
    final open = (1 - 0.9 * blink.clamp(0.0, 1.0));
    switch (detail) {
      case DuoDetail.marksOnly:
        return;
      case DuoDetail.small:
        for (final cx in const [-5.5, 4.0]) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx, -3),
              width: 6.4,
              height: 8 * open,
            ),
            fill,
          );
        }
        return;
      case DuoDetail.full:
        for (final cx in const [-5.5, 3.0]) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(cx, -3),
              width: 4.6,
              height: 6.2 * open,
            ),
            fill,
          );
        }
        if (blink < 0.5) {
          final shine = Paint()..color = highlight;
          canvas.drawCircle(const Offset(-6.2, -4), 0.8, shine);
          canvas.drawCircle(const Offset(2.3, -4), 0.8, shine);
        }
        canvas.drawPath(
          Path()
            ..moveTo(-5, 4)
            ..relativeQuadraticBezierTo(3.5, 3, 7, 0),
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
    }
  }

  @override
  bool shouldRepaint(DuoMarkPainter old) =>
      old.you != you ||
      old.duo != duo ||
      old.ink != ink ||
      old.highlight != highlight ||
      old.pose != pose ||
      old.detail != detail ||
      old.blink != blink ||
      old.lean != lean;
}
