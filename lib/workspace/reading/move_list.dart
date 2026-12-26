import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../chess/pgn/game_tree.dart';
import '../../ui/theme.dart';
import 'line_folds.dart' show linesTo;
import 'line_frame.dart';
import 'move_blocks.dart';
import 'move_mark.dart';

/// Where a page of moves holds still: a move the cursor reaches between
/// these heights of the pane stays put; one outside them is brought to
/// [_broughtTo], with what follows it below.
const _stillFrom = 0.08;
const _stillTo = 0.7;
const _broughtTo = 0.25;

/// How long the page takes to turn.
const _turn = Duration(milliseconds: 100);

/// How much of the page the indents of nested variations may take: enough
/// that a line eleven deep in a course has a rule of its own and room for its
/// words. Deeper ones keep the last indent.
const _variationsShare = 0.4;

/// The room between the edge of a pane of moves [width] wide and its words:
/// half of the card's in a pane so narrow that a third of it would be margin.
double readingInsetIn(double width) => width < 360 ? Space.m : readingCardInset;

/// The selected move while it is built, which only one near the screen is.
class ShownMove {
  BuildContext? _at;
  BuildContext? get at => _at;

  void on(BuildContext move) => _at = move;

  void off(BuildContext move) {
    if (_at == move) _at = null;
  }

  /// The move the reader clicked: it is under the pointer, so the page stays
  /// as it is when the cursor gets there.
  NodePath? clicked;

  /// Scrolls the page when the move is not where it is comfortably read,
  /// bringing it to a quarter of the way down with what follows it below.
  /// Between those heights the page holds still as the cursor walks it.
  void bringUp({Duration duration = _turn, bool clicked = false}) {
    final move = _at;
    if (move == null || !move.mounted || _isWellPlaced(move, clicked)) return;
    unawaited(
      Scrollable.ensureVisible(move, alignment: _broughtTo, duration: duration),
    );
  }

  static bool _isWellPlaced(BuildContext move, bool clicked) {
    final box = move.findRenderObject()! as RenderBox;
    final page = Scrollable.of(move).context.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero, ancestor: page).dy;
    final height = page.size.height;
    return clicked
        ? top >= 0 && top + box.size.height <= height
        : top >= height * _stillFrom &&
              top + box.size.height <= height * _stillTo;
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
/// The page follows the [cursor], turning only when it leaves the part of the
/// page a move is comfortably read in ([ShownMove.bringUp]). A move that is
/// built is scrolled to; one further off has no place yet, because how high
/// the blocks between are is not known without building them all. So the list
/// is put down again around that move's block ([_around]): blocks after it
/// are laid out down from it and blocks before it up from it, and only as
/// many as the screen needs. Folding a line does the same around the first
/// move on screen that stays, so the page does not move under the reader.
class MoveList extends StatefulWidget {
  const MoveList({
    super.key,
    required this.blocks,
    required this.cursor,
    required this.build,
    this.heading,
    this.onFold,
  });

  final MoveBlocks blocks;
  final ValueListenable<NodePath> cursor;

  /// Scrolls away with the first block.
  final Widget? heading;
  final Widget Function(MoveBlock block, ShownMove shown) build;

  /// Folds away the variation with this first move; null where lines do not
  /// fold.
  final ValueChanged<NodePath>? onFold;

  @override
  State<MoveList> createState() => _MoveListState();
}

class _MoveListState extends State<MoveList> {
  final _scroll = ScrollController();
  final _shown = ShownMove();
  final _middle = UniqueKey();

  /// The variation whose rule the pointer is on.
  final _pointed = ValueNotifier<NodePath?>(null);

  /// The variation the pointer is anywhere in, and the one the cursor is in,
  /// by their first moves; null on the main line.
  final _over = ValueNotifier<NodePath?>(null);
  late final _reading = ValueNotifier(_lineOf(widget.cursor.value));

  static NodePath? _lineOf(NodePath move) => linesTo(move).lastOrNull;

  /// Where the built blocks are, by their number.
  final _built = <int, BuildContext>{};

  /// The block the others are laid out around; null for the top.
  MoveBlock? _around;

  /// How often [_around] was chosen. Each time the slivers start afresh: one
  /// that went on would take the blocks it has built, numbered anew, to be
  /// as far down as the ones before them were.
  int _layout = 0;

  void _layOutAround(MoveBlock? block) {
    _around = block;
    _layout++;
  }

  /// The move in [_around] that the page is held by until it is laid out.
  NodePath? _held;

  /// Whether the cursor's move was in sight when the page last came to rest:
  /// a reader who scrolled away from it is left where they are.
  bool _inSight = true;

  /// The size the page was last laid out in.
  Size? _size;

  @override
  void initState() {
    super.initState();
    widget.cursor.addListener(_reveal);
    if (!widget.cursor.value.isRoot) _reveal();
  }

