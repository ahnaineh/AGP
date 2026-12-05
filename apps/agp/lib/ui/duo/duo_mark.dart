import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';
import 'duo_geometry.dart';

/// What Duo is doing. See `docs/visual/duo/logo/quote-pair/` for the sheet.
enum DuoPose {
  /// The logo: you and Duo side by side. Duo blinks and leans toward you.
  idle,

  /// Recording a meeting: happy closed eyes, sound arcs and a red dot.
  listening,

  /// Preparing an answer: eyes up and to the left, three dots.
  searching,

  /// An answer was found: wide happy eyes, a quote card and a sparkle.
  found,

  /// Nothing in the meetings answers this: tilted, flat mouth and a "?".
  notFound,

  /// A Heads Up item: raised brows, an "o" mouth and a small flag.
  headsUp,

  /// Something went wrong (provider, network, timeout): worried face.
  error,

  /// Empty states and first launch: the tail raised like a wave.
  waving,
}

/// How much of Duo's face is drawn at a given size.
enum DuoDetail {
  /// 16 px and below: the marks only.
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

/// Every colour Duo is drawn with, resolved from the theme.
@immutable
class DuoColors {
  const DuoColors({
    required this.you,
    required this.duo,
    required this.ink,
    required this.outline,
    required this.recording,
    required this.mark,
    required this.cardFill,
    required this.cardHighlight,
    required this.cardText,
    this.highlight = const Color(0xFFFFFFFF),
  });

  factory DuoColors.of(AgpThemeTokens tokens) => DuoColors(
    you: tokens.accent,
    duo: tokens.companion,
    ink: tokens.companionInk,
    outline: tokens.textPrimary,
    recording: tokens.recording,
    mark: tokens.accent,
    cardFill: tokens.surfaceElevated,
    cardHighlight: tokens.citationBg,
    cardText: tokens.citationText,
  );

  /// "You": the theme accent.
  final Color you;

  /// Duo's body: the theme companion.
  final Color duo;

  /// Duo's face, drawn on [duo].
  final Color ink;

  /// Strokes drawn on the page beside Duo (flag pole, quote card border).
  final Color outline;

  /// The listening dot, the Heads Up flag and the found sparkle.
  final Color recording;

  /// The not-found "?".
  final Color mark;

  final Color cardFill;
  final Color cardHighlight;
  final Color cardText;

  /// Tiny highlight in Duo's eyes.
  final Color highlight;

  /// Searching dots, light to dark.
  List<Color> get dots => <Color>[
    Color.lerp(duo, cardFill, 0.45)!,
    duo,
    Color.lerp(duo, outline, 0.35)!,
  ];

  @override
  bool operator ==(Object other) =>
      other is DuoColors &&
      other.you == you &&
      other.duo == duo &&
      other.ink == ink &&
      other.outline == outline &&
      other.recording == recording &&
      other.mark == mark &&
      other.cardFill == cardFill &&
      other.cardHighlight == cardHighlight &&
      other.cardText == cardText &&
      other.highlight == highlight;

  @override
  int get hashCode => Object.hash(
    you,
    duo,
    ink,
    outline,
    recording,
    mark,
    cardFill,
    cardHighlight,
    cardText,
    highlight,
  );
}

/// The Duo logo and character, drawn in code and coloured by the theme.
///
/// [DuoPose.idle] is the logo: "you" ([AgpThemeTokens.accent]) and Duo
/// ([AgpThemeTokens.companion]) as two quote marks forming a heart. The other
/// poses show Duo on its own with a prop, cropped to fill [size].
///
/// Motion is a short one-shot animation started by a timer (idle blinks about
/// every 4 s and leans every ~6 s; listening, searching, Heads Up and waving
/// have their own beat), so nothing loops between beats and `pumpAndSettle`
/// always settles. Changing [pose] cross-fades in 280 ms. Everything is still
/// when [animate] is false, when [TickerMode] is off, and under reduced motion
/// (`MediaQuery.disableAnimationsOf`).
class DuoMark extends StatelessWidget {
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

  /// Whether Duo may move. False draws a still pose.
  final bool animate;

  /// Accessible label. When null the mark is decorative and hidden from
  /// assistive technology.
  final String? semanticLabel;

