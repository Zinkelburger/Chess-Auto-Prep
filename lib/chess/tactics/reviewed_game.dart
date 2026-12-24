import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import '../pgn/chapter_line.dart';
import '../pgn/game_review.dart';
import '../pgn/game_tree.dart';
import '../pgn/reading_place.dart' show readingGameKey;
import 'game_ids.dart';
import 'mining.dart';
import 'mistake_counts.dart';
import 'puzzle.dart' show MistakeKind;

/// A reviewed game's mistakes as puzzles, with no engine run again.
typedef ReviewedMistakes = ({
  String id,
  Side side,
  List<MinedPuzzle> puzzles,
  MistakeCounts counts,
});

/// What the review written into [line] says of [side]'s moves: each it
/// marked ([reviewedMark]), with the better line it put beside the move as
/// the answer. Null for a game no review has annotated.
///
/// The marks, evaluations and lines are the ones in the file, so this
/// answers the same after a restart as it did when the review ended.
ReviewedMistakes? mistakesOf(ChapterLine line, Side side) {
  final tree = line.tree;
  if (tree == null || !hasReview(tree) || !isStandardChess(line.tags)) {
    return null;
  }
  final downloaded = gameIdIn(line.text);
  final id = downloaded.isNotEmpty ? downloaded : readingGameKey(line);
  final game = SourceGame.of(line.tags, tree, id);
  final puzzles = <MinedPuzzle>[];
  var counts = const MistakeCounts();
  var fen = tree.rootFen;
  var was = storedReviewValue(tree.rootComment);
  var ways = tree.children;
  while (ways.isNotEmpty) {
    final played = ways.first;
    final now = storedReviewValue(played.comment);
    final mine = fen.whiteToMove == (side == Side.white);
    final mark = mine ? reviewedMark(ways, was, now) : null;
    if (mark != null) {
      final kind = MistakeKind.marked(mark);
      counts = counts.plus(kind);
      if (was != null && now != null) {
        final move = PlayedMove(
          before: fen,
          san: played.san,
          after: played.fen,
        );
        final before = _verdict(was, fen, _better(ways));
        final after = _verdict(now, played.fen, const []);
        puzzles.addAll([?minedFrom(move, before, after, game, marked: kind)]);
      }
    }
    fen = played.fen;
    was = now;
    ways = played.children;
  }
  return (id: id, side: side, puzzles: puzzles, counts: counts);
}

/// [value] from the side to move at [fen], with [pv].
Verdict _verdict(ReviewValue value, Fen fen, List<String> pv) {
  final side = fen.whiteToMove ? 1 : -1;
  final mate = value.eval.startsWith('#')
      ? int.tryParse(value.eval.substring(1))
      : null;
  return mate == null
      ? Verdict(cp: value.cp * side, pv: pv)
      : Verdict(mate: mate * side, pv: pv);
}

/// The better line the review put beside the move played, as UCI.
List<String> _better(List<MoveNode> ways) => [
  for (
    MoveNode? move = betterLineIn(ways);
    move != null;
    move = move.children.firstOrNull
  )
    move.uci,
];
