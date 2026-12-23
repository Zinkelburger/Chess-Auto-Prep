import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../chess/pgn/game_tree.dart';
import '../../ui/theme.dart';
import 'move_blocks.dart';

/// The selected move while it is built, which only one near the screen is.
class ShownMove {
  BuildContext? _at;
  BuildContext? get at => _at;

  void on(BuildContext move) => _at = move;

  void off(BuildContext move) {
    if (_at == move) _at = null;
  }

  /// Scrolls the move to the middle of its list.
  void bringUp([Duration duration = const Duration(milliseconds: 100)]) {
    final move = _at;
    if (move == null || !move.mounted) return;
    unawaited(
      Scrollable.ensureVisible(move, alignment: 0.5, duration: duration),
    );
  }
}

/// The selected move of a list short enough to be built whole, which is
/// scrolled to as it is selected.
final class ScrolledMove extends ShownMove {
  @override
  void on(BuildContext move) {
    if (at == move) return;
    super.on(move);
    // After the frame, because it has no position until it is laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) => bringUp());
  }
}

/// The blocks of a game's moves in one scrolling column, building only the
/// ones near the screen.
///
/// The move the [cursor] reaches is brought to the middle. One that is built
/// is scrolled to; one further off has no place yet, because how high the
/// blocks between are is not known without building them all. So the list is
/// put down again around that move's block ([_around]): blocks after it are
/// laid out down from it and blocks before it up from it, and only as many
/// as the screen needs.
class MoveList extends StatefulWidget {
  const MoveList({
    super.key,
    required this.blocks,
    required this.cursor,
    required this.build,
    this.heading,
  });

  final MoveBlocks blocks;
  final ValueListenable<NodePath> cursor;

  /// Scrolls away with the first block.
  final Widget? heading;
  final Widget Function(MoveBlock block, ShownMove shown) build;

  @override
  State<MoveList> createState() => _MoveListState();
}

class _MoveListState extends State<MoveList> {
  final _scroll = ScrollController();
  final _shown = ShownMove();
  final _middle = UniqueKey();

  /// The move whose block the others are laid out around; null for the top.
  /// A move rather than a number, so an edit above it leaves it in place.
  NodePath? _around;

  @override
  void initState() {
    super.initState();
    widget.cursor.addListener(_reveal);
    _reveal();
  }

  @override
  void didUpdateWidget(MoveList old) {
    super.didUpdateWidget(old);
    if (old.cursor == widget.cursor) return;
    old.cursor.removeListener(_reveal);
    widget.cursor.addListener(_reveal);
  }

  @override
  void dispose() {
    widget.cursor.removeListener(_reveal);
    _scroll.dispose();
    super.dispose();
  }

  /// After the frame, because a move has no place until it is laid out. One
  /// is asked for: a move that is not built has nothing to redraw.
  void _reveal() => WidgetsBinding.instance
    ..addPostFrameCallback((_) => _revealNow())
    ..ensureVisualUpdate();

  void _revealNow() {
    final move = widget.cursor.value;
    if (!mounted || widget.blocks.blockOf(move) == null) return;
    if (_shown.at != null) return _shown.bringUp();
    setState(() => _around = move);
    _scroll.jumpTo(-_scroll.position.viewportDimension / 2);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _shown.bringUp(Duration.zero),
    );
  }

  /// The items are the heading, when there is one, and the blocks.
  int get _before => widget.heading == null ? 0 : 1;

  /// The item the others are laid out around: the one showing [_around], or
  /// the nearest move before it that an edit left.
  int get _middleItem {
    for (var at = _around; at != null && !at.isRoot; at = at.parent) {
      if (widget.blocks.blockOf(at) case final block?) return block + _before;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final middle = _middleItem;
    final count = widget.blocks.length + _before;
    return CustomScrollView(
      controller: _scroll,
      center: _middle,
      slivers: [
        SliverList.builder(
          itemCount: middle,
          itemBuilder: (context, up) => _item(middle - 1 - up),
        ),
        SliverList.builder(
          key: _middle,
          itemCount: count - middle,
          itemBuilder: (context, down) => _item(middle + down),
        ),
      ],
    );
  }

  /// The room over the first item and under the last; none between them.
  double _above(int item) => item == 0 ? Space.s : 0;
  double _below(int item) =>
      item == widget.blocks.length + _before - 1 ? Space.l : 0;

  Widget _item(int item) => Padding(
    padding: EdgeInsets.only(
      left: readingCardInset,
      right: readingCardInset,
      top: _above(item),
      bottom: _below(item),
    ),
    child: item < _before
        ? widget.heading
        : Align(
            alignment: AlignmentDirectional.topStart,
            heightFactor: 1,
            child: _framed(item - _before),
          ),
  );

  /// The block at [index] beside the rule of every variation it is in, each
  /// set apart from what is around it where it begins and ends.
  Widget _framed(int index) {
    final blocks = widget.blocks;
    final block = blocks[index];
    var child = widget.build(block, _shown);
    for (var inner = 0; inner < block.depth; inner++) {
      child = Container(
        margin: EdgeInsets.only(
          top: inner < blocks.opensAt(index) ? Space.xs : 0,
          bottom: inner < blocks.closesAt(index) ? Space.xs : 0,
        ),
        padding: const EdgeInsets.only(left: variationIndent),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: Theme.of(context).colorScheme.outline),
          ),
        ),
        child: child,
      );
    }
    return child;
  }
}
