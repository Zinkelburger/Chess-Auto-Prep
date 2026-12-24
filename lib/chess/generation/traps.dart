import 'dart:isolate';
import 'dart:math' as math;

import '../fen.dart';
import 'draft_lines.dart';
import 'eval.dart';
import 'search_node.dart';

/// The traps a finished search walked past: replies the opponent is likely
/// to play that throw away much of what the position was worth, with our
/// punishment after them.
///
/// A trap is the owner's trick-line rule (the October 2025 greedy finder's):
/// a reply the opponent plays at least a fifth of the time that loses at
/// least half a pawn against their best reply there. It is read off the tree
/// the search already built — the replies at every opponent position are
/// scored, because the search scores every position it creates — so finding
/// traps costs no engine time of its own.

/// One trap: the way to it, the tempting reply, and how we answer it.
final class Trap {
  const Trap({
    required this.toTrap,
    required this.blunder,
    required this.punishment,
    required this.share,
    required this.lossCp,
    required this.reach,
  });

  /// The moves from the search root to the position the opponent is to move
  /// in; empty when the trap is set at the root.
  final List<DraftMove> toTrap;

  /// The tempting reply; never ours.
  final DraftMove blunder;

  /// Our refutation and the search's line after it, at most the
  /// `punishPlies` it was asked for; empty when the search stopped at the
  /// position after the blunder and never answered it.
  final List<DraftMove> punishment;

  /// How often the opponent plays [blunder] at the trap position.
  final double share;

  /// What [blunder] throws away against the opponent's best reply, in
  /// centipawns from our side; always positive.
  final int lossCp;

  /// How often a game from the root reaches the trap position: the product
  /// of the opponent's shares along the way, our own moves counted as sure.
  final double reach;

  /// How often playing from the root springs it.
  double get springs => reach * share;

  List<DraftMove> get moves => [...toTrap, blunder, ...punishment];
}

/// A loss is counted up to this many centipawns when traps are ranked, so a
/// missed mate does not outrank a likelier piece blunder by its size alone.
const int trapRankLossCapCp = 300;

/// The most a loss is reported as: a mate against the opponent reads as
/// this, whatever distance the engine gave it.
const int trapLossCapCp = mateBaseCp;

/// Every trap along the lines [root] prepares, the ones most worth knowing
/// first.
///
/// The walk follows our move at each of our positions — the one [decided]
/// for it ([draftDecisions]), else the search's choice; the other candidates
/// are not what we would play — and every reply at the opponent's; with
/// [everyMove] it follows every move of ours too, for a search that explores
/// rather than prepares.
/// Two traps that leave the same position after the blunder are one trap,
/// kept where it springs more often. They are ranked by how often they spring
/// times how much they win, the win capped at [trapRankLossCapCp].
List<Trap> trapsOf(
  SearchNode root, {
  double minShare = trapMinShare,
  int minLossCp = trapMinLossCp,
  int punishPlies = 6,
  bool everyMove = false,
  Map<String, String> decided = const {},
}) {
  final found = <String, Trap>{};

  void walk(SearchNode node, List<DraftMove> sofar, double reach) {
    switch (node) {
      case OurNode(:final candidates):
        for (final candidate
            in everyMove ? candidates : [draftPick(node, decided)]) {
          walk(candidate.child, [
            ...sofar,
            _step(node.fen, candidate.move, candidate.child, ours: true),
          ], reach);
        }
      case OpponentNode(:final replies):
        for (final trap in _trapsAt(
          node,
          sofar,
          reach,
          minShare: minShare,
          minLossCp: minLossCp,
          punishPlies: punishPlies,
          decided: decided,
        )) {
          final key = trap.blunder.after.position;
          final held = found[key];
          if (held == null || trap.springs > held.springs) found[key] = trap;
        }
        for (final reply in replies) {
          walk(reply.child, [
            ...sofar,
            _step(node.fen, reply.move, reply.child, ours: false),
          ], reach * reply.probability);
        }
      case TerminalNode() || HorizonNode() || FrontierNode():
        return;
    }
  }

  walk(root, const [], 1);
  final traps = found.values.toList()
    ..sort((a, b) {
      final byWorth = _worth(b).compareTo(_worth(a));
      return byWorth != 0 ? byWorth : _ucis(a).compareTo(_ucis(b));
    });
  return traps;
}

/// The traps set at [node]: every reply likely enough and bad enough
/// against the opponent's best there. A position with fewer than two scored
/// replies has nothing to compare, so it sets none.
Iterable<Trap> _trapsAt(
  OpponentNode node,
  List<DraftMove> sofar,
  double reach, {
  required double minShare,
  required int minLossCp,
  required int punishPlies,
  required Map<String, String> decided,
}) sync* {
  for (final (reply, loss) in trapRepliesAt(
    node,
    minShare: minShare,
    minLossCp: minLossCp,
  )) {
    yield Trap(
      toTrap: List.unmodifiable(sofar),
      blunder: _step(
        node.fen,
        reply.move,
        reply.child,
        ours: false,
        share: reply.probability,
        trapLossCp: loss,
      ),
      punishment: List.unmodifiable(
        _punishment(reply.child, punishPlies, decided),
      ),
      share: reply.probability,
      lossCp: loss,
      reach: reach,
    );
  }
}

