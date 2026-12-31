import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show NormalMove, Role;

import '../fen.dart';
import '../pgn/tree_edit.dart' show positionOf;
import 'search_node.dart';
import 'traps.dart';

/// The positions worth pointing out in a finished search: read off the tree
/// the search already built, every move of ours followed, so finding them
/// costs no engine time of its own.
///
/// Four kinds, each a plain rule over the scores the tree holds:
///
/// * a trap — a reply the opponent plays at least a fifth of the time that
///   throws away half a pawn or more against their best ([trapRepliesAt]), and
///   leaves us at least level and better than our best move would have:
///   a reply that only fails to punish a bad move of ours sets no trap;
/// * our only move — one move of ours holds and every other loses a pawn
///   and a half more, unless it is a capture nobody would miss: taking the
///   piece that just moved, or one worth more than the piece that takes;
/// * their only move — one reply holds the opponent's position, the rest
///   lose a pawn and a half more, and they find it less than half the time;
/// * a practical choice — the move worth most against the modelled opponent
///   is not the engine's best, and what it gives up is paid back in games.
///
/// Every move of ours is explored, most of them bad, and a trap after a bad
/// move of ours is only the opponent failing to punish it. So each find
/// carries what our own moves on the way gave up against our best there:
/// it lowers the find's rank, and past [findMaxGivenCp] the find is left
/// out.

/// What a find is.
enum FindKind { trap, onlyMove, theirOnlyMove, practical }

/// One position worth looking at, and the way to it.
final class Find {
  const Find({
    required this.kind,
    required this.sans,
    required this.ply,
    required this.keyPly,
    required this.fen,
    required this.evalCp,
    required this.lossCp,
    required this.share,
    required this.reach,
    required this.worth,
  });

  final FindKind kind;

  /// The line from the search's root, in SAN: to the position and on past
  /// it — the answer, or the punishment of a trap.
  final List<String> sans;

  /// How many of [sans] lead to the position.
  final int ply;

  /// Which of [sans] is the move the find is about: the blunder of a trap,
  /// the one move that holds, the practical choice.
  final int keyPly;

  /// The position.
  final Fen fen;

  /// The engine's score of the position, from the searched side, in
  /// centipawns.
  final int evalCp;

  /// What is at stake, in centipawns, never negative: what the trap throws
  /// away, what the other moves lose against the only one, what the
  /// practical choice gives up against the engine's best.
  final int lossCp;

  /// How often the opponent plays the move: the blunder of a trap, the one
  /// saving reply. Zero where the move is ours.
  final double share;

  /// How often a game from the root reaches the position: the product of
  /// the opponent's shares on the way, ours counted as sure.
  final double reach;

  /// What the finds are ranked by, most first: how often it comes up times
  /// how much it matters.
  final double worth;

  /// The same find ranked lower for the [givenCp] our own moves gave up on
  /// the way to it: a pawn given up halves it.
  Find discounted(int givenCp) => givenCp <= 0
      ? this
      : Find(
          kind: kind,
          sans: sans,
          ply: ply,
          keyPly: keyPly,
          fen: fen,
          evalCp: evalCp,
          lossCp: lossCp,
          share: share,
          reach: reach,
          worth: worth / (1 + givenCp / 100),
        );

  /// [sans] played after [prefix]: the same find seen from further back.
  Find after(List<String> prefix) => prefix.isEmpty
      ? this
      : Find(
          kind: kind,
          sans: [...prefix, ...sans],
          ply: ply + prefix.length,
          keyPly: keyPly + prefix.length,
          fen: fen,
          evalCp: evalCp,
          lossCp: lossCp,
          share: share,
          reach: reach,
          worth: worth,
        );
}

/// A move's loss counts up to this much when finds are ranked, so a missed
/// mate does not outrank a likelier piece by its size alone.
const findRankLossCapCp = 300;

/// What the other moves must lose against the only one that holds.
const onlyMoveGapCp = 150;

/// Past this the side is already lost or winning, and one move holding is
/// not news: our best must stand at least this well, and a winning second
/// move means the first was not the only one.
const onlyMoveFloorCp = -150;
const onlyMoveCeilingCp = 300;

/// What a practical choice may give up against the engine's best and still
/// be the same move ([practicalMinLossCp] less is a tie), and what it must
/// win back in expected score.
const practicalMinLossCp = 30;
const practicalMinGain = 0.02;

/// The most our moves on the way to a find may give up, added together,
/// against our best move at each; a line worse than this is not one we
/// would play.
const findMaxGivenCp = 300;

/// The least a trap must leave us, in centipawns: a blunder that still
/// leaves us worse is not one we would be waiting for.
const trapMinEvalCp = 0;

/// What a sprung trap must leave us beyond our best move at our last turn
/// before it: less, and the move that set it was only a worse move the
/// opponent failed to punish.
const trapMinGainCp = 50;

/// The most finds one search hands back, the most worth first.
const findsPerSearch = 1000;

