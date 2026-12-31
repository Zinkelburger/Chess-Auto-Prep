import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'app_keys.dart';
import 'app_menu.dart';
import 'list_sizes.dart';
import 'menu_entry.dart';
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

/// The hairline that ends a row of a list, drawn over the row's last pixel so
/// that it takes no room.
class RowLine extends StatelessWidget {
  const RowLine({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: child,
  );
}

/// One row of a list: a fixed height, the whole row a click target, the
/// selected row filled in Selection Grey and lines picked among several
/// tinted, a hairline between it and the next. A right click, Shift+F10 or the
/// Menu key opens its [menu], if it has one, and nothing on the row says so:
/// what is in it is in the top bar too, for the thing that is open.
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
    this.onDoubleTap,
    this.menu,
    this.menuTooltip = 'Actions',
    this.height = listRowHeight,
    this.padding = const EdgeInsets.symmetric(horizontal: Space.m),
    this.line = true,
  });

  /// What the row says, usually a [Row], as wide as the row.
  final Widget child;

  /// This is the thing open, on the board or in the pane beside the list.
  final bool selected;

  /// Picked with Ctrl or Shift among several, to be moved together.
  final bool picked;

  final VoidCallback? onTap;

  /// Runs on a second click close after the first, which still did [onTap] at
  /// once: a click never waits to see whether another follows.
  final VoidCallback? onDoubleTap;

  /// The row's actions, usually from `rowAction` or `menuEntries`; null for a
  /// row without any.
  final List<Widget>? menu;

  /// What a screen reader calls the way to the menu.
  final String menuTooltip;

  /// The row's fixed height at the normal text size; null for a row inside
  /// a list that sets the extent itself, or one as tall as its words.
  final double? height;

  /// The room around the words.
  final EdgeInsetsGeometry padding;

  /// Whether a hairline ends it: not where rows stand in columns.
  final bool line;

  @override
  State<ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<ListRow> {
  final _menu = MenuController();

  /// Whether a second click now would make a double one: until a moment after
  /// what the first did is on screen, so that a slow frame loses none.
  bool _once = false;
  Timer? _clicked;

  @override
  void dispose() {
    _clicked?.cancel();
    super.dispose();
  }

  void _tap() {
    final keys = HardwareKeyboard.instance;
    final twice = widget.onDoubleTap;
    // With Ctrl or Shift held every click picks.
    if (twice == null ||
        keys.isShiftPressed ||
        keys.isControlPressed ||
        keys.isMetaPressed) {
      return widget.onTap?.call();
    }
    _clicked?.cancel();
    if (_once) {
      _once = false;
      return twice();
    }
    _once = true;
    widget.onTap?.call();
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted && _once) {
          _clicked = Timer(kDoubleTapTimeout, () => _once = false);
        }
      })
      ..ensureVisualUpdate();
  }

  /// The menu, opened where the pointer is when it has one, else under the
  /// row.
  void _open([Offset? global]) {
    if (widget.menu == null) return;
    final box = context.findRenderObject();
    _menu.open(
      position: global != null && box is RenderBox
          ? box.globalToLocal(global)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final menu = widget.menu;
    Widget content = Padding(
      padding: widget.padding,
      // A row of a fixed height stands its words in the middle of it.
      child: widget.height == null
          ? widget.child
          : Row(children: [Expanded(child: widget.child)]),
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
        onTap: widget.onTap == null ? null : _tap,
        onSecondaryTapUp: menu == null
            ? null
            : (details) => _open(details.globalPosition),
        child: content,
      ),
    );
    if (menu != null) {
      final button = row;
      row = CallbackShortcuts(
        bindings: AppKey.focusMenu.bind<VoidCallback>(_open),
        child: AppMenu(
          controller: _menu,
          children: alignMenu(menu),
          builder: (_, _, _) => button,
        ),
      );
    }
    return Semantics(
      selected: widget.selected,
      customSemanticsActions: menu == null
          ? null
          : {CustomSemanticsAction(label: widget.menuTooltip): _open},
      child: widget.line ? RowLine(child: row) : row,
    );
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
