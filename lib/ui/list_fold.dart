import 'package:flutter/material.dart';

import 'app_icons.dart';
import 'list_sizes.dart';
import 'theme.dart';
import 'tool_button.dart';

/// Lets the top line of a list column end in the `«` that hides the column:
/// put over the column by whoever can hide it, and read by the line, so that
/// no list passes it on.
class ListFold extends InheritedWidget {
  const ListFold({super.key, required this.hide, required super.child});

  /// Hides the column; null under a line that has the button already.
  final VoidCallback? hide;

  static VoidCallback? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ListFold>()?.hide;

  /// What the button takes of the line, for one that measures its words.
  static double widthOf(BuildContext context) =>
      _of(context) == null ? 0 : listFoldWidth;

  @override
  bool updateShouldNotify(ListFold old) => hide != old.hide;
}

/// The `«` at the far end of a list column's top line; nothing where there is
/// no column to hide.
class ListFoldButton extends StatelessWidget {
  const ListFoldButton({super.key});

  @override
  Widget build(BuildContext context) => switch (ListFold._of(context)) {
    final hide? => ToolButton(
      icon: AppIcons.hideList,
      tooltip: 'Hide the list',
      onPressed: hide,
      extent: const Size(listFoldWidth, columnButtonSize),
    ),
    null => const SizedBox.shrink(),
  };
}

/// What stands at the window's left edge in place of a hidden list column: a
/// slim rail, all of it the way to bring the column back, with the `»` where
/// the column has its `«`.
class ListRail extends StatelessWidget {
  const ListRail({super.key, required this.onShow});

  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) => Container(
    width: listRailWidth,
    decoration: BoxDecoration(
      border: Border(
        right: BorderSide(color: Theme.of(context).colorScheme.outline),
      ),
    ),
    child: Tooltip(
      message: 'Show the list',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onShow,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: columnLineHeight,
              child: Icon(
                AppIcons.showList,
                size: IconSize.action,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