/// Every find in [root], the most worth first, at most [limit]. A position
/// reached by more than one move order is one find, by the way there that
/// makes it worth most.
List<Find> findsOf(SearchNode root, {int limit = findsPerSearch}) =>
    _findsUnder(root, limit: limit);

/// The traps in the lines after the move [uci] at [node]: the ones the
/// Expectimax table counts on that move's row (`trapsBelow`), each line
/// starting at [node].
List<Find> trapsAfter(SearchNode node, String uci) {
  final (move, child, best, given) = switch (node) {
    OurNode(:final candidates) => () {
      final c = candidates.firstWhere((c) => c.move.uci == uci);
      final best = _bestCp(node);
      return (c.move, c.child, best, best - c.evalForUs.cp);
    }(),
    OpponentNode(:final replies) => () {
      final r = replies.firstWhere((r) => r.move.uci == uci);
      return (r.move, r.child, null, 0);
    }(),
    _ => throw ArgumentError.value(node, 'node', 'has no moves'),
  };
  return _findsUnder(
    child,
    sofar: [move.san],
    given: given,
    bestBefore: best,
    kinds: const {FindKind.trap},
  );
}

List<Find> _findsUnder(
  SearchNode root, {
  int limit = findsPerSearch,
  List<String> sofar = const [],
  int given = 0,
  int? bestBefore,
  Set<FindKind>? kinds,
}) {
  final found = <(FindKind, String), Find>{};
  void keep(Find find, int given) {
    if (given > findMaxGivenCp) return;
    if (kinds != null && !kinds.contains(find.kind)) return;
    find = find.discounted(given);
    final key = (find.kind, find.fen.position);
    final held = found[key];
    if (held == null || find.worth > held.worth) found[key] = find;
  }

  void walk(
    SearchNode node,
    List<String> sofar,
    double reach,
    int given, {
    String? arrivedBy,
    int? bestBefore,
  }) {
    if (given > findMaxGivenCp) return;
    void keepHere(Find find) => keep(find, given);
    switch (node) {
      case OurNode(:final candidates):
        _ourOnlyMove(node, sofar, reach, keepHere, arrivedBy: arrivedBy);
        _practical(node, sofar, reach, keepHere);
        final best = _bestCp(node);
        for (final c in candidates) {
          walk(
            c.child,
            [...sofar, c.move.san],
            reach,
            given + (best - c.evalForUs.cp),
            arrivedBy: c.move.uci,
            bestBefore: best,
          );
        }
      case OpponentNode(:final replies):
        _theirOnlyMove(node, sofar, reach, keepHere);
        _traps(node, sofar, reach, keepHere, bestBefore: bestBefore);
        for (final r in replies) {
          walk(
            r.child,
            [...sofar, r.move.san],
            reach * r.probability,
            given,
            arrivedBy: r.move.uci,
            bestBefore: bestBefore,
          );
        }
      case TerminalNode() || HorizonNode() || FrontierNode():
        return;
    }
  }

  walk(root, sofar, 1, given, bestBefore: bestBefore);
  final ranked = found.values.toList()
    ..sort((a, b) {
      final byWorth = b.worth.compareTo(a.worth);
      return byWorth != 0
          ? byWorth
          : a.sans.join(' ').compareTo(b.sans.join(' '));
    });
  return ranked.length > limit ? ranked.sublist(0, limit) : ranked;
}

/// The traps set at [node]. One that leaves us worse, or no better than our
/// best move at our last turn before it would have ([bestBefore], null when
/// we have not moved yet), is not one.
void _traps(
  OpponentNode node,
  List<String> sofar,
  double reach,
  void Function(Find) keep, {
  int? bestBefore,
}) {
  for (final (reply, lossCp) in trapRepliesAt(node)) {
    final evalCp = reply.child.evalForUs.cp;
    if (evalCp < trapMinEvalCp) continue;
    if (bestBefore != null && evalCp - bestBefore < trapMinGainCp) continue;
    keep(
      Find(
        kind: FindKind.trap,
        sans: [
          ...sofar,
          reply.move.san,
          for (final move in punishmentAfter(reply.child)) move.move.san,
        ],
        ply: sofar.length + 1,
        keyPly: sofar.length,
        fen: reply.child.fen,
        evalCp: evalCp,
        lossCp: lossCp,
        share: reply.probability,
        reach: reach,
        worth: reach * reply.probability * math.min(lossCp, findRankLossCapCp),
      ),
    );
  }
}

/// The engine's score of our best move at [node].
int _bestCp(OurNode node) =>
    node.candidates.map((c) => c.evalForUs.cp).reduce((a, b) => a > b ? a : b);

