import 'package:flutter/material.dart';

import '../../../core/theme/leviathan_colors.dart';

/// Video loading state: a dark-purple ring with a caption underneath.
class PlayerLoadingIndicator extends StatelessWidget {
  const PlayerLoadingIndicator({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RepaintBoundary(
          child: SizedBox.square(
            dimension: size,
            child: const CircularProgressIndicator(
              strokeWidth: 3,
              color: LeviathanColors.primaryPurple,
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Memuat video...',
          style: TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w500,
            decoration: TextDecoration.none,
          ),
        ),
      ],
    );
  }
}