/// The least share of games a trap's reply is played in.
const trapMinShare = 0.2;

/// The least a trap's reply throws away against the opponent's best.
const trapMinLossCp = 50;

/// The replies at [node] that are traps, each with what it throws away
/// against the opponent's best reply there, capped at [trapLossCapCp]: the
/// one rule the Expectimax table's `?` and the Positions' traps both read.
/// A position with fewer than two scored replies has nothing to compare, so
/// it sets none.
List<(ReplyMove, int)> trapRepliesAt(
  OpponentNode node, {
  double minShare = trapMinShare,
  int minLossCp = trapMinLossCp,
}) {
  final scored = [
    for (final reply in node.replies)
      if (reply.child.evaluated) reply,
  ];
  if (scored.length < 2) return const [];
  final best = scored.reduce(
    (a, b) => b.child.evalForUs.cp < a.child.evalForUs.cp ? b : a,
  );
  return [
    for (final reply in scored)
      if (!identical(reply, best) && reply.probability >= minShare)
        if (math.min(
              reply.child.evalForUs.cp - best.child.evalForUs.cp,
              trapLossCapCp,
            )
            case final loss when loss >= minLossCp)
          (reply, loss),
  ];
}

double _worth(Trap trap) =>
    trap.springs * math.min(trap.lossCp, trapRankLossCapCp);

String _ucis(Trap trap) => trap.moves.map((m) => m.move.uci).join(' ');

/// The search's answer to a blunder: our move at our positions ([decided]
/// first, as a drafted line picks it) and the opponent's likeliest reply at
/// theirs, until the tree ends or [plies] moves are written.
List<DraftMove> _punishment(
  SearchNode from,
  int plies,
  Map<String, String> decided,
) {
  final moves = <DraftMove>[];
  var node = from;
  while (moves.length < plies) {
    switch (node) {
      case OurNode():
        final pick = draftPick(node, decided);
        moves.add(_step(node.fen, pick.move, pick.child, ours: true));
        node = pick.child;
      case OpponentNode(:final replies) when replies.isNotEmpty:
        final likeliest = replies.reduce(
          (a, b) => b.probability > a.probability ? b : a,
        );
        moves.add(
          _step(node.fen, likeliest.move, likeliest.child, ours: false),
        );
        node = likeliest.child;
      default:
        return moves;
    }
  }
  return moves;
}

/// A move as the draft writes it, with what the search thought the position
/// after it was worth.
DraftMove _step(
  Fen from,
  MoveRef move,
  SearchNode child, {
  required bool ours,
  double? share,
  int? trapLossCp,
}) => DraftMove(
  move: move,
  before: from.position,
  after: child.fen,
  value: child.valuation.value,
  ours: ours,
  share: share,
  trapLossCp: trapLossCp,
);

/// [plan] with each of [traps] as a line of its own after the plan's, so a
/// draft holds every trap the search found and can be dragged into the
/// chapter like any other line. A trap a line or a sideline of the plan
/// already walks, or whose position one ends at, by whatever move order, is
/// not written again. Neither is one whose every move of ours the chapter
/// already plays ([known], as [planDraft] has it): it would teach nothing.
DraftPlan withTraps(
  DraftPlan plan,
  List<Trap> traps, {
  Set<String> known = const {},
}) {
  final lines = [
    for (final entry in plan.entries) ...[
      entry.line,
      for (final (_, sideline) in entry.sidelines) sideline,
    ],
  ];
  final played = {
    for (final line in lines)
      for (final move in line.moves)
        if (!move.ours) move.decision,
  };
  final ends = {
    for (final line in lines)
      if (line.moves.lastOrNull case final last?) last.after.position,
  };
  final added = <DraftEntry>[];
  for (final trap in traps) {
    final line = DraftLine(moves: trap.moves, reach: trap.springs);
    if (played.contains(trap.blunder.decision) ||
        ends.contains(trap.blunder.before) ||
        line.decisions.every(known.contains)) {
      continue;
    }
    added.add(DraftEntry(line: line));
  }
  if (added.isEmpty) return plan;
  return DraftPlan(entries: List.unmodifiable([...plan.entries, ...added]));
}

/// A tree with more nodes than this is cut into lines on another isolate.
const offThreadFrom = 2000;

/// The lines [tree] proposes, cut as a draft is ([planDraft], leaving out
/// the decisions in [known]), and its traps, each position answered with
/// one move and the chapter's own where it has one ([pins]); worked out on
/// another isolate when the tree is big enough to hold the window otherwise.
Future<(DraftPlan, List<Trap>)> foundIn(
  SearchNode tree, {
  required Set<String> known,
  Map<String, Set<String>> pins = const {},
}) {
  (DraftPlan, List<Trap>) work() {
    final decided = draftDecisions(tree, pins: pins);
    return (
      planDraft(linesOf(tree, decided: decided), known: known),
      trapsOf(tree, decided: decided),
    );
  }

  return nodesIn(tree) < offThreadFrom
      ? Future.value(work())
      : Isolate.run(work);
}