  @override
  void didUpdateWidget(MoveList old) {
    super.didUpdateWidget(old);
    if (old.blocks != widget.blocks &&
        identical(old.blocks.tree, widget.blocks.tree)) {
      _holdPage(old.blocks);
    }
    if (old.cursor == widget.cursor) return;
    old.cursor.removeListener(_reveal);
    widget.cursor.addListener(_reveal);
  }

  @override
  void dispose() {
    widget.cursor.removeListener(_reveal);
    _scroll.dispose();
    _pointed.dispose();
    _over.dispose();
    _reading.dispose();
    super.dispose();
  }

  /// After the frame, because a move has no place until it is laid out. One
  /// is asked for: a move that is not built has nothing to redraw.
  void _reveal() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _revealNow())
      ..ensureVisualUpdate();
  }

  void _revealNow({Duration? over}) {
    if (!mounted) return;
    _inSight = true;
    final move = widget.cursor.value;
    _reading.value = _lineOf(move);
    final clicked = _shown.clicked == move;
    _shown.clicked = null;
    if (move.isRoot) return _toTop();
    final block = widget.blocks.blockOf(move);
    if (block == null) return;
    if (_shown.at != null) {
      return _shown.bringUp(clicked: clicked, duration: over ?? _turn);
    }
    setState(() => _layOutAround(widget.blocks[block]));
    _scroll.jumpTo(-_scroll.position.viewportDimension * _broughtTo);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shown.bringUp(duration: Duration.zero);
      // The jump came to rest before the move was there to be seen.
      _inSight = true;
    });
  }

  /// A pane made lower or narrower keeps the cursor's move in sight: the edit
  /// strip opening under it, a tool beside or below it, the window.
  void _sizedTo(Size size) {
    if (size == _size) return;
    final first = _size == null;
    _size = size;
    if (first || !_inSight || widget.cursor.value.isRoot) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.cursor.value.isRoot || _seesCursor()) return;
      _revealNow(over: Duration.zero);
    });
  }

  void _cameToRest() {
    if (mounted) _inSight = widget.cursor.value.isRoot || _seesCursor();
  }

  bool _seesCursor() {
    final move = _shown.at;
    return move != null && move.mounted && ShownMove._isWellPlaced(move, true);
  }

  void _toTop() {
    if (_around != null) setState(() => _layOutAround(null));
    _scroll.jumpTo(0);
  }

  /// Keeps the page where it is as lines of [old] fold or open: the first
  /// move or note on screen that is still there keeps its height, a line's
  /// first move as the name it folds to. It is the move and not its row that
  /// is held: the rows on either side of a folded line become one. When all
  /// of the screen folds away, the name of the line is at the top.
  void _holdPage(MoveBlocks old) {
    if (!_scroll.hasClients) return;
    final page = context.findRenderObject()! as RenderBox;
    NodePath? first;
    for (final place in _built.keys.toList()..sort()) {
      final box = _built[place]!.findRenderObject()! as RenderBox;
      final top = box.localToGlobal(Offset.zero, ancestor: page).dy;
      // The last of a block in sight may be the room under its words.
      if (top + box.size.height <= Space.s || top >= page.size.height) continue;
      final block = old[place];
      first ??= block.line;
      if (block is CommentBlock && widget.blocks.placeOf(block) != null) {
        _layOutAround(block);
        return _scroll.position.correctPixels(-top);
      }
      for (final mark in marksIn(box)) {
        final at = mark.middleIn(page);
        if (at >= 0 && at < page.size.height && _hold(mark.move, at)) return;
      }
    }
    if (first == null) return;
    for (final line in linesTo(first)) {
      if (widget.blocks.blockOf(line) == null && _hold(line, Space.xl)) return;
    }
  }

  /// Puts the middle of the move at [move] as far down the pane as [at].
  /// False when no block writes it.
  bool _hold(NodePath move, double at) {
    final block = widget.blocks.blockNaming(move);
    if (block == null) return false;
    _layOutAround(widget.blocks[block]);
    _held = move;
    _scroll.position.correctPixels(-at);
    return true;
  }

  /// How far into its block the held move is, once the block is laid out: it
  /// is the block that was put where the move goes.
  double? _heldInto() {
    final held = _held;
    if (held == null) return null;
    _held = null;
    final block = _built[_middleItem - _before]?.findRenderObject();
    if (block is! RenderBox) return null;
    for (final mark in marksIn(block)) {
      if (mark.move == held) return mark.middleIn(block);
    }
    return null;
  }

  /// The rule clicked goes from under the pointer.
  void _fold(NodePath line) {
    _point(null);
    widget.onFold!(line);
  }

  void _point(NodePath? line) {
    if (mounted) _pointed.value = line;
  }

  /// The items are the heading, when there is one, and the blocks.
  int get _before => widget.heading == null ? 0 : 1;

  /// The item the others are laid out around: [_around], or the nearest
  /// move before it that an edit left.
  int get _middleItem {
    final around = _around;
    if (around == null) return 0;
    if (widget.blocks.placeOf(around) case final place?) return place + _before;
    var at = switch (around) {
      MoveRow(:final first) => first,
      CommentBlock(:final on) => on,
    };
    for (; !at.isRoot; at = at.parent) {
      if (widget.blocks.blockOf(at) case final block?) return block + _before;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      _sizedTo(room.biggest);
      return NotificationListener<ScrollEndNotification>(
        // After the frame: where the page came to rest is not laid out yet.
        onNotification: (_) {
          WidgetsBinding.instance
            ..addPostFrameCallback((_) => _cameToRest())
            ..ensureVisualUpdate();
          return false;
        },
        child: _page(_PageRoom(room.maxWidth)),
      );
    },
  );

  Widget _page(_PageRoom room) {
    final middle = _middleItem;
    final count = widget.blocks.length + _before;
    return CustomScrollView(
      controller: _scroll,
      center: _middle,
      slivers: [
        SliverList.builder(
          key: ValueKey(_layout),
          itemCount: middle,
          itemBuilder: (context, up) => _item(middle - 1 - up, room),
        ),
        HeldSliver(
          key: _middle,
          correction: _heldInto,
          child: SliverList.builder(
            key: ValueKey(_layout),
            itemCount: count - middle,
            itemBuilder: (context, down) => _item(middle + down, room),
          ),
        ),
      ],
    );
  }

  /// The room over the first item and under the last; none between them.
  double _above(int item) => item == 0 ? Space.s : 0;
  double _below(int item) =>
      item == widget.blocks.length + _before - 1 ? Space.l : 0;

  Widget _item(int item, _PageRoom room) => _Built(
    places: _built,
    place: item - _before,
    child: Padding(
      padding: EdgeInsets.only(
        // A move's own room is in the margin, so its words and the prose
        // around it start at the same edge.
        left: item < _before ? room.inset : room.inset - Space.xs,
        right: room.inset,
        top: _above(item),
        bottom: _below(item),
      ),
      child: item < _before
          ? widget.heading
          : Align(
              alignment: AlignmentDirectional.topStart,
              heightFactor: 1,
              child: _framed(item - _before, room.rules),
            ),
    ),
  );

  /// The block at [index] beside the rule of every variation it is in, but
  /// for the outermost of more than [rules].
  Widget _framed(int index, int rules) {
    final blocks = widget.blocks;
    final block = blocks[index];
    final lines = linesTo(block.line).toList();
    var child = widget.build(block, _shown);
    for (var inner = 0; inner < min(rules, lines.length); inner++) {
      final depth = lines.length - 1 - inner;
      final line = lines[depth];
      child = LineFrame(
        line: line,
        indent: _indentAt(depth),
        begins: inner < blocks.opensAt(index),
        ends: inner < blocks.closesAt(index),
        pointed: _pointed,
        over: _over,
        reading: _reading,
        onPoint: _point,
        onFold: widget.onFold == null ? null : _fold,
        child: child,
      );
    }
    if (lines.isEmpty || widget.onFold == null) return child;
    return MouseRegion(
      opaque: false,
      onEnter: (_) => _pass(lines.last),
      onExit: (_) => _pass(null),
      child: child,
    );
  }

  void _pass(NodePath? line) {
    if (mounted) _over.value = line;
  }
}

