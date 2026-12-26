import 'package:flutter/material.dart';

import 'list_sizes.dart';
import 'longest_fit.dart';
import 'search_field.dart';
import 'theme.dart';
import 'tool_button.dart';

/// The line under a list column's name: what the list comes to (`2 lines
/// due`, `827 games`), and at its end the one thing to do with all of it.
///
/// Its height never changes, so a filter turned on or a count that comes
/// late moves no row under it.
class SummaryLine extends StatelessWidget {
  const SummaryLine({
    super.key,
    required this.summary,
    this.action,
    this.height = columnLineHeight,
  });

  final Widget summary;
  final Widget? action;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.m),
      child: Row(
        children: [
          Expanded(child: summary),
          if (action != null) const SizedBox(width: Space.s),
          ?action,
        ],
      ),
    ),
  );
}

/// How wide [words] are at the text size in use, for a line that says less
/// where it has less room.
double wordsWidth(BuildContext context, String words, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: words, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width.ceilToDouble() + 1;
}

/// The last line before a list's rows: the search, then what else narrows
/// the list, then its `+`.
class SearchLine extends StatelessWidget {
  const SearchLine({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.actions = const [],
  });

  final TextEditingController controller;

  /// See [SearchField.hint].
  final String hint;
  final ValueChanged<String> onChanged;

  /// [ColumnButton]s: the filter, the `+`, then a `⋯` if there is one.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      Space.m,
      Space.xs,
      actions.isEmpty ? Space.m : Space.xs,
      Space.s,
    ),
    child: Row(
      children: [
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: columnSearchHeight),
            child: SearchField(
              controller: controller,
              hint: hint,
              onChanged: onChanged,
            ),
          ),
        ),
        if (actions.isNotEmpty) const SizedBox(width: Space.xs),
        ...actions,
      ],
    ),
  );
}

/// A tool button in a [SearchLine].
class ColumnButton extends StatelessWidget {
  const ColumnButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// See [ToolButton.selected].
  final bool? selected;

  @override
  Widget build(BuildContext context) => ToolButton(
    icon: icon,
    tooltip: tooltip,
    onPressed: onPressed,
    selected: selected,
    extent: const Size.square(columnButtonSize),
  );
}

/// The one thing to do with all of a list, at the end of the line that names
/// it: small, for the names are what the column is for. Left out, not shown
/// off, where there is nothing to do. With [short], that is what it says where
/// the whole [label] has no room.
class ColumnAction extends StatelessWidget {
  const ColumnAction({
    super.key,
    required this.label,
    this.short,
    required this.tooltip,
    required this.onPressed,
  });

  final String label;
  final String? short;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Space.xs),
    child: Tooltip(
      message: tooltip,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          textStyle: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          padding: const EdgeInsets.symmetric(horizontal: columnActionInset),
          minimumSize: const Size(0, Space.xl),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
        ),
        child: LongestFit(choices: [label, ?short], style: null),
      ),
    ),
  );
}

/// The foot of a list column: the way to the deleted things while there is no
/// list, or while one of them waits for the player.
class ColumnFoot extends StatelessWidget {
  const ColumnFoot({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: IconSize.action),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: Space.m),
          ),
        ),
      ),
    ),
  );
}
