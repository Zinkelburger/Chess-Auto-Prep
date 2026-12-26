import 'package:flutter/material.dart';

/// The longest of [choices] that fits the room on one line, the last one cut
/// short when none does: a narrow pane leaves out whole facts rather than
/// ending in half of one. Whoever shows it says all of it on hover.
class LongestFit extends StatelessWidget {
  const LongestFit({super.key, required this.choices, required this.style});

  /// Longest first.
  final List<String> choices;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      // As [Text] draws it, letter spacing and all.
      final drawn = DefaultTextStyle.of(context).style.merge(style);
      final shown = choices.firstWhere((choice) {
        final painter = TextPainter(
          text: TextSpan(text: choice, style: drawn),
          textDirection: direction,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final fits = painter.width <= constraints.maxWidth;
        painter.dispose();
        return fits;
      }, orElse: () => choices.last);
      return Text(
        shown,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}
