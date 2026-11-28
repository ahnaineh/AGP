import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'yari_meeting_companion.dart';

/// A decorative pointer layer. Its translucent mouse region adds a cursor
/// annotation without consuming button, drag, scroll or text-field hit tests.
class YariCreatureCursor extends StatefulWidget {
  const YariCreatureCursor({super.key, required this.child});
  final Widget child;
  static ValueNotifier<bool>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CursorScope>()?.notifier;
  @override
  State<YariCreatureCursor> createState() => _YariCreatureCursorState();
}

class _YariCreatureCursorState extends State<YariCreatureCursor>
    with SingleTickerProviderStateMixin {
  final _enabled = ValueNotifier(true);
  final _position = ValueNotifier<Offset?>(null);
  late final _poke = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  @override
  void dispose() {
    _enabled.dispose();
    _position.dispose();
    _poke.dispose();
    super.dispose();
  }

  void _move(PointerEvent event) {
    if (!mounted) return;
    if (event.kind == PointerDeviceKind.mouse) {
      final box = context.findRenderObject() as RenderBox?;
      if (box != null &&
          box.hasSize &&
          !box.size.contains(event.localPosition)) {
        _position.value = null;
        return;
      }
      _position.value = event.localPosition;
    }
  }

  @override
  Widget build(BuildContext context) => _CursorScope(
    notifier: _enabled,
    child: ValueListenableBuilder(
      valueListenable: _enabled,
      child: widget.child,
      builder: (context, enabled, child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerMove: _move,
        onPointerDown: (event) {
          if (enabled && event.kind == PointerDeviceKind.mouse) {
            _move(event);
            if (!MediaQuery.disableAnimationsOf(context)) {
              _poke.forward(from: 0);
            }
          }
        },
        child: LayoutBuilder(
          builder: (context, size) => ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (enabled)
                  Positioned.fill(
                    child: MouseRegion(
                      cursor: SystemMouseCursors.none,
                      opaque: false,
                      hitTestBehavior: HitTestBehavior.translucent,
                      onEnter: _move,
                      onHover: _move,
                      onExit: (_) => _position.value = null,
                    ),
                  ),
                if (enabled)
                  ValueListenableBuilder(
                    valueListenable: _position,
                    builder: (context, position, _) {
                      if (position == null) return const SizedBox.shrink();
                      final left = (position.dx - 8)
                          .clamp(0.0, math.max(0.0, size.maxWidth - 56))
                          .toDouble();
                      final top = (position.dy - 8)
                          .clamp(0.0, math.max(0.0, size.maxHeight - 62))
                          .toDouble();
                      return Positioned(
                        left: left,
                        top: top,
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: AnimatedBuilder(
                              animation: _poke,
                              builder: (context, _) => RepaintBoundary(
                                child: CustomPaint(
                                  key: const ValueKey('yari-creature-pointer'),
                                  size: const Size(56, 62),
                                  painter: _CursorPainter(
                                    position - Offset(left, top),
                                    MediaQuery.disableAnimationsOf(context)
                                        ? 0
                                        : math.sin(_poke.value * math.pi),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _CursorScope extends InheritedNotifier<ValueNotifier<bool>> {
  const _CursorScope({required super.notifier, required super.child});
}

class YariCursorToggle extends StatelessWidget {
  const YariCursorToggle({super.key});
  @override
  Widget build(BuildContext context) {
    final enabled = YariCreatureCursor.maybeOf(context);
    if (enabled == null) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: () => enabled.value = !enabled.value,
      icon: Icon(
        enabled.value ? Icons.pets_rounded : Icons.mouse_outlined,
        size: 16,
      ),
      label: Text(
        enabled.value ? 'Creature pointer: on' : 'Creature pointer: off',
      ),
      style: TextButton.styleFrom(
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
    );
  }
}

class _CursorPainter extends CustomPainter {
  const _CursorPainter(this.hotspot, this.press);
  final Offset hotspot;
  final double press;
  @override
  void paint(Canvas canvas, Size size) {
    final purple = Paint()
      ..color = const Color(0xffA96CDD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    // Its hand reaches the real pointer position; the body stays out of the
    // way. A click never follows a delayed or interpolated mascot position.
    canvas.drawLine(
      const Offset(21, 34),
      hotspot + Offset(1 - press, 1 - press),
      purple,
    );
    canvas.save();
    canvas.translate(10, 18 + press * 3);
    canvas.translate(21, 20);
    canvas.scale(1 + press * .05, 1 - press * .08);
    canvas.translate(-21, -20);
    const YariCompanionPainter(1).paint(canvas, const Size(42, 40));
    canvas.restore();
    canvas.drawCircle(hotspot, 2.5, Paint()..color = const Color(0xff8450BD));
    canvas.drawCircle(hotspot, 1, Paint()..color = Colors.white);
    if (press > .1) {
      canvas.drawCircle(
        hotspot,
        4 + press * 8,
        Paint()
          ..color = const Color(0xffA96CDD)
              .withValues(alpha: .4 * (1 - press * .5))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    }
  }

  @override
  bool shouldRepaint(_CursorPainter oldDelegate) =>
      hotspot != oldDelegate.hotspot || press != oldDelegate.press;
}
