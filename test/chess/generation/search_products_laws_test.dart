// Laws of what is made from a finished tree, over the made-up worlds of
// test/support/gen/search_world.dart: drafted lines, traps, finds and the
// table's rows are read off the tree and say nothing it does not hold.

import 'dart:math' as math;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/draft_lines.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/finds.dart';
import 'package:chess_auto_prep/chess/generation/search.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/search_result.dart';
import 'package:chess_auto_prep/chess/generation/traps.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/workspace/search/search_table.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/expectimax_oracle.dart' show expectedFrom;
import '../../support/gen/search_world.dart';
import '../../support/gen/tree_gen.dart' show illegalStep, nodesWithParents;
import '../../support/props.dart';
import 'solved_tree.dart' show near, positionsIn;
import 'tree_sameness.dart';

const _runs = 120;

/// The tree of [made], cut short at a budget now and then; null when its
/// root has no score.
Future<SearchNode?> _grown(SearchCase made) async {
  final sources = WorldSources(made.world);
  final result = await buildSearchTree(
    root: made.start,
    config: configWith(
      made.config,
      loss: () => null,
      budget: () => 20 + made.dice % 500,
    ),
    evaluator: sources,
    policy: sources,
    candidates: made.world.ranks ? sources : null,
  );
  return switch (result) {
    SearchComplete(:final tree) || SearchIncomplete(:final tree) => tree,
    PolicyMissing(:final tree) => tree,
    EvaluationFailed(:final tree) => tree,
  };
}

/// Fails unless [moves] are a path down [root], every move legal, named and
/// told as the tree holds it, and ours the one [decided] for its position
/// wherever this path holds that one. Answers where it ends and how often a
/// game goes that way.
(SearchNode, double) _followed(
  SearchNode root,
  List<DraftMove> moves, {
  Map<String, String>? decided,
}) {
  var node = root;
  var reach = 1.0;
  for (final step in moves) {
    final position = Chess.fromSetup(Setup.parseFen(node.fen.value));
    final move = position.parseSan(step.move.san);
    expect(move, isNotNull, reason: '${step.move.san} at ${node.fen.value}');
    expect(nameOf(position, move!), step.move.uci);
    expect(step.before, node.fen.position);
    expect(step.after.value, position.play(move).fen);
    expect(step.ours, node is OurNode);
    final branch = branchesOf(node).singleWhere(
      (branch) => branch.uci == step.move.uci,
      orElse: () => fail('${step.move} is not in the tree'),
    );
    if (step.share case final share?) expect(share, branch.probability);
    if (decided != null && node is OurNode) {
      final answer = decided[step.before];
      expect(answer, isNotNull, reason: step.before);
      final held = node.candidates.any((c) => c.move.uci == answer);
      expect(step.move.uci, held ? answer : node.chosen.move.uci);
    }
    reach *= branch.probability;
    node = branch.child;
    expect(step.value, node.valuation.value);
    if (step.trapLossCp != null) expect(step.ours, isFalse);
  }
  return (node, reach);
}

void _lines() {
  forAllAsync(
    'a drafted line is a legal path of the tree, answers each '
    'position with one move, the chapter\'s where it is held, and is '
    'reached as often as the shares on it say',
    searchCases,
    (made) async {
      final tree = await _grown(made);
      if (tree == null) return;
      final pins = bothNames(made.config.pins);
      final decided = draftDecisions(tree, pins: pins);
      final lines = linesOf(tree, decided: decided);
      for (final line in lines) {
        final (end, reach) = _followed(tree, line.moves, decided: decided);
        expect(line.reach, closeTo(reach, near));
        expect(end is OurNode, isFalse, reason: 'our answer is left out');
      }
      expect(
        lines.map((line) => line.ucis.join(' ')).toSet().length,
        lines.length,
      );
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].reach, lessThanOrEqualTo(lines[i - 1].reach));
      }
      _expectChapters(tree, decided, pins);
      _expectPlan(made, tree, lines, decided);
    },
    runs: _runs,
    regressionSeeds: const [806534],
  );
}

/// A position is answered with the chapter's move where every way there
/// holds it.
void _expectChapters(
  SearchNode tree,
  Map<String, String> decided,
  Map<String, Set<String>> pins,
) {
  final without = <String>{};
  for (final (node, _, _) in positionsIn(tree)) {
    if (node is! OurNode) continue;
    final position = node.fen.position;
    final held = {for (final c in node.candidates) c.move.uci};
    if (held.intersection(pins[position] ?? const {}).isEmpty) {
      without.add(position);
    }
  }
  for (final MapEntry(key: position, value: move) in decided.entries) {
    if (!without.contains(position)) expect(pins[position], contains(move));
  }
}

