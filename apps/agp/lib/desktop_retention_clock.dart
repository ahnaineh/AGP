import 'package:flutter/foundation.dart';

final processRetentionClock = RetentionClock();

final class RetentionClock {
  RetentionClock({DateTime Function()? now, Duration Function()? elapsed})
    : _wall = now ?? DateTime.now,
      _elapsed = elapsed ?? _monotonicClock();

  final DateTime Function() _wall;
  final Duration Function() _elapsed;
  DateTime? _clockAnchor;
  Duration _elapsedAnchor = Duration.zero;
  DateTime? _observedWall;
  Duration _observedElapsed = Duration.zero;
  bool _clockAhead = false;

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  ({DateTime time, bool jumped}) sample({bool preview = false}) {
    final wall = _wall();
    final elapsed = _elapsed();
    final assumed = _clockAnchor?.add(elapsed - _elapsedAnchor);
    final previousSample = _observedWall?.add(elapsed - _observedElapsed);
    if (!preview) {
      _observedWall = wall;
      _observedElapsed = elapsed;
    }
    if (assumed != null && assumed.difference(wall) > const Duration(days: 1)) {
      if (!preview) {
        _clockAhead = false;
        _clockAnchor = wall;
        _elapsedAnchor = elapsed;
      }
      return (time: wall, jumped: false);
    }
    if (assumed != null && wall.difference(assumed) > const Duration(days: 1)) {
      if (preview) return (time: assumed, jumped: false);
      final jumped =
          !_clockAhead ||
          (previousSample != null &&
              wall.difference(previousSample) > const Duration(days: 1));
      _clockAhead = true;
      if (jumped) {
        debugPrint('AGP skipped retention after a forward clock jump.');
      }
      return (time: assumed, jumped: jumped);
    }
    if (preview) return (time: wall, jumped: false);
    _clockAhead = false;
    _clockAnchor = wall;
    _elapsedAnchor = elapsed;
    return (time: wall, jumped: false);
  }
}
