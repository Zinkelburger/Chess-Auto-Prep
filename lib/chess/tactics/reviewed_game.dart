import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import '../pgn/chapter_line.dart';
import '../pgn/comment_text.dart' show reviewLineMarker;
import '../pgn/game_review.dart';
import '../pgn/game_text.dart';
import '../pgn/game_tree.dart';
import '../pgn/reading_place.dart' show readingGameKey;
import 'game_ids.dart';
import 'mining.dart';
import 'mistake_counts.dart';

/// A reviewed game's mistakes as puzzles, with no engine run again.
typedef ReviewedMistakes = ({
  String id,
  List<MinedPuzzle> puzzles,
  MistakeCounts counts,
});

/// What the review written into [line] says of [side]'s moves: each that
/// lost enough to be a mistake, with the better line the review put beside
/// it as the answer. Null for a game no review has annotated.
///
/// The evaluations and lines are the ones in the file, so this answers the
/// same after a restart as it did when the review ended.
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
  var before = (fen: tree.rootFen, comment: tree.rootComment);
  var ways = tree.children;
  while (ways.isNotEmpty) {
    final played = ways.first;
    if (before.fen.whiteToMove == (side == Side.white)) {
      final was = _verdict(before.comment, before.fen, _better(ways));
      final now = _verdict(played.comment, played.fen, const []);
      final kind = was == null || now == null ? null : judge(was, now);
      if (kind != null) {
        counts = counts.plus(kind);
        final move = PlayedMove(
          before: before.fen,
          san: played.san,
          after: played.fen,
        );
        if (minedFrom(move, was!, now!, game) case final puzzle?) {
          puzzles.add(puzzle);
        }
      }
    }
    before = (fen: played.fen, comment: played.comment);
    ways = played.children;
  }
  return (id: id, puzzles: puzzles, counts: counts);
}

/// The evaluation in [comment], from the side to move at [fen], with [pv].
Verdict? _verdict(String? comment, Fen fen, List<String> pv) {
  final value = storedReviewValue(comment);
  if (value == null) return null;
  final side = fen.whiteToMove ? 1 : -1;
  final mate = value.eval.startsWith('#')
      ? int.tryParse(value.eval.substring(1))
      : null;
  return mate == null
      ? Verdict(cp: value.cp * side, pv: pv)
      : Verdict(mate: mate * side, pv: pv);
}

/// The better line the review put beside the move played, as UCI: the
/// variation it marked, or the one of the user's it said was best.
List<String> _better(List<MoveNode> ways) {
  final note = ways.first.comment ?? '';
  final head = ways
      .skip(1)
      .where(
        (way) =>
            reviewLineMarker.hasMatch(way.comment ?? '') ||
            note.contains('. ${way.san} was best.'),
      )
      .firstOrNull;
  return [
    for (MoveNode? move = head; move != null; move = move.children.firstOrNull)
      move.uci,
  ];
}