  /// Interval between idle blinks.
  static const Duration blinkEvery = Duration(seconds: 4);

  /// Interval between idle leans toward "you".
  static const Duration leanEvery = Duration(seconds: 6);

  /// Cross-fade between poses.
  static const Duration poseTransition = Duration(milliseconds: 280);

  /// Whether Duo may move in [context].
  static bool motionAllowed(BuildContext context) =>
      TickerMode.valuesOf(context).enabled &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final mark = SizedBox.square(
      dimension: size,
      child: AnimatedSwitcher(
        duration: still ? Duration.zero : poseTransition,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.88, end: 1).animate(animation),
            child: child,
          ),
        ),
        child: _DuoPoseView(
          key: ValueKey(pose),
          pose: pose,
          size: size,
          animate: animate,
        ),
      ),
    );
    final label = semanticLabel;
    if (label == null) return ExcludeSemantics(child: mark);
    return Semantics(label: label, image: true, child: mark);
  }
}

class _DuoPoseView extends StatefulWidget {
  const _DuoPoseView({
    super.key,
    required this.pose,
    required this.size,
    required this.animate,
  });

  final DuoPose pose;
  final double size;
  final bool animate;

  @override
  State<_DuoPoseView> createState() => _DuoPoseViewState();
}

/// One-shot beat for a pose: how long it lasts, how often it repeats (null =
/// only once, on entry) and whether it plays on entry.
typedef _Beat = ({Duration length, Duration? every, bool onEntry});