/// Every reply that throws enough away is told as a trap, and no other.
void _expectAllTraps(SearchNode tree) {
  for (final (node, _, _) in positionsIn(tree)) {
    if (node is! OpponentNode) continue;
    final scored = [
      for (final reply in node.replies)
        if (reply.child.evaluated) (reply, reply.child.evalForUs.cp),
    ];
    if (scored.isEmpty) continue;
    final best = scored.map((s) => s.$2).reduce(math.min);
    expect(
      {for (final (reply, loss) in trapRepliesAt(node)) reply.move.uci: loss},
      {
        for (final (reply, cp) in scored)
          if (reply.probability >= trapMinShare &&
              math.min(cp - best, trapLossCapCp) >= trapMinLossCp)
            reply.move.uci: math.min(cp - best, trapLossCapCp),
      },
    );
  }
}

void _expectPlan(
  SearchCase made,
  SearchNode tree,
  List<DraftLine> lines,
  Map<String, String> decided,
) {
  final rand = Rand(made.dice);
  final known = {
    for (final line in lines)
      for (final decision in line.decisions)
        if (rand.chance(30)) decision,
  };
  _expectAllTraps(tree);
  final traps = trapsOf(tree, decided: decided);
  final plan = planDraft(lines, known: known);
  expect(plan.lines, lessThanOrEqualTo(DraftPlan.cap));
  for (final entry in plan.entries) {
    expect(known.containsAll(entry.line.decisions), isFalse);
    for (final (from, side) in entry.sidelines) {
      expect(side.moves.length - from, inInclusiveRange(1, maxFoldPlies));
      expect(side.ucis.take(from), entry.line.ucis.take(from));
    }
  }
  _expectAnswered(lines, plan, known);
  final all = withTraps(plan, traps, known: known);
  for (final entry in all.entries) {
    _expectWritten(tree, entry);
    expect(known.containsAll(entry.line.decisions), isFalse);
  }
  // No game is there for a mistake another one plays.
  final played = {
    for (final entry in plan.entries)
      for (final line in [entry.line, ...entry.sidelines.map((s) => s.$2)])
        for (final move in line.moves)
          if (!move.ours) move.decision,
  };
  for (final entry in all.entries.skip(plan.lines)) {
    final mistakes = {
      for (final move in entry.line.moves)
        if (move.trap) move.decision,
    };
    expect(played.containsAll(mistakes), isFalse);
  }
  for (final trap in traps) {
    _expectTrap(tree, trap);
  }
}

/// No answer the lines give is left out of the draft, but for the chapter's
/// own and what the cap keeps out; and a line that joins ends at an answer
/// given elsewhere.
void _expectAnswered(List<DraftLine> lines, DraftPlan plan, Set<String> known) {
  if (plan.lines == DraftPlan.cap) return;
  final written = {
    for (final entry in plan.entries) ...[
      ...entry.line.decisions,
      for (final (_, side) in entry.sidelines) ...side.decisions,
    ],
  };
  for (final line in lines) {
    if (line.decisions.every(known.contains)) continue;
    expect({...written, ...known}, containsAll(line.decisions));
  }
}

/// [entry] as the draft writes it: every move legal, and each comment's
/// value the tree's for that very position on that path.
void _expectWritten(SearchNode tree, DraftEntry entry) {
  final game = draftTree(entry, rootFen: tree.fen);
  for (final (parent, node) in nodesWithParents(game)) {
    expect(_illegal(parent, node), isNull);
  }
  void walk(List<MoveNode> moves, SearchNode from) {
    for (final move in moves) {
      final child = branchesOf(
        from,
      ).singleWhere((branch) => branch.uci == move.uci).child;
      final value = child.valuation.value;
      expect(move.comment, contains('[%expectimax ${expectimaxText(value)}]'));
      expect(move.comment, contains('[%score ${scoreText(value)}]'));
      final read = expectedIn(move.comment)!.cp;
      // Past the token's cap the score beside it is read, to a tenth of 1%.
      final capped = value <= 0.01 || value >= 0.99;
      final said = capped ? (value * 1000).round() / 1000 : value;
      expect(read, evalOfScore(said).cp);
      expect(child.fen, move.fen);
      walk(move.children, child);
    }
  }

  walk(game.children, tree);
}

/// A tree names castling the engine's way, which [illegalStep] does not.
String? _illegal(Fen parent, MoveNode node) {
  final position = Chess.fromSetup(Setup.parseFen(parent.value));
  final move = position.parseSan(node.san);
  if (move == null || nameOf(position, move) != node.uci) {
    return '${node.san} (${node.uci}) at $parent';
  }
  return illegalStep(
    parent,
    MoveNode(san: node.san, uci: move.uci, fen: node.fen),
  );
}

