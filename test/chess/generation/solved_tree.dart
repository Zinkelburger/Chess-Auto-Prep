/// The app's trees held against the plain recursion of
/// test/support/expectimax_oracle.dart, position by position.
library;

import 'dart:math' as math;

import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/expectimax_oracle.dart';
import '../../support/gen/search_world.dart';
import '../../support/props.dart' show legalMovesOf;
import 'tree_sameness.dart';

/// How far two sums of the same shares in another order may be apart.
const near = 1e-9;

Position positionFrom(String fen) => Chess.fromSetup(Setup.parseFen(fen));

/// Fails unless [node] is [solved] as far as it goes: every position holds
/// exactly the moves and shares it should, values and bounds follow from
/// what is below, a position not expanded claims nothing, and the bounds
/// hold the finished answer. With [whole] nothing may be left to expand.
void expectSolved(
  SearchNode node,
  Solved solved, {
  required bool whole,
  String at = 'root',
}) {
  expect(node.fen.value, solved.fen, reason: at);
  if (node.evaluated) expect(node.evalForUs.cp, solved.score, reason: at);
  final Valuation(:value, :lower, :upper) = node.valuation;
  expect(lower, inInclusiveRange(0, value + near), reason: at);
  expect(upper, inInclusiveRange(value - near, 1 + near), reason: at);
  if (solved.value case final settled?) {
    expect(settled, inInclusiveRange(lower - near, upper + near), reason: at);
  }
  switch (node) {
    case TerminalNode():
      expect(solved.kind, SolvedKind.ended, reason: at);
      expect(
        (value, lower, upper),
        (solved.value, solved.value, solved.value),
        reason: at,
      );
    case HorizonNode():
      expect(solved.kind, SolvedKind.horizon, reason: at);
      expect(value, closeTo(solved.value!, near), reason: at);
      expect(node.valuation.isExact, isTrue, reason: at);
    case FrontierNode():
      expect(whole, isFalse, reason: 'not expanded: $at');
      expect(solved.kind, isNot(SolvedKind.ended), reason: at);
      expect(solved.kind, isNot(SolvedKind.horizon), reason: at);
      expect(value, closeTo(expectedFrom(solved.score), near), reason: at);
      expect((lower, upper), (0, 1), reason: at);
    case OurNode():
      expect(solved.kind, SolvedKind.ours, reason: at);
      _expectChoice(node, solved, whole: whole, at: at);
    case OpponentNode():
      expect(solved.kind, SolvedKind.theirs, reason: at);
      _expectReplies(node, solved, whole: whole, at: at);
  }
}

void _expectChoice(
  OurNode node,
  Solved solved, {
  required bool whole,
  required String at,
}) {
  expect(
    {for (final c in node.candidates) c.move.uci},
    {...solved.below.keys},
    reason: at,
  );
  final values = [for (final c in node.candidates) c.child.valuation];
  expect(node.valuation.value, values.map((v) => v.value).reduce(math.max));
  expect(node.valuation.lower, values.map((v) => v.lower).reduce(math.max));
  expect(node.valuation.upper, values.map((v) => v.upper).reduce(math.max));
  expect(identical(node.chosen, node.candidates.first), isTrue);
  // Worth more first, then the engine's score, then the move's name.
  for (var i = 1; i < node.candidates.length; i++) {
    final (before, after) = (node.candidates[i - 1], node.candidates[i]);
    final (a, b) = (values[i - 1].value, values[i].value);
    final (x, y) = (before.evalForUs.cp, after.evalForUs.cp);
    final ordered =
        a > b ||
        a == b &&
            (x > y || x == y && before.move.uci.compareTo(after.move.uci) < 0);
    expect(ordered, isTrue, reason: '$at: ${before.move} before ${after.move}');
  }
  for (final c in node.candidates) {
    expectSolved(
      c.child,
      solved.below[c.move.uci]!,
      whole: whole,
      at: '$at ${c.move.uci}',
    );
  }
}

void _expectReplies(
  OpponentNode node,
  Solved solved, {
  required bool whole,
  required String at,
}) {
  expect(
    {for (final r in node.replies) r.move.uci},
    {...solved.shares.keys},
    reason: at,
  );
  var (value, lower, upper) = (0.0, 0.0, 0.0);
  for (final reply in node.replies) {
    final share = solved.shares[reply.move.uci]!;
    expect(reply.probability, closeTo(share, near), reason: at);
    value += share * reply.child.valuation.value;
    lower += share * reply.child.valuation.lower;
    upper += share * reply.child.valuation.upper;
    expectSolved(
      reply.child,
      solved.below[reply.move.uci]!,
      whole: whole,
      at: '$at ${reply.move.uci}',
    );
  }
  expect(node.valuation.value, closeTo(value, near), reason: at);
  expect(node.valuation.lower, closeTo(lower, near), reason: at);
  expect(node.valuation.upper, closeTo(upper, near), reason: at);
}

/// Every position of [tree] with its ply and how often games come there.
Iterable<(SearchNode, int, double)> positionsIn(
  SearchNode tree, [
  int ply = 0,
  double reach = 1,
]) sync* {
  yield (tree, ply, reach);
  for (final branch in branchesOf(tree)) {
    yield* positionsIn(branch.child, ply + 1, reach * branch.probability);
  }
}

/// [node] holds at least the moves of [fresh], and below its first two
/// plies no others: there a move the chapter has since [dropped] may stay beside
/// the engine's best, valued as truly as they are.
void expectChosenAs(
  SearchNode node,
  Solved fresh, {
  required Map<String, Set<String>> dropped,
  int ply = 0,
}) {
  final held = {for (final b in branchesOf(node)) b.uci: b.child};
  final extra = held.keys.toSet().difference(fresh.below.keys.toSet());
  expect(held.keys, containsAll(fresh.below.keys), reason: node.fen.value);
  if (extra.isNotEmpty) {
    expect(ply, lessThan(2));
    final position = positionFrom(node.fen.value);
    final names = {
      for (final move in legalMovesOf(position))
        if (dropped[placementOf(position)]?.intersection({
              nameOf(position, move),
              move.uci,
            }).isNotEmpty ??
            false)
          nameOf(position, move),
    };
    expect(names, containsAll(extra), reason: node.fen.value);
  }
  if (branchesOf(node).isEmpty) expectSolved(node, fresh, whole: true);
  for (final MapEntry(key: uci, value: below) in fresh.below.entries) {
    expectChosenAs(held[uci]!, below, dropped: dropped, ply: ply + 1);
  }
}
