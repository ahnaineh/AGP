import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Shared geometry for the Duo mark, in a 100 x 100 design box.
///
/// Matches `docs/visual/duo/logo/quote-pair/duo-logo-character.svg`: two
/// quote marks whose tails meet to form a heart. "You" is the mirrored mark on
/// the left; Duo is the mark at your right hand.
abstract final class DuoGeometry {
  /// Side of the square design box every coordinate below lives in.
  static const double box = 100;

  /// Centre of the "you" head (drawn mirrored).
  static const Offset youHead = Offset(33, 36);

  /// Centre of Duo's head.
  static const Offset duoHead = Offset(67, 36);

  /// Radius of a quote-mark head.
  static const double headRadius = 15;

  /// Point Duo leans around: near where its tail meets yours (the CSS sheet's
  /// `transform-origin: 30% 100%` of Duo's bounding box).
  static const Offset leanPivot = Offset(59.6, 81);

  /// Full idle lean, in degrees (negative leans toward "you").
  static const double leanDegrees = -5;

  /// One quote mark centred on its head, matching the SVG path
  /// `M -15 0 A 15 15 0 1 1 15 0 C 15 22 2 38 -17 45 C -6 35 1 25 0 15
  /// A 15 15 0 0 1 -15 0 Z`.
  static Path quoteMark() => Path()
    ..moveTo(-15, 0)
    ..arcToPoint(
      const Offset(15, 0),
      radius: const Radius.circular(15),
      largeArc: true,
    )
    ..cubicTo(15, 22, 2, 38, -17, 45)
    ..cubicTo(-6, 35, 1, 25, 0, 15)
    ..arcToPoint(const Offset(-15, 0), radius: const Radius.circular(15))
    ..close();

  /// The "you" mark, placed in the design box.
  static Path youMark() => quoteMark().transform(
    (Matrix4.identity()
          ..translateByDouble(youHead.dx, youHead.dy, 0, 1)
          ..scaleByDouble(-1, 1, 1, 1))
        .storage,
  );

  /// Duo's mark, placed in the design box.
  static Path duoMark() => quoteMark().shift(duoHead);

  /// Rotation matrix for a lean of [degrees] around [pivot], plus the sheet's
  /// small `translate(-1px, -1px)` scaled by [amount].
  static Matrix4 leanTransform(
    double degrees, {
    Offset pivot = leanPivot,
    double amount = 1,
  }) {
    final radians = degrees * math.pi / 180;
    return Matrix4.identity()
      ..translateByDouble(pivot.dx - amount, pivot.dy - amount, 0, 1)
      ..rotateZ(radians)
      ..translateByDouble(-pivot.dx, -pivot.dy, 0, 1);
  }

  /// Bounds of Duo's head circle after a lean of [degrees].
  static Rect duoHeadBoundsAfterLean(double degrees) {
    final centre = MatrixUtils.transformPoint(leanTransform(degrees), duoHead);
    return Rect.fromCircle(center: centre, radius: headRadius);
  }
}
