import 'package:flutter/material.dart';

enum YariSymbol { chat, meetings, settings }

/// Small vector companions to the speech bubble above the Yari wordmark's i.
class YariIcon extends StatelessWidget {
  const YariIcon(this.symbol, {super.key, this.size = 24});

  final YariSymbol symbol;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _YariIconPainter(symbol)),
    ),
  );
}

class _YariIconPainter extends CustomPainter {
  const _YariIconPainter(this.symbol);
  final YariSymbol symbol;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final purple = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xffD4A4F2), Color(0xff9F5BDD), Color(0xff7946AA)],
      ).createShader(const Rect.fromLTWH(0, 0, 24, 24));
    final white = Paint()..color = Colors.white;
    switch (symbol) {
      case YariSymbol.chat:
        final bubble = Path()
          ..moveTo(10, 3)
          ..cubicTo(4.5, 3, 1.5, 6.3, 1.5, 10.5)
          ..cubicTo(1.5, 13.6, 3.5, 16.1, 6.5, 17.1)
          ..quadraticBezierTo(6.4, 19.1, 4.9, 20.5)
          ..quadraticBezierTo(4.2, 21.5, 5.8, 21.1)
          ..quadraticBezierTo(9.1, 20.8, 11.5, 18)
          ..lineTo(14, 18)
          ..cubicTo(19.4, 18, 22.5, 14.7, 22.5, 10.5)
          ..cubicTo(22.5, 6.3, 19.4, 3, 14, 3)
          ..close();
        canvas.drawPath(bubble, purple);
        for (final x in [7.5, 12.0, 16.5]) {
          canvas.drawCircle(Offset(x, 10.5), 1.35, white);
        }
      case YariSymbol.meetings:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(5, 1.5, 17, 18),
            const Radius.circular(5),
          ),
          Paint()..color = const Color(0xffDFC6F4),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(1.5, 5, 18, 17),
            const Radius.circular(5),
          ),
          purple,
        );
        canvas.drawCircle(const Offset(10.5, 11), 2.4, white);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(6, 14.5, 9, 3.5),
            const Radius.circular(1.75),
          ),
          white,
        );
      case YariSymbol.settings:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(1.5, 1.5, 21, 21),
            const Radius.circular(7),
          ),
          purple,
        );
        final track = Paint()
          ..color = Colors.white.withValues(alpha: .7)
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round;
        for (final y in [8.0, 16.0]) {
          canvas.drawLine(Offset(6, y), Offset(18, y), track);
        }
        canvas.drawCircle(const Offset(10, 8), 2.5, white);
        canvas.drawCircle(const Offset(15, 16), 2.5, white);
    }
  }

  @override
  bool shouldRepaint(_YariIconPainter oldDelegate) =>
      oldDelegate.symbol != symbol;
}
