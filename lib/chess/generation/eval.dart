import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show Side;

/// Packed mate scores start here: mate in N is written as ±(10000 − N), so a
/// mate in three is 9997 and a longer mate is a smaller number.
const int mateBaseCp = 10000;

/// A score further from zero than this is a mate, not a material count, and
/// [expectedScore] reads it as a settled game.
const int mateSaturationCp = 9000;

/// Slope of the logistic curve below, shared with the old builder, the C
/// builder and lila, so the three agree on what a centipawn is worth.
const double winProbSlope = 0.00368208;

/// Lichess's winning chances for [cp], White's centipawns, from −1 lost
/// through 0 even to 1 won: `2 / (1 + e^(−0.00368208 cp)) − 1` with the
/// score held within ±1000 first, as lila does, so a swing between two won
/// positions (+8 to +15, +20 to +7) is small rather than a blunder.
double winningChances(int cp) =>
    2 / (1 + math.exp(-winProbSlope * cp.clamp(-1000, 1000))) - 1;

/// The centipawns, within ±1000, whose [winningChances] are a [chance] of
/// winning from 0 to 1: what an engine that answers in chances is shown as.
int centipawnsForChance(double chance) {
  if (chance <= 0) return -1000;
  if (chance >= 1) return 1000;
  final cp = math.log(chance / (1 - chance)) / winProbSlope;
  return cp.round().clamp(-1000, 1000);
}

/// A fixed-depth engine score in centipawns.
///
/// The type does not carry a point of view; the name of whatever holds one
/// does. [PositionEvaluator] answers from the **side to move**, the way UCI
/// reports `score cp`, and the search converts that once, with [forUs], into
/// the repertoire side's point of view — which is what every field called
/// `evalForUs` holds and what every rule below is written in terms of.
extension type const Eval(int cp) {
  /// This score read by [us], when [sideToMove] is the side it was reported
  /// for. Losing a rook is −500 for the side that lost it whichever side that
  /// is, so one negation is the whole conversion.
  Eval forUs(Side us, Side sideToMove) => us == sideToMove ? this : Eval(-cp);

  /// A mate for the side this score is from: no number of centipawns
  /// describes it, so it is never subtracted from or shown as one.
  bool get mating => cp > mateSaturationCp;

  /// A mate against the side this score is from.
  bool get mated => cp < -mateSaturationCp;
}

/// The expected score in [0, 1] that the search gives a position worth [eval]
/// centipawns to us: `U(cp) = 1 / (1 + exp(-0.00368208 · cp))`.
///
/// 1 is a win for the repertoire side, 0.5 a draw, 0 a loss, and the curve is
/// symmetric: U(0) = 0.5, U(+100) ≈ 0.591, U(−100) ≈ 0.409. A mate saturates,
/// because the game is decided and no number of centipawns describes it:
/// anything above +9000 is 1 and anything below −9000 is 0.
///
/// This is a bounded estimate of the score we expect from the position, not a
/// calibrated probability that a human wins it.
double expectedScore(Eval eval) {
  if (eval.cp.abs() > mateSaturationCp) return eval.cp > 0 ? 1 : 0;
  return 1 / (1 + math.exp(-winProbSlope * eval.cp));
}

/// The score in centipawns that [expectedScore] gives [value] for, from the
/// same side: what an expected score is shown as, to stand beside an engine's.
/// A game won or lost for certain is a mate.
Eval evalOfScore(double value) {
  if (value >= 1) return const Eval(mateBaseCp);
  if (value <= 0) return const Eval(-mateBaseCp);
  final cp = -math.log(1 / value - 1) / winProbSlope;
  return Eval(cp.round().clamp(-mateSaturationCp, mateSaturationCp));
}
