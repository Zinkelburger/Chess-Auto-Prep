import 'dart:math' as math;

import 'finds.dart' show findMaxGivenCp, trapMinEvalCp, trapMinGainCp;
import 'search_node.dart';
import 'traps.dart' show trapRepliesAt;

/// The traps in the lines below a position: the positions they lead to, four
/// FEN fields each, and how often a game from the position springs the
/// likeliest of them, our own moves counted as sure.
///
/// This is what tells a reader which move to follow: a row of the
/// Expectimax table says how many traps wait under it before any of them is
/// on the board.
typedef TrapScent = ({Set<String> at, double likeliest});

const TrapScent noTraps = (at: {}, likeliest: 0);

extension TrapCount on TrapScent {
  /// How many traps there are: the ones [trapsAfter] lists.
  int get traps => at.length;
}

/// The traps below our positions and below the opponent's replies, kept by
/// node and by what our moves gave up on the way to it: a search hands out
/// the same subtree for as long as nothing under it changes, so only what a
/// run has touched is counted again.
final _underOurs = Expando<Map<int, TrapScent>>();
final _underReplies = Expando<Map<int, TrapScent>>();

/// The traps set at [node] and in every line below it, by the Positions
/// list's rule: a reply played often enough that loses enough
/// ([trapRepliesAt]), leaves us at least level and, where a move of ours
/// led to it, better than our best move there would have.
///
/// [bestBefore] is the engine's score of our best move at the position
/// before [node], when [node] is the opponent's and one of our moves led to
/// it; without it the traps set at [node] itself are counted as they stand.
/// [given] is what our moves on the way to [node] already gave up against
/// our best at each; a line whose moves give up more than [findMaxGivenCp]
/// together is not followed.
///
/// A trap two move orders reach is one trap, as in the list.
TrapScent trapsBelow(SearchNode node, {int? bestBefore, int given = 0}) {
  if (given > findMaxGivenCp) return noTraps;
  return switch (node) {
    OurNode() => (_underOurs[node] ??= {})[given] ??= _belowOurs(node, given),
    OpponentNode() => _sum(
      _setAt(node, bestBefore),
      (_underReplies[node] ??= {})[given] ??= _belowReplies(node, given),
    ),
    TerminalNode() || HorizonNode() || FrontierNode() => noTraps,
  };
}

TrapScent _belowOurs(OurNode node, int given) {
  final best = node.candidates
      .map((c) => c.evalForUs.cp)
      .reduce((a, b) => a > b ? a : b);
  var scent = noTraps;
  for (final candidate in node.candidates) {
    final below = trapsBelow(
      candidate.child,
      bestBefore: best,
      given: given + (best - candidate.evalForUs.cp),
    );
    // Our moves are alternatives: the traps under each are all there to
    // find, and the likeliest is the likeliest under any one of them.
    scent = _sum(scent, below);
  }
  return scent;
}

TrapScent _belowReplies(OpponentNode node, int given) {
  var scent = noTraps;
  for (final reply in node.replies) {
    final below = trapsBelow(reply.child, given: given);
    scent = _sum(scent, (
      at: below.at,
      likeliest: reply.probability * below.likeliest,
    ));
  }
  return scent;
}

/// The traps the replies at [node] themselves are.
TrapScent _setAt(OpponentNode node, int? bestBefore) {
  var scent = noTraps;
  for (final (reply, _) in trapRepliesAt(node)) {
    final cp = reply.child.evalForUs.cp;
    if (cp < trapMinEvalCp) continue;
    if (bestBefore != null && cp - bestBefore < trapMinGainCp) continue;
    scent = _sum(scent, (
      at: {reply.child.fen.position},
      likeliest: reply.probability,
    ));
  }
  return scent;
}

/// Both together; a set is copied only where each has traps of its own.
TrapScent _sum(TrapScent a, TrapScent b) => (
  at: a.at.isEmpty
      ? b.at
      : b.at.isEmpty
      ? a.at
      : {...a.at, ...b.at},
  likeliest: math.max(a.likeliest, b.likeliest),
);
