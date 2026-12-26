import 'dart:math' show max;

import 'package:flutter/material.dart';

import 'column_top.dart' show wordsWidth;
import 'theme.dart';

/// A few answers side by side, one chosen: `Read | Edit`, `White | Black`.
///
/// One look for every segmented choice in the app: compact, no tick on the
/// chosen one (the fill says it), so a segment never grows when it is
/// picked and the row beside it never moves. Answers too wide for their
/// room, as large text makes them, are set smaller, all alike and never broken.
class Segments<T> extends StatelessWidget {
  const Segments({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.emptyAllowed = false,
    this.narrow = false,
  });

  final List<ButtonSegment<T>> segments;

  /// The chosen answer. A value no segment has, such as null where null
  /// is not one of the answers, is none chosen, for [emptyAllowed].
  final T? selected;

  /// Null shows the choice but does not let it change.
  final ValueChanged<T>? onChanged;

  /// Whether picking the chosen answer again unchooses it. [onChanged] is
  /// not called then: what is chosen is read from [selected].
  final bool emptyAllowed;

  /// Tighter padding, for a column that has little room, whose width the
  /// answers share. Elsewhere they are as wide as their words, at the left.
  final bool narrow;

  static const _style = ButtonStyle(
    animationDuration: Duration.zero,
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.s)),
  );

  static const _narrow = ButtonStyle(
    animationDuration: Duration.zero,
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.xs)),
  );

  /// [segment] with its answer as wide as the [widest], so that they all shrink
  /// by as much.
  static ButtonSegment<T> _whole<T>(ButtonSegment<T> segment, double widest) =>
      ButtonSegment(
        value: segment.value,
        icon: segment.icon,
        label: switch (segment.label) {
          final label? => FittedBox(
            fit: BoxFit.scaleDown,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: widest),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: DefaultTextStyle.merge(softWrap: false, child: label),
              ),
            ),
          ),
          null => null,
        },
        tooltip: segment.tooltip,
        enabled: segment.enabled,
      );

  @override
  Widget build(BuildContext context) => narrow
      ? _button(context)
      : Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: _button(context),
        );

  /// How wide the widest of the answers in words is, less the pixel or two
  /// [wordsWidth] allows over the words: the button is no wider for it.
  double _widest(BuildContext context) => [
    for (final ButtonSegment(:label) in segments)
      if (label case Text(:final data?))
        wordsWidth(context, data, Theme.of(context).textTheme.labelLarge) - 2,
  ].fold(0, max);

  Widget _button(BuildContext context) => SegmentedButton<T>(
    segments: [for (final it in segments) _whole(it, _widest(context))],
    selected: {
      for (final segment in segments)
        if (segment.value == selected) segment.value,
    },
    emptySelectionAllowed: emptyAllowed,
    showSelectedIcon: false,
    style: narrow ? _narrow : _style,
    onSelectionChanged: switch (onChanged) {
      final changed? => (picked) {
        if (picked.isNotEmpty) changed(picked.single);
      },
      null => null,
    },
  );
}
