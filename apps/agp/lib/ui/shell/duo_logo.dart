import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

/// The Duo mark: an avocado seed and its flesh, side by side.
class DuoLogoDots extends StatelessWidget {
  const DuoLogoDots({super.key, this.size = 9});

  /// Diameter of each dot.
  final double size;

  static const Color seed = Color(0xFF6B3E23);
  static const Color seedOnDark = Color(0xFFC08A5C);
  static const Color flesh = Color(0xFF9DB84A);

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _dot(tokens.isDark ? seedOnDark : seed),
        SizedBox(width: size / 4.5),
        _dot(flesh),
      ],
    );
  }

  Widget _dot(Color color) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