/// One move of ours holds and the rest lose [onlyMoveGapCp] more. A
/// capture nobody would miss ([obviousCapture]) is not news and is left out;
/// [arrivedBy] is the move that led to [node], when the search made one.
void _ourOnlyMove(
  OurNode node,
  List<String> sofar,
  double reach,
  void Function(Find) keep, {
  String? arrivedBy,
}) {
  final scored = [
    for (final c in node.candidates)
      if (c.child.evaluated) c,
  ]..sort((a, b) => b.evalForUs.cp.compareTo(a.evalForUs.cp));
  if (scored.length < 2) return;
  final best = scored[0].evalForUs.cp;
  final second = scored[1].evalForUs.cp;
  final gap = best - second;
  if (best < onlyMoveFloorCp || second > onlyMoveCeilingCp) return;
  if (gap < onlyMoveGapCp) return;
  if (obviousCapture(node.fen, scored[0].move.uci, after: arrivedBy)) return;
  keep(
    Find(
      kind: FindKind.onlyMove,
      sans: [...sofar, scored[0].move.san],
      ply: sofar.length,
      keyPly: sofar.length,
      fen: node.fen,
      evalCp: node.evalForUs.cp,
      lossCp: gap,
      share: 0,
      reach: reach,
      worth: reach * math.min(gap, findRankLossCapCp),
    ),
  );
}

/// Whether [uci], played at [fen], is a capture nobody needs pointing out:
/// it takes the piece that has just moved there ([after], the move before,
/// as UCI) — a recapture, or the pawn that came forward to attack — or it
/// takes a piece worth more than the one taking. A capture that gives up
/// material for something else is not obvious, and neither is any move that
/// is not a capture.
bool obviousCapture(Fen fen, String uci, {String? after}) {
  final position = positionOf(fen);
  final move = position == null ? null : NormalMove.fromUci(uci);
  if (position == null || move == null) return false;
  final taker = position.board.pieceAt(move.from);
  final taken = position.board.pieceAt(move.to);
  // A pawn taking en passant lands on an empty square: the pawn it takes
  // has, by the rule, just moved.
  if (taker == null) return false;
  if (taken == null) {
    return taker.role == Role.pawn && move.to == position.epSquare;
  }
  if (after != null &&
      after.length >= 4 &&
      after.substring(2, 4) == uci.substring(2, 4)) {
    return true;
  }
  return _worth(taken.role) > _worth(taker.role);
}

/// What a piece is worth beside another, for telling a plain win of
/// material from a trade.
int _worth(Role role) => switch (role) {
  Role.pawn => 1,
  Role.knight || Role.bishop => 3,
  Role.rook => 5,
  Role.queen => 9,
  Role.king => 100,
};

/// One reply holds the opponent's position and they find it less than half
/// the time.
void _theirOnlyMove(
  OpponentNode node,
  List<String> sofar,
  double reach,
  void Function(Find) keep,
) {
  final scored = [
    for (final r in node.replies)
      if (r.child.evaluated) r,
  ]..sort((a, b) => a.child.evalForUs.cp.compareTo(b.child.evalForUs.cp));
  if (scored.length < 2) return;
  final best = scored[0];
  // From our side: their best must leave them standing, their second must
  // not also be the end of us.
  final bestCp = best.child.evalForUs.cp;
  final secondCp = scored[1].child.evalForUs.cp;
  final gap = secondCp - bestCp;
  if (-bestCp < onlyMoveFloorCp || -secondCp > onlyMoveCeilingCp) return;
  if (gap < onlyMoveGapCp || best.probability >= 0.5) return;
  keep(
    Find(
      kind: FindKind.theirOnlyMove,
      sans: [...sofar, best.move.san],
      ply: sofar.length,
      keyPly: sofar.length,
      fen: node.fen,
      evalCp: node.evalForUs.cp,
      lossCp: gap,
      share: best.probability,
      reach: reach,
      worth: reach * (1 - best.probability) * math.min(gap, findRankLossCapCp),
    ),
  );
}

/// The move worth most against the opponent is not the engine's best, and
/// its subtree was searched, so its worth is more than the engine's word.
void _practical(
  OurNode node,
  List<String> sofar,
  double reach,
  void Function(Find) keep,
) {
  final pick = node.chosen;
  if (pick.child is! OurNode && pick.child is! OpponentNode) return;
  final engineBest = node.candidates.reduce(
    (a, b) => b.evalForUs.cp > a.evalForUs.cp ? b : a,
  );
  if (identical(engineBest, pick)) return;
  final given = engineBest.evalForUs.cp - pick.evalForUs.cp;
  final gain = pick.child.valuation.value - engineBest.child.valuation.value;
  if (given < practicalMinLossCp || gain < practicalMinGain) return;
  keep(
    Find(
      kind: FindKind.practical,
      sans: [...sofar, pick.move.san],
      ply: sofar.length,
      keyPly: sofar.length,
      fen: node.fen,
      evalCp: node.evalForUs.cp,
      lossCp: given,
      share: 0,
      reach: reach,
      // A gain of a tenth of a point is worth as much as a 300 cp trap.
      worth: reach * gain * findRankLossCapCp * 10,
    ),
  );
}
