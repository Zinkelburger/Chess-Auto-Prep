import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/game_summary.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/move_label.dart' show numberedMoves;
import '../../chess/pgn/study.dart';
import '../../chess/pgn/tree_edit.dart' show lineTree;
import 'document_session.dart';

/// What the board holds, as chapters on their way into a study: the game
/// with its notes, variations and unsaved moves, or one line of it.

/// The game on the board as it stands, called by its players; the analysis
/// board as it is, called by nothing (the study then numbers it). Null with
/// nothing on the board.
ChapterDraft? gameDraft(DocumentSession session) {
  final chapter = session.chapter;
  if (chapter == null) return null;
  final line = _lineOnBoard(session);
  return ChapterDraft(
    name: line == null ? '' : summarizeGame(line, index: 0).title,
    orientation: session.orientation,
    moves: chapter.tree,
    tags: line?.tags ?? const [],
    result: line?.terminator,
  );
}

/// The moves to the one under the cursor, with their notes and drawings and
/// whatever goes on from it in a side line: what was found in somebody's
/// game, without the rest of that game. A line shown from a comment goes on
/// from the comment's move, as far as the board has it. A board that holds no
/// game, or is at its start, is taken whole.
ChapterDraft? foundLineDraft(DocumentSession session) {
  final whole = gameDraft(session);
  final tree = session.tree;
  final path = session.cursor.value;
  if (whole == null || tree == null) return whole;
  final shown = session.cursor.commentLine.value;
  final said = shown == null
      ? const <MoveNode>[]
      : lineTree(tree.fenAt(path), [
          for (final move in shown.moves.take(shown.at + 1)) move.san,
        ]).children;
  final last = path.isRoot ? null : tree.nodeAt(path);
  if (last == null && said.isEmpty) return whole;
  final move = numberedMoves([said.isEmpty ? last! : _lastOf(said.single)]);
  if (said.isEmpty && _lineOnBoard(session) == null) return whole.named(move);
  final aside = path.indexes.any((index) => index != 0);
  var line = said.isNotEmpty
      ? (last?.copyWith(children: said) ?? said.single)
      : aside
      ? last!
      : last!.copyWith(children: const []);
  if (last != null) {
    for (final node in tree.lineTo(path.parent).toList().reversed) {
      line = node.copyWith(children: [line]);
    }
  }
  return ChapterDraft(
    name: move,
    orientation: session.orientation,
    moves: GameTree(
      rootFen: tree.rootFen,
      rootComment: tree.rootComment,
      children: [line],
    ),
  );
}

MoveNode _lastOf(MoveNode line) =>
    line.children.isEmpty ? line : _lastOf(line.children.first);

/// The line through the move at [path] — from the start, through it, and
/// on along its main continuation — as a chapter of its own: the moves
/// alone, the way a copied line reads. Called `White – Black, 12...Nf6`
/// after the move it was asked from.
ChapterDraft? lineDraft(DocumentSession session, NodePath path) {
  final tree = session.tree;
  final node = tree?.nodeAt(path);
  if (tree == null || node == null) return null;
  final sans = [
    for (final move in tree.lineTo(tree.endOfLineFrom(path))) move.san,
  ];
  final line = _lineOnBoard(session);
  final move = numberedMoves([node]);
  return ChapterDraft(
    name: line == null ? move : '${summarizeGame(line, index: 0).title}, $move',
    orientation: session.orientation,
    moves: lineTree(tree.rootFen, sans),
  );
}

/// The game of the file the board shows, when it shows one game of it or
/// the file holds only one. The analysis board is no game of any file: a
/// line made on it carries only the placeholder players a new line is
/// given. A game pasted onto it, or copied to it from a file, is still that
/// game, with the players and result it came with.
ChapterLine? _lineOnBoard(DocumentSession session) {
  final chapter = session.chapter;
  if (chapter == null) return null;
  if (session.isScratch) {
    final first = chapter.lines.firstOrNull;
    return first != null && _namesPlayers(first) ? first : null;
  }
  final game = chapter.game;
  if (game == null) {
    return chapter.lines.length == 1 ? chapter.lines.single : null;
  }
  return game >= chapter.lines.length ? null : chapter.lines[game];
}

/// Whether [line] says who played it, rather than the `Me` and `Training`
/// a line made on the board is given.
bool _namesPlayers(ChapterLine line) {
  const placeholders = {'', '?', 'Me', 'Training'};
  bool named(String tag) =>
      !placeholders.contains(tagValue(line.tags, tag)?.trim() ?? '');
  return named('White') || named('Black');
}
