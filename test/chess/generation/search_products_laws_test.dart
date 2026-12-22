// Laws of what is made from a finished tree, over the made-up worlds of
// test/support/gen/search_world.dart: drafted lines, traps, finds and the
// table's rows are read off the tree and say nothing it does not hold.

import 'dart:math' as math;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/draft_lines.dart';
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
import 'tree_sameness.dart';

const _runs = 120;
const _near = 1e-9;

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
/// told as the tree holds it. Answers where it ends and how often a game
/// goes that way.
(SearchNode, double) _followed(SearchNode root, List<DraftMove> moves) {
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
      final answers = <String, Set<String>>{};
      for (final line in lines) {
        final (end, reach) = _followed(tree, line.moves);
        expect(line.reach, closeTo(reach, _near));
        expect(end is OurNode, isFalse, reason: 'our answer is left out');
        for (final move in line.moves.where((move) => move.ours)) {
          answers.putIfAbsent(move.before, () => {}).add(move.move.uci);
        }
      }
      for (final MapEntry(key: position, value: played) in answers.entries) {
        // Two paths may hold different candidates; each then plays its own.
        if (played.length > 1) {
          expect(_heldEverywhere(tree, position, played), isEmpty);
        }
        expect(played, contains(decided[position]));
      }
      expect(
        lines.map((line) => line.ucis.join(' ')).toSet().length,
        lines.length,
      );
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].reach, lessThanOrEqualTo(lines[i - 1].reach));
      }
      _expectPlan(made, tree, lines, decided);
    },
    runs: _runs,
  );
}

/// The moves of [played] every position [position] of [tree] holds: with
/// one, two of its answers would be a contradiction.
Set<String> _heldEverywhere(
  SearchNode tree,
  String position,
  Set<String> played,
) {
  final held = [
    for (final node in _nodes(tree))
      if (node is OurNode && node.fen.position == position)
        {for (final c in node.candidates) c.move.uci},
  ];
  return played
      .where((uci) => held.every((moves) => moves.contains(uci)))
      .toSet();
}

Iterable<SearchNode> _nodes(SearchNode node) sync* {
  yield node;
  for (final branch in branchesOf(node)) {
    yield* _nodes(branch.child);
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
  for (final entry in withTraps(plan, traps).entries) {
    _expectWritten(tree, entry);
  }
  for (final trap in traps) {
    _expectTrap(tree, trap);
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
      expect(expectimaxIn(move.comment), expectimaxText(value));
      expect(
        move.comment,
        contains('[%score ${(value * 100).toStringAsFixed(1)}%]'),
      );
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
  expect(trap.reach, closeTo(reach, _near));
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
        expect(find.keyPly, inInclusiveRange(0, find.sans.length - 1));
        var node = tree;
        var reach = 1.0;
        for (final (index, san) in find.sans.indexed) {
          if (index == find.ply) _expectFound(find, node);
          if (index == find.keyPly) {
            expect(find.reach, closeTo(reach, _near));
            expect(node is OurNode, switch (find.kind) {
              FindKind.onlyMove || FindKind.practical => true,
              FindKind.trap || FindKind.theirOnlyMove => false,
            });
          }
          final branch = branchesOf(node).singleWhere((b) => b.san == san);
          if (index == find.keyPly && node is OpponentNode) {
            expect(find.share, branch.probability);
          }
          reach *= branch.probability;
          node = branch.child;
        }
        if (find.ply == find.sans.length) _expectFound(find, node);
        expect(find.lossCp, isNonNegative);
        expect(find.worth, isNonNegative);
      }
    },
    runs: _runs,
  );
}

void _expectFound(Find find, SearchNode node) {
  expect(find.fen, node.fen);
  expect(find.evalCp, node.evalForUs.cp);
}

void _rows() {
  forAllAsync(
    'the table shows each side\'s stored value, the engine\'s '
    'score and the opponent\'s shares, all from White\'s side',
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
      for (final MapEntry(key: uci, value: row) in rows.entries) {
        for (final prepared in Side.values) {
          final held = trees[prepared]?[uci];
          final shown = row.valueFor(prepared);
          expect(shown == null, held == null);
          if (held == null) continue;
          final value = held.child.valuation.value;
          final white = prepared == Side.white;
          expect(shown!.forWhite, closeTo(white ? value : 1 - value, _near));
          expect(shown.searched, held.child is! FrontierNode);
          final cp = held.child.evalForUs.cp;
          expect(row.engineCp, white ? cp : -cp);
        }
        final theirs = trees.values.where((t) => t.containsKey(uci));
        expect(row.share, switch (made.start.turn == side) {
          // Our move is a reply only in the search made for the other side.
          true => both ? trees[side.opposite]![uci]?.probability : null,
          false => theirs.isEmpty ? null : trees[side]![uci]?.probability,
        });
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
