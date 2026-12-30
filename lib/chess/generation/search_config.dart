import 'package:dartchess/dartchess.dart' show Side;

/// What one search is asked to do.
///
/// The defaults are a small search for tests and hand-built trees: four
/// half-moves ahead, every move within two pawns of the best one. The
/// Builder uses an explicit shortlist and rare-reply cutoff with no horizon
/// by default, until stopped or paused by its resource budget. A deeper horizon
/// costs exponentially more.
final class SearchConfig {
  const SearchConfig({
    required this.side,
    this.horizonPlies = 4,
    this.lossLimitCp = 200,
    this.nodeBudget,
    this.pins = const {},
    this.replyFloor = 0,
    this.replyMass,
    this.maxReplies,
    this.maxOurMoves,
    this.rootMoves,
  });

  /// The side the repertoire is for. Our nodes are the ones where this side
  /// is to move, wherever in the tree they fall, and every value in the tree
  /// is an expected score for it.
  final Side side;

  /// Retain only the strongest engine candidates for our moves after the
  /// first one. Null keeps the exhaustive search used by other callers.
  final int? maxOurMoves;

  /// The shortlist for our first move: at the root, or under each of the
  /// opponent's replies when they move first. Null keeps every legal move
  /// there. Read only when [maxOurMoves] is set.
  final int? rootMoves;

  /// How many of our moves the shortlist keeps at [ply]; null keeps every
  /// legal move.
  int? ourMovesAt(int ply) => maxOurMoves == null
      ? null
      : ply < 2
      ? rootMoves
      : maxOurMoves;

  /// How many half-moves from the root the search plays out before it stops
  /// and lets the engine value the position instead. Null has no horizon:
  /// the search goes on level by level until it is stopped or the budget
  /// runs out.
  final int? horizonPlies;

  /// L in centipawns: one of our legal moves is prepared when the engine
  /// scores it within this much of our best move at the fixed depth. Null
  /// keeps every legal move.
  final int? lossLimitCp;

  /// The most nodes the tree may hold, the root counted among them. Null
  /// runs to the horizon however large that is. The Search tab permits 25,000
  /// new nodes per user-started batch; resume retains the existing tree.
  ///
  /// An expansion is begun only when every legal move of the position would
  /// still fit, which is what keeps expansions whole: the count is taken
  /// before the first evaluation, on the legal moves rather than on the ones
  /// the loss window will keep. The rejected moves are not charged, so a
  /// finished tree is usually smaller than its budget and the last of it can
  /// go unused when the next expansion does not fit.
  final int? nodeBudget;

  /// The moves we have already decided on, by the position they are played
  /// from ([Fen.position], the four fields) to the moves in standard or
  /// dartchess UCI. At a pinned position only those moves are enumerated,
  /// so a search continues the chapter the user has rather than second-guessing
  /// it; the loss window still ranks the pinned moves among themselves, and
  /// the shortlist never drops one. The first move of a shortlisted search
  /// is the exception: there the pins are searched beside the engine's
  /// best, since that is the position the user asked about. A pin naming no
  /// legal move is ignored.
  final Map<String, Set<String>> pins;

  /// A reply reached less often than this, as a share of the games that
  /// start at the root, is valued where it stands and never expanded — the
  /// `Cover replies met once in N` rule, as `1/N`. Zero expands everything
  /// the horizon allows. Our own moves count as certain, so the reach only
  /// falls at the opponent's moves.
  final double replyFloor;

  /// The opponent's replies are taken most likely first until they cover
  /// this share of the model's distribution, the rest dropped and the kept
  /// shares renormalised to sum to one. Null keeps every reply the model
  /// gives any weight.
  final double? replyMass;

  /// The most replies one opponent position keeps, applied with
  /// [replyMass]. Null sets no cap.
  final int? maxReplies;
}
