import '../../chess/pgn/comment_layout.dart' show runsOn;
import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';

/// A game's moves cut into the pieces the move list shows one under another:
/// rows of moves, and the comments between them. Each piece knows how deep in
/// variations it is, so the list can build only the ones on screen: a book
/// chapter of ten thousand lines is some thirty thousand of them.
sealed class MoveBlock {
  const MoveBlock({required this.line});

  /// The first move of the innermost variation this is in; the root on the
  /// main line.
  final NodePath line;

  /// How many variations this is inside of; 0 on the main line.
  int get depth => line.indexes.where((branch) => branch != 0).length;
}

/// Something that stands among the moves of a row without breaking it.
sealed class Aside {
  const Aside();
}

/// A short note in a side line, read on in the same lines as its moves.
final class NoteAside extends Aside {
  const NoteAside(this.comment, this.on);

  final String comment;

  /// As in [CommentBlock.on].
  final NodePath on;
}

/// A folded variation, named by its first move beside the move it replaces.
final class FoldAside extends Aside {
  const FoldAside(this.line, this.move);

  final NodePath line;
  final MoveNode move;
}

/// Moves that follow one another, with what stands among them.
final class MoveRow extends MoveBlock {
  const MoveRow({
    required super.line,
    required this.first,
    required this.moves,
    required this.asides,
  });

  /// Where the first of [moves] is; each other is the main continuation of
  /// the one before it.
  final NodePath first;
  final List<MoveNode> moves;

  /// What stands after each of [moves], by its number in the row; what the
  /// file wrote before the first is at -1.
  final Map<int, List<Aside>> asides;

  /// On the game's main line, not in a variation.
  bool get main => line.isRoot;

  NodePath pathOf(int move) => _pathIn(first, move);
}

/// A comment on the move at [on], or on the position before the game's first
/// move at the root. One the file wrote before the first move of a variation
/// is on the position that variation leaves from.
final class CommentBlock extends MoveBlock {
  const CommentBlock({
    required super.line,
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
  ///
  /// In a variation a short note runs on with the moves instead. One that is
  /// [folded] is only named, beside the move it replaces, and the line goes
  /// on.
  MoveBlocks(this.tree, {bool Function(NodePath line)? folded})
    : _folded = folded ?? _open {
    if (_shows(tree.rootComment)) {
      _add(
        CommentBlock(
          line: const NodePath.root(),
          comment: tree.rootComment!,
          on: const NodePath.root(),
        ),
      );
    }
    if (tree.children.isNotEmpty) {
      _line(const NodePath.root(), tree.children, branch: 0);
    }
  }

  /// The tree these are the blocks of.
  final GameTree tree;

  static bool _open(NodePath line) => false;
  final bool Function(NodePath line) _folded;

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

  /// The block that writes the move at [path], or that names the folded line
  /// it begins; null when none does.
  int? blockNaming(NodePath path) {
    if (blockOf(path) case final shown?) return shown;
    if (path.isRoot) return null;
    final beside = blockOf(path.parent.mainChild);
    if (beside == null) return null;
    final row = _blocks[beside] as MoveRow;
    final named = row.asides.values.any(
      (asides) =>
          asides.any((aside) => aside is FoldAside && aside.line == path),
    );
    return named ? beside : null;
  }

  /// Where [block], of an earlier reading of the same game, is now: the block
  /// that shows its first move, or the same note. Null when it is gone.
  int? placeOf(MoveBlock block) {
    if (block is MoveRow) return blockOf(block.first);
    final CommentBlock(:on, :comment) = block as CommentBlock;
    final row = blockOf(on);
    for (final place in [if (row == null) 0 else row, (row ?? -1) + 1]) {
      if (place >= length) continue;
      if (_blocks[place] case CommentBlock(
        on: final there,
        comment: final same,
      ) when there == on && same == comment) {
        return place;
      }
    }
    return null;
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
  void _line(NodePath parent, List<MoveNode> siblings, {required int branch}) {
    final start = parent.child(branch);
    final row = _OpenRow(
      line: branch == 0 ? const NodePath.root() : start,
      first: start,
    );
    void comment(String? comment, NodePath on) {
      if (!_shows(comment)) return;
      if (branch != 0 && runsOn(comment!)) {
        row.aside(NoteAside(comment, on));
        return;
      }
      _closeRow(row);
      _add(CommentBlock(line: row.line, comment: comment!, on: on));
    }

    var at = (siblings: siblings, branch: branch);
    while (true) {
      final node = at.siblings[at.branch];
      // A note the file wrote before the move introduces it, so it is read
      // before it too.
      if (node.startingComment != null) {
        comment(
          node.startingComment,
          row.moves.isEmpty ? row.first.parent : row.last,
        );
      }
      row.moves.add(node);
      final forks = at.branch == 0 && at.siblings.length > 1;
      final path = forks || _shows(node.comment) ? row.last : row.first;
      final open = forks ? _nameFolded(row, path, at.siblings) : const <int>[];
      comment(node.comment, path);
      if (open.isNotEmpty) _closeRow(row);
      for (final other in open) {
        _opening++;
        _line(path.parent, at.siblings, branch: other);
        _closes[_closes.length - 1]++;
      }
      if (node.children.isEmpty) break;
      at = (siblings: node.children, branch: 0);
    }
    _closeRow(row);
  }

  /// Names the folded variations of the move at [path], and answers which of
  /// its [siblings] are open.
  List<int> _nameFolded(_OpenRow row, NodePath path, List<MoveNode> siblings) {
    final open = <int>[];
    for (var other = 1; other < siblings.length; other++) {
      final line = path.parent.child(other);
      if (_folded(line)) {
        row.aside(FoldAside(line, siblings[other]));
      } else {
        open.add(other);
      }
    }
    return open;
  }

  void _closeRow(_OpenRow row) {
    if (row.moves.isEmpty) return;
    _add(
      MoveRow(
        line: row.line,
        first: row.first,
        moves: row.moves,
        asides: row.asides,
      ),
    );
    row.startAgain();
  }
}

/// The row of a line still taking moves.
final class _OpenRow {
  _OpenRow({required this.line, required this.first});

  final NodePath line;
  NodePath first;
  var moves = <MoveNode>[];
  var asides = <int, List<Aside>>{};

  NodePath get last => _pathIn(first, moves.length - 1);

  void aside(Aside aside) => (asides[moves.length - 1] ??= []).add(aside);

  void startAgain() {
    first = _pathIn(first, moves.length);
    moves = [];
    asides = {};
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
