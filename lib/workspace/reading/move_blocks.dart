import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';

/// A game's moves cut into the pieces the move list shows one under another:
/// rows of moves, and the comments between them. Each piece knows how deep in
/// variations it is, so the list can build only the ones on screen: a book
/// chapter of ten thousand lines is some thirty thousand of them.
sealed class MoveBlock {
  const MoveBlock({required this.depth});

  /// How many variations this is inside of; 0 on the main line.
  final int depth;
}

/// Moves that follow one another with nothing between them.
final class MoveRow extends MoveBlock {
  const MoveRow({
    required super.depth,
    required this.first,
    required this.moves,
    required this.main,
  });

  /// Where the first of [moves] is; each other is the main continuation of
  /// the one before it.
  final NodePath first;
  final List<MoveNode> moves;

  /// On the game's main line, not in a variation.
  final bool main;

  NodePath pathOf(int move) => _pathIn(first, move);
}

/// A comment on the move at [on], or on the position before the game's first
/// move at the root. One the file wrote before the first move of a variation
/// is on the position that variation leaves from.
final class CommentBlock extends MoveBlock {
  const CommentBlock({
    required super.depth,
    required this.comment,
    required this.on,
  });

  final String comment;
  final NodePath on;
}

/// The blocks of one tree in reading order.
final class MoveBlocks {
  /// A comment is a paragraph of its own, so the moves before it close their
  /// row and the ones after it start another. The siblings of a main move are
  /// its variations and interrupt the line, each a line of its own; the
  /// siblings of a variation's first move are not repeated.
  MoveBlocks(GameTree tree) {
    if (_shows(tree.rootComment)) {
      _add(
        CommentBlock(
          depth: 0,
          comment: tree.rootComment!,
          on: const NodePath.root(),
        ),
      );
    }
    if (tree.children.isNotEmpty) {
      _line(const NodePath.root(), tree.children, branch: 0, depth: 0);
    }
  }

  final _blocks = <MoveBlock>[];
  final _opens = <int>[];
  final _closes = <int>[];

  /// Which of the blocks are rows of moves.
  final _rows = <int>[];

  /// Variations begun that have no block yet.
  int _opening = 0;

  int get length => _blocks.length;
  MoveBlock operator [](int index) => _blocks[index];

  /// How many variations begin with the block at [index], and how many end
  /// with it: a variation is framed, so its first and last block are drawn
  /// apart from the ones between.
  int opensAt(int index) => _opens[index];
  int closesAt(int index) => _closes[index];

  /// The block showing the move at [path], or null when none does.
  int? blockOf(NodePath path) {
    if (path.isRoot || _rows.isEmpty) return null;
    // The last row that starts at the move or before it.
    var low = 0, high = _rows.length;
    while (high - low > 1) {
      final middle = (low + high) ~/ 2;
      final row = _blocks[_rows[middle]] as MoveRow;
      if (compareReading(row.first, path) <= 0) {
        low = middle;
      } else {
        high = middle;
      }
    }
    final row = _blocks[_rows[low]] as MoveRow;
    final into = path.indexes.length - row.first.indexes.length;
    final shows =
        into >= 0 && into < row.moves.length && row.pathOf(into) == path;
    return shows ? _rows[low] : null;
  }

  void _add(MoveBlock block) {
    if (block is MoveRow) _rows.add(_blocks.length);
    _blocks.add(block);
    _opens.add(_opening);
    _closes.add(0);
    _opening = 0;
  }

  /// The line that starts at `siblings[branch]` under [parent] and follows
  /// main continuations to the end.
  void _line(
    NodePath parent,
    List<MoveNode> siblings, {
    required int branch,
    required int depth,
  }) {
    var first = parent.child(branch);
    var row = <MoveNode>[];
    NodePath last() => _pathIn(first, row.length - 1);
    void breakRow() {
      if (row.isEmpty) return;
      _add(
        MoveRow(
          depth: depth,
          first: first,
          moves: row,
          main: depth == 0 && branch == 0,
        ),
      );
      first = _pathIn(first, row.length);
      row = [];
    }

    void comment(String? comment, NodePath on) {
      if (!_shows(comment)) return;
      breakRow();
      _add(CommentBlock(depth: depth, comment: comment!, on: on));
    }

    var at = (siblings: siblings, branch: branch);
    while (true) {
      final node = at.siblings[at.branch];
      // A note the file wrote before the move introduces it, so it is read
      // before it too.
      comment(node.startingComment, row.isEmpty ? first.parent : last());
      row.add(node);
      final path = _shows(node.comment) || at.siblings.length > 1
          ? last()
          : null;
      comment(node.comment, path ?? first);
      if (at.branch == 0 && at.siblings.length > 1) {
        breakRow();
        for (var other = 1; other < at.siblings.length; other++) {
          _opening++;
          _line(path!.parent, at.siblings, branch: other, depth: depth + 1);
          _closes[_closes.length - 1]++;
        }
      }
      if (node.children.isEmpty) break;
      at = (siblings: node.children, branch: 0);
    }
    breakRow();
  }
}

bool _shows(String? comment) =>
    comment != null && displayComment(comment).isNotEmpty;

/// The move [moves] main continuations after the one at [first].
NodePath _pathIn(NodePath first, int moves) => moves == 0
    ? first
    : NodePath.of([...first.indexes, for (var i = 0; i < moves; i++) 0]);

/// Which of the moves at [a] and [b] the list shows first; 0 for the same.
///
/// A main move is read, then its variations with everything in them, then
/// what follows it: `1. e4 (1. d4 d5) 1... e5` shows `0`, `1`, `1/0`, `0/0`.
int compareReading(NodePath a, NodePath b) {
  final (left, right) = (a.indexes, b.indexes);
  for (var i = 0; i < left.length && i < right.length; i++) {
    if (left[i] == right[i]) continue;
    if (left[i] == 0) return left.length == i + 1 ? -1 : 1;
    if (right[i] == 0) return right.length == i + 1 ? 1 : -1;
    return left[i] - right[i];
  }
  return left.length - right.length;
}
