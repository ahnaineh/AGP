import 'dart:async';

import 'package:flutter/material.dart';

import 'duo_mark.dart';

/// A brief Duo reaction that shows a [pose] for [hold], then fades away.
///
/// Used beside content (for example a finished answer) without covering or
/// moving it: it only ever takes its own small square, then shrinks to
/// nothing. Under reduced motion it appears and disappears without fading.
class DuoReaction extends StatefulWidget {
  const DuoReaction({
    super.key,
    this.pose = DuoPose.found,
    this.size = 24,
    this.hold = const Duration(milliseconds: 2600),
    this.semanticLabel,
    this.onFinished,
  });

  final DuoPose pose;
  final double size;
  final Duration hold;
  final String? semanticLabel;

  /// Called once the reaction has gone.
  final VoidCallback? onFinished;

  static const Duration fade = Duration(milliseconds: 300);

  @override
  State<DuoReaction> createState() => _DuoReactionState();
}

class _DuoReactionState extends State<DuoReaction> {
  Timer? _timer;
  bool _visible = true;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.hold, () {
      if (!mounted) return;
      setState(() => _visible = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _finish() {
    if (_gone || !mounted) return;
    setState(() => _gone = true);
    widget.onFinished?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const SizedBox.shrink();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!_visible && still) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
      return const SizedBox.shrink();
    }
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: DuoReaction.fade,
      onEnd: _visible ? null : _finish,
      child: DuoMark(
        size: widget.size,
        pose: widget.pose,
        semanticLabel: widget.semanticLabel,
      ),
    );
  }
}
