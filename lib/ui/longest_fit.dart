import 'package:flutter/material.dart';

/// The longest of [choices] that fits the room on one line, or on [lines] of
/// them, the last one cut short when none does: a narrow pane leaves out whole facts rather than
/// ending in half of one. Whoever shows it says all of it on hover.
class LongestFit extends StatelessWidget {
  const LongestFit({
    super.key,
    required this.choices,
    required this.style,
    this.lines = 1,
  });

  /// Longest first.
  final List<String> choices;
  final TextStyle? style;
  final int lines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      // As [Text] draws it, letter spacing and all.
      final drawn = DefaultTextStyle.of(context).style.merge(style);
      final shown = choices.firstWhere((choice) {
        final painter =
            TextPainter(
              text: TextSpan(text: choice, style: drawn),
              textDirection: direction,
              textScaler: scaler,
              maxLines: lines,
            )..layout(
              maxWidth: lines == 1 ? double.infinity : constraints.maxWidth,
            );
        final fits =
            !painter.didExceedMaxLines && painter.width <= constraints.maxWidth;
        painter.dispose();
        return fits;
      }, orElse: () => choices.last);
      return Text(
        shown,
        style: style,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}
