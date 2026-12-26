import 'dart:math' show max;

import 'package:flutter/material.dart';

import 'app_keys.dart';
import 'list_sizes.dart';
import 'row_actions.dart';
import 'theme.dart';

/// The extent a list gives each row [height] tall at the normal text size.
/// A row grows with larger text, as [ListRow] does, so a list that fixes
/// its rows' extent grows it the same way or the words overflow.
double rowExtent(BuildContext context, double height) =>
    MediaQuery.textScalerOf(context).scale(height);

/// The room for the numbers in front of [count] rows, as wide on each: their
/// digits and the gap to the name.
double ordinalWidth(BuildContext context, int count) =>
    MediaQuery.textScalerOf(
      context,
    ).scale('$count'.length * ordinalDigitWidth) +
    Space.m;

/// Brings row [index] of [count] rows [extent] tall into view: as little as
/// it takes for a neighbour of what is on screen, and a third of the way down
/// for one from further away, so the rows before it show too.
void revealRow(
  ScrollController scroll,
  int index, {
  required int count,
  required double extent,
}) {
  if (!scroll.hasClients) return;
  final position = scroll.position;
  final view = position.viewportDimension;
  final top = index * extent;
  final bottom = top + extent;
  final from = position.pixels;
  if (top >= from && bottom <= from + view) return;
  final near = top > from - view && bottom < from + 2 * view;
  final to = !near
      ? top - view / 3
      : top < from
      ? top
      : bottom - view;
  // Not to the position's own end: a list that has just grown by rows it does
  // not show yet still has the end it had before.
  scroll.jumpTo(to.clamp(0.0, max(0.0, count * extent - view)));
}

/// One row of a list: a fixed height, the whole row a click target, the
/// selected row filled in Selection Grey and lines picked among several
/// tinted. With a [menu], the row ends in its `⋯` button, and a right click
/// or Shift+F10 opens the same menu.
///
/// The `⋯` shows on the row the pointer or the keyboard is on and on the
/// selected one, so a list is its names and not a column of buttons. Its
/// room is kept on every row, so no words move as it comes, and a screen
/// reader finds it on all of them.
///
/// Every list in the app is built from these, so a selected row, a hovered
/// one and a row's actions look and behave the same everywhere.
class ListRow extends StatefulWidget {
  const ListRow({
    super.key,
    required this.child,
    this.selected = false,
    this.picked = false,
    this.onTap,
    this.menu,
    this.menuTooltip = 'Actions',
    this.height = listRowHeight,
    this.padding,
  });

  /// What the row says, usually a [Row]; it takes the width the menu
  /// button leaves.
  final Widget child;

  /// This is the thing open, on the board or in the pane beside the list.
  final bool selected;

  /// Picked with Ctrl or Shift among several, to be moved together.
  final bool picked;

  final VoidCallback? onTap;

  /// The row's actions, usually from `rowAction`; null for a row without
  /// any.
  final List<Widget>? menu;

  /// What the `⋯` button says it opens.
  final String menuTooltip;

  /// The row's fixed height at the normal text size; null for a row inside
  /// a list that sets the extent itself, or one as tall as its words.
  final double? height;

  /// The room around the words; by default a small inset on the left and,
  /// with a menu, a smaller one on the right.
  final EdgeInsetsGeometry? padding;

  @override
  State<ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<ListRow> {
  final _menu = MenuController();
  final _button = GlobalKey();

  /// What brings the `⋯` out, beside the row being the selected one.
  bool _pointed = false;
  final _within = FocusNode(canRequestFocus: false, skipTraversal: true);
  bool _menuOpen = false;

  @override
  void dispose() {
    _within.dispose();
    super.dispose();
  }

  void _set(VoidCallback change) {
    if (mounted) setState(change);
  }

  /// The menu had the focus from inside the row, which is told of it coming
  /// and not of it going with the menu: it looks again once that is gone.
  void _closed() {
    _set(() => _menuOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _set(() {}));
  }

  /// The menu, opened where the pointer is when it has one.
  void _open([Offset? global]) {
    if (widget.menu == null) return;
    final box = _button.currentContext?.findRenderObject();
    if (global == null || box is! RenderBox) {
      _menu.open();
      return;
    }
    _menu.open(position: box.globalToLocal(global));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final menu = widget.menu;
    final padding =
        widget.padding ??
        EdgeInsets.only(
          left: Space.m,
          right: menu == null ? Space.m : Space.xs,
        );
    Widget content = Padding(
      padding: padding,
      child: menu == null
          ? widget.child
          : Row(
              children: [
                Expanded(child: widget.child),
                Opacity(
                  opacity:
                      widget.selected ||
                          _pointed ||
                          _within.hasFocus ||
                          _menuOpen
                      ? 1
                      : 0,
                  alwaysIncludeSemantics: true,
                  child: RowActions(
                    key: _button,
                    controller: _menu,
                    tooltip: widget.menuTooltip,
                    extent: const Size(rowMenuWidth, columnButtonSize),
                    onOpen: () => _set(() => _menuOpen = true),
                    onClose: _closed,
                    children: menu,
                  ),
                ),
              ],
            ),
    );
    // Taller with larger text, so a two-line row never cuts its words.
    if (widget.height case final height?) {
      content = SizedBox(height: rowExtent(context, height), child: content);
    }
    Widget row = Material(
      color: widget.selected
          ? scheme.secondaryContainer
          : widget.picked
          ? selectedTint
          : Colors.transparent,
      child: InkWell(
        onTap: widget.onTap,
        onSecondaryTapUp: menu == null
            ? null
            : (details) => _open(details.globalPosition),
        child: content,
      ),
    );
    if (menu != null) {
      row = CallbackShortcuts(
        bindings: AppKey.focusMenu.bind<VoidCallback>(_open),
        child: Focus(
          focusNode: _within,
          includeSemantics: false,
          onFocusChange: (_) => _set(() {}),
          child: MouseRegion(
            onEnter: (_) => _set(() => _pointed = true),
            onExit: (_) => _set(() => _pointed = false),
            child: row,
          ),
        ),
      );
    }
    return Semantics(selected: widget.selected, child: row);
  }
}

/// The one fact a row says after its name (`2 due`, `98 lines`), in the small
/// muted size at the row's end. It is never cut: the name gives way to it.
class RowFact extends StatelessWidget {
  const RowFact(this.words, {super.key});

  final String words;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Space.s),
    child: Text(words, style: Theme.of(context).textTheme.labelSmall),
  );
}

/// A name that others near it start the same way, cut before its [end],
/// which is what tells it from them: `LTR King's I… 2 - Gawain Jones`.
class CutName extends StatelessWidget {
  const CutName(this.start, this.end, {super.key});

  final String start;
  final String end;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$start$end',
    excludeSemantics: true,
    child: LayoutBuilder(
      builder: (context, room) => Row(
        children: [
          Flexible(
            child: Text(start, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          // A long end leaves the start enough to be known by.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room.maxWidth * _endAtMost),
            child: Text(end, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    ),
  );

  static const _endAtMost = 0.7;
}
