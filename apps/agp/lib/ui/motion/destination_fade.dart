import 'package:flutter/widgets.dart';

/// Fades and slightly lifts [child] in whenever [destination] changes.
///
/// The child is never remounted, so page state survives the transition.
/// Does nothing when the platform asks for reduced motion.
class DestinationFade extends StatefulWidget {
  const DestinationFade({
    super.key,
    required this.destination,
    required this.child,
    this.duration = const Duration(milliseconds: 200),
  });

  final Object destination;
  final Widget child;
  final Duration duration;

  @override
  State<DestinationFade> createState() => _DestinationFadeState();
}

class _DestinationFadeState extends State<DestinationFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(covariant DestinationFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.destination != widget.destination &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      child: widget.child,
      builder: (context, child) {
        // Same wrappers at every value, so the page's state is never rebuilt.
        final t = _curve.value;
        return Opacity(
          opacity: 0.35 + 0.65 * t,
          child: Transform.translate(
            offset: Offset(0, 6 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}
