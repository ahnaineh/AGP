import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Greets once on entry, then stays still. Honors reduced motion.
class YariMeetingCompanion extends StatefulWidget {
  const YariMeetingCompanion({super.key});
  @override
  State<YariMeetingCompanion> createState() => _YariMeetingCompanionState();
}

class _YariMeetingCompanionState extends State<YariMeetingCompanion>
    with SingleTickerProviderStateMixin {
  late final _hello = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  bool _started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _hello.value = 1;
    } else if (!_started) {
      _hello.forward();
    }
    _started = true;
  }

  @override
  void dispose() {
    _hello.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: 64,
      height: 60,
      child: AnimatedBuilder(
        animation: _hello,
        builder: (context, _) =>
            CustomPaint(painter: YariCompanionPainter(_hello.value)),
      ),
    ),
  );
}

class YariCompanionPainter extends CustomPainter {
  const YariCompanionPainter(this.progress);
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64, size.height / 60);
    final entrance = Curves.easeOutBack.transform((progress * 2).clamp(0, 1));
    canvas.translate(32, 54);
    canvas.scale(.75 + .25 * entrance);
    canvas.translate(-32, -54);
    canvas.drawOval(
      const Rect.fromLTWH(13, 51, 36, 5),
      Paint()..color = const Color(0xff8450BD).withValues(alpha: .09),
    );
    final purple = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xffDBB0F6), Color(0xffAF75E2), Color(0xff8750BC)],
      ).createShader(const Rect.fromLTWH(9, 10, 43, 44));
    final body = Path()
      ..moveTo(13, 28)
      ..cubicTo(9, 21, 10, 8, 16, 10)
      ..quadraticBezierTo(22, 11, 25, 17)
      ..quadraticBezierTo(31, 14, 37, 17)
      ..cubicTo(43, 9, 49, 10, 48, 19)
      ..quadraticBezierTo(57, 43, 44, 50)
      ..quadraticBezierTo(31, 56, 19, 50)
      ..quadraticBezierTo(8, 46, 13, 28)
      ..close();
    canvas.drawPath(body, purple);
    canvas.drawOval(const Rect.fromLTWH(18, 48, 10, 7), purple);
    canvas.drawOval(const Rect.fromLTWH(36, 48, 10, 7), purple);
    canvas.save();
    canvas.translate(49, 32);
    canvas.rotate(
      -.45 + math.sin(progress * math.pi * 5) * .45 * (1 - progress),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-3, -13, 7, 18),
        const Radius.circular(4),
      ),
      purple,
    );
    canvas.restore();
    final white = Paint()..color = Colors.white;
    final ink = Paint()..color = const Color(0xff45305E);
    for (final x in [25.0, 39.0]) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, 30), width: 9, height: 11),
        white,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x + .7, 30.8), width: 4.2, height: 6),
        ink,
      );
      canvas.drawCircle(Offset(x + 1.3, 29.4), 1, white);
    }
    canvas.drawOval(
      const Rect.fromLTWH(17, 36, 8, 4),
      Paint()..color = const Color(0xffF2ABDA),
    );
    canvas.drawOval(
      const Rect.fromLTWH(40, 36, 8, 4),
      Paint()..color = const Color(0xffF2ABDA),
    );
    canvas.drawArc(
      const Rect.fromLTWH(29, 34, 7, 7),
      .15,
      math.pi - .3,
      false,
      Paint()
        ..color = const Color(0xff594075)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round,
    );
    final sparkle = Paint()..color = const Color(0xffBF86E9);
    canvas.drawCircle(const Offset(6, 15), 2, sparkle);
    canvas.drawCircle(const Offset(56, 9), 1.5, sparkle);
  }

  @override
  bool shouldRepaint(YariCompanionPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