void _expectTrap(SearchNode tree, Trap trap) {
  final (end, _) = _followed(tree, trap.moves);
  final (before, reach) = _followed(tree, trap.toTrap);
  expect(end, isNotNull);
  expect(trap.reach, closeTo(reach, near));
  final replies = (before as OpponentNode).replies;
  final played = replies.singleWhere(
    (reply) => reply.move.uci == trap.blunder.move.uci,
  );
  expect(trap.share, played.probability);
  expect(trap.share, greaterThanOrEqualTo(trapMinShare));
  final best = replies.map((r) => r.child.evalForUs.cp).reduce(math.min);
  expect(
    trap.lossCp,
    math.min(played.child.evalForUs.cp - best, trapLossCapCp),
  );
  expect(trap.lossCp, greaterThanOrEqualTo(trapMinLossCp));
}

void _finds() {
  forAllAsync(
    'a find is a legal line of the tree to the position it names, '
    'with that position\'s score and reach',
    searchCases,
    (made) async {
      final tree = await _grown(made);
      if (tree == null) return;
      for (final find in findsOf(tree)) {
        _expectFind(tree, find);
      }
    },
    runs: _runs,
  );
}

void _expectFind(SearchNode tree, Find find) {
  expect(find.keyPly, inInclusiveRange(0, find.sans.length - 1));
  // Every position on the line, with how often a game comes there.
  final line = [(tree, 1.0)];
  for (final san in find.sans) {
    final (node, reach) = line.last;
    final branch = branchesOf(node).singleWhere((b) => b.san == san);
    line.add((branch.child, reach * branch.probability));
  }
  final (key, reach) = line[find.keyPly];
  expect(find.reach, closeTo(reach, near));
  expect(
    key is OurNode,
    find.kind == FindKind.onlyMove || find.kind == FindKind.practical,
  );
  if (key is OpponentNode) {
    final played = branchesOf(
      key,
    ).singleWhere((b) => b.san == find.sans[find.keyPly]);
    expect(find.share, played.probability);
  }
  final (position, _) = line[find.ply];
  expect(find.fen, position.fen);
  expect(find.evalCp, position.evalForUs.cp);
  expect(find.lossCp, isNonNegative);
  expect(find.worth, isNonNegative);
}

/// [row] shows [held], its move in the search made for [prepared], or says
/// that search does not hold it.
void _expectShown(SearchRow row, Side prepared, TreeBranch? held) {
  final shown = row.valueFor(prepared);
  expect(shown == null, held == null);
  if (held == null) return;
  final value = held.child.valuation.value;
  final white = prepared == Side.white;
  expect(shown!.score, closeTo(value, near));
  expect(shown.searched, held.child is! FrontierNode);
  final cp = held.child.evalForUs.cp;
  expect(row.engineCp, white ? cp : -cp);
}

void _rows() {
  forAllAsync(
    'the table shows each side\'s own stored score, the engine\'s from '
    'White\'s side and the opponent\'s shares',
    searchCases,
    (made) async {
      final side = made.config.side;
      final mine = await _grown(made);
      final other = await _grown(
        made.copyWith(
          config: configWith(made.config, side: side.opposite, pins: const {}),
        ),
      );
      if (mine == null || other == null) return;
      final both = made.dice.isEven;
      final rows = {
        for (final row in searchRows(
          side: side,
          mine: mine,
          other: both ? other : null,
        ))
          row.move.uci: row,
      };
      final trees = {
        side: {for (final b in branchesOf(mine)) b.uci: b},
        if (both) side.opposite: {for (final b in branchesOf(other)) b.uci: b},
      };
      expect(rows.keys.toSet(), {...trees.values.expand((t) => t.keys)});
      for (final row in rows.values) {
        for (final prepared in Side.values) {
          _expectShown(row, prepared, trees[prepared]?[row.move.uci]);
        }
        // A move of ours is a reply only in the search for the other side.
        final modelled = made.start.turn == side ? side.opposite : side;
        expect(row.share, trees[modelled]?[row.move.uci]?.probability);
      }
    },
    runs: _runs,
  );

  forAll(
    'a value written as pawns is the centipawns it stands for, on the '
    'side it favours',
    ints(-9500, 9500),
    (cp) {
      final text = expectimaxText(expectedFrom(cp));
      final pawns = double.parse(text);
      // Past ±12.48 the text says no more than that it is decided.
      if (cp.abs() < 1240) {
        expect((pawns * 100).round(), cp);
      } else {
        expect(pawns.abs(), greaterThanOrEqualTo(12.4));
      }
      expect(pawns.sign, cp.sign);
      expect(text, startsWith(cp < 0 ? '-' : '+'));
      final other = expectimaxText(1 - expectedFrom(cp));
      expect(double.parse(other), closeTo(-pawns, 0.011));
    },
    runs: 400,
  );
}

void main() {
  _lines();
  _finds();
  _rows();
}
