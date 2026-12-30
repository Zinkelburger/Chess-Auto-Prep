import 'dart:async';

import 'package:dartchess/dartchess.dart' show Position;

import '../chess/fen.dart';
import '../chess/generation/eval.dart';
import '../chess/generation/legal_moves.dart';
import '../chess/generation/sources.dart';
import 'engine.dart';
import 'engine_line.dart';

/// What [search] had to say by its end: the last line of each rank it
/// reported, by rank from 1.
Future<Map<int, EngineLine>> lastLines(Search search) async {
  final lines = <int, EngineLine>{};
  await for (final line in search.lines) {
    lines[line.multiPv] = line;
  }
  return lines;
}

/// Whether [line] is a verdict at [depth]: it got there, or it is a mate,
/// which an engine may stop iterating at. A line without moves is each
/// caller's to judge: it is right of a game that is over and no ranking of
/// one that is not.
bool settledAt(EngineLine line, int depth) =>
    line.depth >= depth || line.score is MateIn;

/// An engine as the search sees it: one fixed-depth verdict per position,
/// from the side to move, the way UCI reports it.
///
/// Each question is one `go depth` search on [engine]; the engine answers
/// them one after another, and the last best line it reports before
/// `bestmove` is the verdict — but only if it reached [depth]. A search that
/// ends with no line, or whose last line is shallower (an engine that died,
/// or was quit under the run, part way through), is [EvaluationUnavailable],
/// which is what stops the search rather than scoring the position level or
/// letting the cache keep a depth-5 guess labelled depth 14.
///
/// Two shallow lines are verdicts all the same: a mate score, which an
/// engine may report with or without the moves proving it when it stops
/// iterating early, and a line without moves when the game is already over
/// (Stockfish answers checkmate or stalemate at depth 0).
///
/// With [enough], a search still short of [depth] after that long stops at
/// the first verdict of at least that depth, which then counts.
final class FixedDepthEvaluator implements PositionEvaluator {
  const FixedDepthEvaluator(this.engine, {required this.depth, this.enough});

  final Engine engine;
  final int depth;
  final ({Duration after, int depth})? enough;

  @override
  Future<EvaluationResult> evaluate(Position position) async {
    final search = engine.analyse(Fen(position.fen), multiPv: 1, depth: depth);
    EngineLine? verdict;
    var overdue = false;
    var wanted = depth;
    void settle() {
      final (enough, reached) = (this.enough, verdict?.depth ?? 0);
      if (!overdue || enough == null || reached < enough.depth) return;
      if (wanted > enough.depth) unawaited(search.stop());
      wanted = enough.depth;
    }

    final timer = switch (enough) {
      final enough? => Timer(enough.after, () {
        overdue = true;
        settle();
      }),
      null => null,
    };
    try {
      await for (final line in search.lines) {
        if (line.multiPv != 1) continue;
        verdict = line;
        settle();
      }
    } finally {
      timer?.cancel();
    }
    if (verdict == null) {
      return EvaluationUnavailable('${engine.name} gave no evaluation');
    }
    if (!settledAt(verdict, wanted) &&
        !(verdict.pv.isEmpty && position.isGameOver)) {
      return EvaluationUnavailable(
        '${engine.name} stopped at depth ${verdict.depth} of $depth',
      );
    }
    return Evaluated(
      packedCp(verdict.score),
      depth: verdict.depth,
      pv: verdict.pv,
    );
  }
}

/// MultiPV ranks the deeper moves in a single engine search, avoiding a
/// separate fixed-depth search for every legal child before choosing four.
final class FixedDepthCandidates implements CandidateSource {
  const FixedDepthCandidates(this.engine, {required this.depth});
  final Engine engine;
  final int depth;

  @override
  Future<List<String>?> candidates(Position position, int count) async =>
      (await fixedDepthLines(
        engine,
        position,
        count: count,
        depth: depth,
      ))?.map((line) => line.uci).toList();
}

/// The engine's [count] best moves at [position] from one MultiPV search to
/// [depth], best first, each with its score from the side to move in the
/// search's packed centipawns. Null unless every line it owes — [count], or
/// every legal move when there are fewer — reached [depth] or is a mate:
/// a line cut short is not the ranking that was asked for.
Future<List<({String uci, int cp})>?> fixedDepthLines(
  Engine engine,
  Position position, {
  required int count,
  required int depth,
}) async {
  final search = engine.analyse(
    Fen(position.fen),
    multiPv: count,
    depth: depth,
  );
  final lines = await lastLines(search);
  final ranked =
      lines.values
          .where((line) => line.pv.isNotEmpty && settledAt(line, depth))
          .toList()
        ..sort((a, b) => a.multiPv.compareTo(b.multiPv));
  final legalCount = legalMovesOf(position).length;
  if (ranked.length < (legalCount < count ? legalCount : count)) return null;
  return [
    for (final line in ranked.take(count))
      (uci: line.pv.first, cp: packedCp(line.score).cp),
  ];
}

/// A score as the search's packed centipawns: a mate in N is ±(10000 − N)
/// for the side giving it, which is how the old builder and the C builder
/// write one, and what [expectedScore] saturates on. N is in moves; the
/// remote scores (`net/search_evaluator.dart`) count plies.
Eval packedCp(Score score) => switch (score) {
  Centipawns(:final value) => Eval(value),
  MateIn(:final moves, :final mating) => Eval(
    mating ? mateBaseCp - moves.abs() : -(mateBaseCp - moves.abs()),
  ),
};
