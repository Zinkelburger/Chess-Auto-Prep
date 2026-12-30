import '../../chess/fen.dart';
import '../../chess/pgn/pgn_reader.dart';
import '../../chess/tactics/game_headers.dart';
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/mining.dart';
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/own_side.dart';
import '../../chess/tactics/puzzle.dart' show PuzzleNote;
import '../../chess/tactics/right_answers.dart';
import '../../engines/engine.dart';
import '../../engines/engine_line.dart';
import '../../engines/fixed_depth.dart';
import '../../engines/right_answers_check.dart';

/// The depth every move is judged at, fixed so the same game always gives
/// the same puzzles.
const reviewDepth = 15;

/// What the engine's pass over one game found: the puzzles its mistakes
/// make, and how many moves of each kind it marked — null for a game that
/// was not the user's to judge.
typedef GameReview = ({List<MinedPuzzle> puzzles, MistakeCounts? counts});

/// The engine's pass over one of the user's games: the position before each
/// of their moves, and the one after it unless they played the engine's own
/// choice. Answers the puzzles and the counts; nothing for a game that is
/// not theirs, not standard chess or not readable; and null when the engine
/// stopped answering part way — the game is then not done, and is looked at
/// again next time.
Future<GameReview?> reviewGame(
  Engine engine,
  String gameText,
  String username,
) async {
  final read = readGame(gameText);
  final tree = read.tree;
  final side = sideOf(read.tags, username);
  if (tree == null || side == null || !isStandardChess(read.tags)) {
    return (puzzles: const <MinedPuzzle>[], counts: null);
  }
  final game = SourceGame.of(read.tags, tree, gameIdIn(gameText));
  final found = <MinedPuzzle>[];
  var counts = const MistakeCounts();
  for (final move in movesBy(tree, side)) {
    final over = isOver(move.after);
    if (over && !isDraw(move.after)) continue;
    final before = await verdictAt(engine, move.before, depth: reviewDepth);
    if (before == null) return null;
    if (playedBest(move, before)) continue;
    final after = over
        ? const Verdict()
        : await verdictAt(engine, move.after, depth: reviewDepth);
    if (after == null) return null;
    final kind = judge(before, after);
    if (kind == null) continue;
    counts = counts.plus(kind);
    final puzzle = minedFrom(move, before, after, game);
    if (puzzle == null) continue;
    final right = await findRightAnswers(
      engine,
      puzzle.fen,
      puzzle.answer,
      mate: missedMate(PuzzleNote.parse(puzzle.note)),
      upTo: mostAnswers,
    );
    if (right == null) return null;
    // Where almost anything was better there is no move to find, and where
    // the closer look says the move played was as good, nothing was missed.
    final first = right.first;
    if (first.length <= mostAnswers && !first.contains(puzzle.played)) {
      found.add(puzzle.answeredBy(right));
    }
  }
  return (puzzles: found, counts: counts);
}

/// One fixed-depth search of [fen]: the last best line the engine reported,
/// or null when it reached neither [depth] nor a mate — an engine that died
/// or was quit under the review.
Future<Verdict?> verdictAt(Engine engine, Fen fen, {required int depth}) async {
  final EngineLine? last;
  try {
    last = (await lastLines(engine.analyse(fen, multiPv: 1, depth: depth)))[1];
  } on EngineFailure {
    return null;
  }
  if (last == null || !settledAt(last, depth) && last.pv.isNotEmpty) {
    return null;
  }
  return switch (last.score) {
    Centipawns(:final value) => Verdict(cp: value, pv: last.pv),
    MateIn(:final moves) => Verdict(mate: moves, pv: last.pv),
  };
}