/// How far the variation [depth] others deep sits in from the one around it.
double _indentAt(int depth) =>
    depth < variationsWide ? variationIndent : deepVariationIndent;

/// How a page of moves [width] wide is set: one column no wider than prose is
/// read at, in the middle of a wide card, with room for its margins and for
/// the rules of the variations in it.
final class _PageRoom {
  _PageRoom(double width) : inset = _insetIn(width) {
    final room = (width - 2 * inset) * _variationsShare;
    var deep = 0;
    for (var used = 0.0; used + _indentAt(deep) <= room; deep++) {
      used += _indentAt(deep);
    }
    rules = max(2, deep);
  }

  final double inset;

  /// How many variations deep the rules go.
  late final int rules;

  static double _insetIn(double width) =>
      max(readingInsetIn(width), (width - proseMaxWidth) / 2);
}

/// Tells [places] where the block numbered [place] is while it is built.
class _Built extends StatefulWidget {
  const _Built({
    required this.places,
    required this.place,
    required this.child,
  });

  final Map<int, BuildContext> places;

  /// Negative for the heading, which is no block.
  final int place;
  final Widget child;

  @override
  State<_Built> createState() => _BuiltState();
}

class _BuiltState extends State<_Built> {
  @override
  void initState() {
    super.initState();
    _tell(widget.place);
  }

  @override
  void didUpdateWidget(_Built old) {
    super.didUpdateWidget(old);
    if (old.place == widget.place) return;
    _forget(old.place);
    _tell(widget.place);
  }

  @override
  void dispose() {
    _forget(widget.place);
    super.dispose();
  }

  void _tell(int place) {
    if (place >= 0) widget.places[place] = context;
  }

  void _forget(int place) {
    if (widget.places[place] == context) widget.places.remove(place);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
