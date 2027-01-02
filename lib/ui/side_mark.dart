import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import 'theme.dart';

/// The colour the followed player had: a light disc for White, a dark one
/// ringed so it shows on the dark list for Black.
class SideMark extends StatelessWidget {
  const SideMark(this.side, {super.key});

  final Side side;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: side == Side.white ? 'Had White' : 'Had Black',
      child: Container(
        width: sideMarkSize,
        height: sideMarkSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: side == Side.white ? scheme.onSurface : scheme.surface,
          border: Border.all(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
