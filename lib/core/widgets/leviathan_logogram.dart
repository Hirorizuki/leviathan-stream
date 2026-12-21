import 'package:flutter/material.dart';

/// Image-based renderer for Leviathan's official PNG logogram
/// (`assets/images/leviathan_logo.png`).
///
/// Retains [strokeProgress], [fillProgress], and [strokeWidth] signatures
/// for backward compatibility with existing animated screens.
class LeviathanLogogram extends StatelessWidget {
  const LeviathanLogogram({
    super.key,
    this.size = 64,
    this.strokeProgress = 0,
    this.fillProgress = 1,
    this.strokeWidth = 2.4,
  });

  final double size;
  final double strokeProgress;
  final double fillProgress;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final effectiveOpacity =
        (fillProgress > 0 ? fillProgress : strokeProgress).clamp(0.0, 1.0);

    return SizedBox(
      width: size,
      height: size,
      child: Opacity(
        opacity: effectiveOpacity,
        child: Image.asset(
          'assets/images/leviathan_logo.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}