class _DuoPoseViewState extends State<_DuoPoseView>
    with TickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final AnimationController _lean = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: _beatFor(widget.pose)?.length ?? Duration.zero,
  );
  final List<Timer> _timers = [];
  bool _motionAllowed = false;
  bool _enteredOnce = false;

  static _Beat? _beatFor(DuoPose pose) => switch (pose) {
    DuoPose.listening => (
      length: const Duration(milliseconds: 1200),
      every: const Duration(milliseconds: 1800),
      onEntry: true,
    ),
    DuoPose.searching => (
      length: const Duration(milliseconds: 900),
      every: const Duration(milliseconds: 1200),
      onEntry: true,
    ),
    DuoPose.found => (
      length: const Duration(milliseconds: 520),
      every: null,
      onEntry: true,
    ),
    DuoPose.headsUp => (
      length: const Duration(milliseconds: 800),
      every: const Duration(seconds: 5),
      onEntry: true,
    ),
    DuoPose.waving => (
      length: const Duration(milliseconds: 1000),
      every: const Duration(seconds: 5),
      onEntry: true,
    ),
    _ => null,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant _DuoPoseView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  void _syncMotion() {
    final allowed = widget.animate && DuoMark.motionAllowed(context);
    if (allowed == _motionAllowed) return;
    _motionAllowed = allowed;
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    if (!allowed) {
      _blink.value = 0;
      _lean.value = 0;
      _beat.value = 0;
      return;
    }
    void every(Duration interval, AnimationController controller) {
      _timers.add(
        Timer.periodic(interval, (_) {
          if (mounted && !controller.isAnimating) controller.forward(from: 0);
        }),
      );
    }

    if (widget.pose == DuoPose.idle) {
      every(DuoMark.blinkEvery, _blink);
      every(DuoMark.leanEvery, _lean);
    }
    if (_beatFor(widget.pose) case final beat?) {
      if (beat.onEntry && !_enteredOnce) _beat.forward(from: 0);
      if (beat.every case final interval?) every(interval, _beat);
    }
    _enteredOnce = true;
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _blink.dispose();
    _lean.dispose();
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = DuoColors.of(AgpThemeTokens.of(context));
    return AnimatedBuilder(
      animation: Listenable.merge([_blink, _lean, _beat]),
      builder: (context, _) => CustomPaint(
        size: Size.square(widget.size),
        painter: DuoMarkPainter(
          colors: colors,
          pose: widget.pose,
          detail: DuoDetail.forSize(widget.size),
          blink: _blinkCurve(_blink.value),
          lean: _leanCurve(_lean.value),
          beat: _beat.value,
        ),
      ),
    );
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

/// Where each pose sits in the 100 x 100 design box: the square region that is
/// scaled to fill the widget, and the centre of Duo's head.
@immutable
class DuoPoseLayout {
  const DuoPoseLayout(this.crop, this.head);

  final Rect crop;
  final Offset head;

  static DuoPoseLayout of(DuoPose pose) => switch (pose) {
    DuoPose.idle => const DuoPoseLayout(
      Rect.fromLTWH(0, 0, 100, 100),
      DuoGeometry.duoHead,
    ),
    DuoPose.listening => const DuoPoseLayout(
      Rect.fromLTWH(15, 12, 72, 72),
      Offset(55, 38),
    ),
    DuoPose.searching => const DuoPoseLayout(
      Rect.fromLTWH(9, 10, 76, 76),
      Offset(55, 40),
    ),
    DuoPose.found => const DuoPoseLayout(
      Rect.fromLTWH(8.5, 9, 78, 78),
      Offset(62, 40),
    ),
    DuoPose.notFound => const DuoPoseLayout(
      Rect.fromLTWH(20, 9, 78, 78),
      Offset(55, 40),
    ),
    DuoPose.headsUp => const DuoPoseLayout(
      Rect.fromLTWH(22, 9.5, 78, 78),
      Offset(52, 40),
    ),
    DuoPose.error => const DuoPoseLayout(
      Rect.fromLTWH(20, 21, 66, 66),
      Offset(55, 40),
    ),
    DuoPose.waving => const DuoPoseLayout(
      Rect.fromLTWH(25, 4, 72, 72),
      Offset(50, 58),
    ),
  };
}

/// Paints Duo in a [pose] into a square canvas.
class DuoMarkPainter extends CustomPainter {
  const DuoMarkPainter({
    required this.colors,
    this.pose = DuoPose.idle,
    this.detail = DuoDetail.full,
    this.blink = 0,
    this.lean = 0,
    this.beat = 0,
    this.bob = 0,
  });

  final DuoColors colors;
  final DuoPose pose;
  final DuoDetail detail;

  /// 0 = eyes open, 1 = eyes closed (idle).
  final double blink;

  /// 0 = upright, 1 = full lean toward "you" (idle).
  final double lean;

  /// Progress of the pose's one-shot beat; 0 is the resting pose.
  final double beat;

  /// Vertical lift of a solo Duo in design units (used by the loader).
  final double bob;

  /// How far the mirrored mark turns so its tail rises like a waving hand.
  static const double wavingTurn = -132;

  bool get _face => detail != DuoDetail.marksOnly;
  bool get _small => detail == DuoDetail.small;

  @override
  void paint(Canvas canvas, Size size) {
    final layout = DuoPoseLayout.of(pose);
    final scale = size.shortestSide / layout.crop.width;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-layout.crop.left, -layout.crop.top);
    switch (pose) {
      case DuoPose.idle:
        _paintIdle(canvas);
      case DuoPose.listening:
        _paintListening(canvas, layout.head);
      case DuoPose.searching:
        _paintSearching(canvas, layout.head);
      case DuoPose.found:
        _paintFound(canvas, layout.head);
      case DuoPose.notFound:
        _paintNotFound(canvas, layout.head);
      case DuoPose.headsUp:
        _paintHeadsUp(canvas, layout.head);
      case DuoPose.error:
        _paintError(canvas, layout.head);
      case DuoPose.waving:
        _paintWaving(canvas, layout.head);
    }
    canvas.restore();
  }

  Paint get _inkFill => Paint()..color = colors.ink;

  Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _body(Canvas canvas, Offset head) {
    canvas.drawPath(
      DuoGeometry.quoteMark().shift(head),
      Paint()..color = colors.duo,
    );
  }

  /// Idle eyes and smile, relative to the head centre already translated.
  void _restingFace(Canvas canvas, {double blink = 0}) {
    if (!_face) return;
    final open = 1 - 0.9 * blink.clamp(0.0, 1.0);
    if (_small) {
      for (final cx in const [-5.5, 4.0]) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(cx, -3), width: 6.4, height: 8 * open),
          _inkFill,
        );
      }
      return;
    }
    for (final cx in const [-5.5, 3.0]) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, -3), width: 4.6, height: 6.2 * open),
        _inkFill,
      );
    }
    if (blink < 0.5) {
      final shine = Paint()..color = colors.highlight;
      canvas.drawCircle(const Offset(-6.2, -4), 0.8, shine);
      canvas.drawCircle(const Offset(2.3, -4), 0.8, shine);
    }
    canvas.drawPath(
      Path()
        ..moveTo(-5, 4)
        ..relativeQuadraticBezierTo(3.5, 3, 7, 0),
      _stroke(colors.ink, 1.6),
    );
  }

  /// Eyes for poses with their own expression; enlarged when small.
  void _eyes(
    Canvas canvas,
    List<Offset> centres, {
    required double rx,
    required double ry,
    bool shine = false,
  }) {
    final grow = _small ? 1.35 : 1.0;
    for (final c in centres) {
      canvas.drawOval(
        Rect.fromCenter(center: c, width: rx * 2 * grow, height: ry * 2 * grow),
        _inkFill,
      );
      if (shine && !_small) {
        canvas.drawCircle(
          c + const Offset(-0.8, -1.2),
          0.9,
          Paint()..color = colors.highlight,
        );
      }
    }
  }

  void _paintIdle(Canvas canvas) {
    canvas.drawPath(DuoGeometry.youMark(), Paint()..color = colors.you);
    canvas.save();
    if (lean > 0) {
      canvas.transform(
        DuoGeometry.leanTransform(
          DuoGeometry.leanDegrees * lean,
          amount: lean,
        ).storage,
      );
    }
    _body(canvas, DuoGeometry.duoHead);
    canvas.translate(DuoGeometry.duoHead.dx, DuoGeometry.duoHead.dy);
    _restingFace(canvas, blink: blink);
    canvas.restore();
  }

  /// Solo Duo with the resting face, lifted by [bob] (the loader).
  void paintSolo(Canvas canvas, Offset head) {
    final lifted = head.translate(0, -bob);
    _body(canvas, lifted);
    canvas.save();
    canvas.translate(lifted.dx, lifted.dy);
    _restingFace(canvas);
    canvas.restore();
  }

  void _paintListening(Canvas canvas, Offset h) {
    // Sound arcs pulse outward on each beat.
    final pulse = math.sin(beat * math.pi);
    final arcs = [
      (
        Path()
          ..moveTo(33, 30)
          ..relativeQuadraticBezierTo(-5, 8, 0, 16),
        0.7 + 0.3 * pulse,
      ),
      (
        Path()
          ..moveTo(27, 26)
          ..relativeQuadraticBezierTo(-8, 12, 0, 24),
        0.45 + 0.5 * pulse,
      ),
    ];
    for (final (path, alpha) in arcs) {
      canvas.drawPath(
        path,
        _stroke(colors.duo.withValues(alpha: alpha.clamp(0.0, 1.0)), 2.2),
      );
    }
    canvas.drawCircle(
      const Offset(72, 22),
      4.5 * (1 + 0.12 * pulse),
      Paint()..color = colors.recording,
    );
    _body(canvas, h);
    if (!_face) return;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    // Happy closed-arc eyes.
    final eyes = Path()
      ..moveTo(-10, -4)
      ..relativeQuadraticBezierTo(3, -3, 6, 0)
      ..moveTo(-1, -4)
      ..relativeQuadraticBezierTo(3, -3, 6, 0);
    canvas.drawPath(eyes, _stroke(colors.ink, _small ? 2.6 : 1.8));
    if (!_small) {
      canvas.drawPath(
        Path()
          ..moveTo(-7, 4)
          ..relativeQuadraticBezierTo(3.5, 3, 7, 0),
        _stroke(colors.ink, 1.6),
      );
    }
    canvas.restore();
  }

  void _paintSearching(Canvas canvas, Offset h) {
    const dots = [Offset(26, 20), Offset(34, 16), Offset(42, 14)];
    final shades = colors.dots;
    for (var i = 0; i < dots.length; i++) {
      // Each dot swells in turn across the beat.
      final local = ((beat - i * 0.2) / 0.5).clamp(0.0, 1.0);
      final swell = beat == 0 ? 0.0 : math.sin(local * math.pi);
      canvas.drawCircle(
        dots[i],
        2.4 * (1 + 0.45 * swell),
        Paint()..color = shades[i],
      );
    }
    _body(canvas, h);
    if (!_face) return;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    if (_small) {
      // Eyes looking up and to the left.
      _eyes(canvas, const [Offset(-7, -5), Offset(2, -5)], rx: 2.1, ry: 2.6);
    } else {
      final white = Paint()..color = colors.highlight;
      for (final c in const [Offset(-6, -4), Offset(3, -4)]) {
        canvas.drawCircle(c, 3.2, white);
        canvas.drawCircle(c, 3.2, _stroke(colors.ink, 1.1));
        canvas.drawCircle(c + const Offset(-1.2, -1.4), 1.5, _inkFill);
      }
      canvas.drawLine(
        const Offset(-5, 5),
        const Offset(0, 5),
        _stroke(colors.ink, 1.6),
      );
    }
    canvas.restore();
  }

  void _paintFound(Canvas canvas, Offset h) {
    // A small quote card held up beside Duo.
    final card = RRect.fromRectAndRadius(
      const Rect.fromLTWH(10, 30, 32, 22),
      const Radius.circular(4),
    );
    canvas.drawRRect(card, Paint()..color = colors.cardFill);
    canvas.drawRRect(card, _stroke(colors.outline, 1.4));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(14, 35, 22, 4.5),
        const Radius.circular(1.5),
      ),
      Paint()..color = colors.cardHighlight,
    );
    final lines = _stroke(colors.cardText, 2);
    canvas.drawLine(const Offset(15, 37.3), const Offset(35, 37.3), lines);
    canvas.drawLine(const Offset(15, 45), const Offset(29, 45), lines);
    // Arm reaching to the card.
    canvas.drawPath(
      Path()
        ..moveTo(h.dx - 12, h.dy + 12)
        ..relativeQuadraticBezierTo(-6, 0, -10, -5),
      _stroke(colors.duo, 3),
    );
    _body(canvas, h);
    // Sparkle pops in on entry.
    final pop = beat <= 0 || beat >= 1
        ? 1.0
        : Curves.easeOutBack.transform(beat);
    canvas.save();
    canvas.translate(79, 21);
    canvas.scale(pop);
    canvas.translate(-79, -21);
    final sparkle = _stroke(colors.recording, 1.6);
    canvas.drawLine(const Offset(78, 20), const Offset(81, 17), sparkle);
    canvas.drawLine(const Offset(81, 27), const Offset(85, 26), sparkle);
    canvas.drawLine(const Offset(74, 15), const Offset(75, 11), sparkle);
    canvas.restore();
    if (!_face) return;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    _eyes(
      canvas,
      const [Offset(-6, -4), Offset(3, -4)],
      rx: 2.6,
      ry: 3.4,
      shine: true,
    );
    if (!_small) {
      canvas.drawPath(
        Path()
          ..moveTo(-6, 3)
          ..relativeQuadraticBezierTo(4.5, 5, 9, 0)
          ..close(),
        _inkFill,
      );
    }
    canvas.restore();
  }

  void _paintNotFound(Canvas canvas, Offset h) {
    canvas.save();
    canvas.translate(55, 60);
    canvas.rotate(-8 * math.pi / 180);
    canvas.translate(-55, -60);
    _body(canvas, h);
    if (_face) {
      canvas.save();
      canvas.translate(h.dx, h.dy);
      _eyes(canvas, const [Offset(-5.5, -3), Offset(3, -3)], rx: 2.3, ry: 2.8);
      if (!_small) {
        canvas.drawPath(
          Path()
            ..moveTo(-5, 5)
            ..relativeQuadraticBezierTo(3.5, -1.5, 7, 0),
          _stroke(colors.ink, 1.6),
        );
      }
      canvas.restore();
    }
    canvas.restore();
    // The "?" beside Duo, drawn as a path so it needs no font.
    canvas.drawPath(
      Path()
        ..moveTo(73.5, 15)
        ..arcToPoint(
          const Offset(80.5, 19),
          radius: const Radius.circular(4.8),
          largeArc: true,
        )
        ..quadraticBezierTo(78, 20.5, 78, 24),
      _stroke(colors.mark, 3),
    );
    canvas.drawCircle(const Offset(78, 29), 1.9, Paint()..color = colors.mark);
  }

  void _paintHeadsUp(Canvas canvas, Offset h) {
    // Arm holding a flag pole.
    canvas.drawPath(
      Path()
        ..moveTo(h.dx + 15, h.dy + 8)
        ..relativeQuadraticBezierTo(6, -4, 8, -12),
      _stroke(colors.duo, 3),
    );
    canvas.drawLine(
      const Offset(75, 36),
      const Offset(75, 12),
      _stroke(colors.outline, 1.6),
    );
    final wave = math.sin(beat * math.pi * 2) * 2.2;
    canvas.drawPath(
      Path()
        ..moveTo(75, 12)
        ..quadraticBezierTo(82, 12 + wave, 89, 12)
        ..lineTo(86, 17)
        ..lineTo(89, 22)
        ..quadraticBezierTo(82, 22 + wave, 75, 22)
        ..close(),
      Paint()..color = colors.recording,
    );
    _body(canvas, h);
    if (!_face) return;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    canvas.drawPath(
      Path()
        ..moveTo(-8.5, -9)
        ..relativeQuadraticBezierTo(3.5, -3.5, 7, -1)
        ..moveTo(1, -10)
        ..relativeQuadraticBezierTo(3.5, -2.5, 7, 1),
      _stroke(colors.ink, _small ? 2.2 : 1.6),
    );
    _eyes(canvas, const [Offset(-5, -3), Offset(4, -3)], rx: 2.4, ry: 3.3);
    if (!_small) {
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(-0.5, 5), width: 4, height: 4.8),
        _inkFill,
      );
    }
    canvas.restore();
  }

  void _paintError(Canvas canvas, Offset h) {
    _body(canvas, h);
    if (!_face) return;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    // Worried brows: inner ends raised.
    canvas.drawPath(
      Path()
        ..moveTo(-10.5, -7.5)
        ..quadraticBezierTo(-7.5, -8.5, -4, -11)
        ..moveTo(5, -7.5)
        ..quadraticBezierTo(2, -8.5, -1.5, -11),
      _stroke(colors.ink, _small ? 2.2 : 1.5),
    );
    _eyes(canvas, const [Offset(-5.5, -2), Offset(3, -2)], rx: 2.2, ry: 2.9);
    if (!_small) {
      // Wavy mouth.
      final mouth = Path()..moveTo(-6, 6);
      for (var i = 0; i < 4; i++) {
        mouth.relativeQuadraticBezierTo(1.25, i.isEven ? -1.6 : 1.6, 2.5, 0);
      }
      canvas.drawPath(mouth, _stroke(colors.ink, 1.4));
    }
    canvas.restore();
  }

  void _paintWaving(Canvas canvas, Offset h) {
    // The mark mirrored and turned so its tail rises from Duo's side like a
    // raised hand; each beat waves it twice around the head.
    final wave = math.sin(beat * math.pi * 4) * (1 - beat) * 10;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    canvas.rotate((wavingTurn + wave) * math.pi / 180);
    canvas.scale(-1, 1);
    canvas.drawPath(DuoGeometry.quoteMark(), Paint()..color = colors.duo);
    canvas.restore();
    // Motion lines beside the raised tail.
    if (!_small && _face) {
      final lines = _stroke(colors.duo.withValues(alpha: 0.7), 1.8);
      canvas.drawPath(
        Path()
          ..moveTo(79, 17)
          ..relativeQuadraticBezierTo(3, 4, 1, 9)
          ..moveTo(84, 13)
          ..relativeQuadraticBezierTo(4, 6, 1.5, 13),
        lines,
      );
    }
    if (!_face) return;
    canvas.save();
    canvas.translate(h.dx, h.dy);
    _restingFace(canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(DuoMarkPainter old) =>
      old.colors != colors ||
      old.pose != pose ||
      old.detail != detail ||
      old.blink != blink ||
      old.lean != lean ||
      old.beat != beat ||
      old.bob != bob;
}
