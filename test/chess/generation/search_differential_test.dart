// The search against a second, deliberately simple expectimax written from
// docs/ALGORITHM.md (test/support/expectimax_oracle.dart), over made-up
// worlds: the same values, moves, shares and unknowns, whatever order the
// sources answer in, wherever it is stopped and gone on from, and with the
// colours changed.

import 'dart:math' as math;

import 'package:chess_auto_prep/chess/generation/search.dart';
import 'package:chess_auto_prep/chess/generation/search_config.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/search_result.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4_reader.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/expectimax_oracle.dart';
import '../../support/gen/search_world.dart';
import '../../support/props.dart';
import 'solved_tree.dart';
import 'tree_sameness.dart';

const _runs = 120;

/// [made] made shallower until its whole tree is small enough to solve.
(SearchCase, Solved?) _fitted(SearchCase made, {int most = 1500}) {
  var fitting = made;
  while (true) {
    try {
      final solved = solve(
        fitting.start,
        fitting.config,
        fitting.world,
        most: most,
      );
      return (fitting, solved);
    } on TooLarge {
      final less = fitting.config.horizonPlies! - 1;
      fitting = fitting.copyWith(
        config: configWith(fitting.config, horizon: () => less),
      );
    }
  }
}

Future<SearchResult> _search(
  SearchCase made, {
  SearchConfig? config,
  WorldSources? sources,
  SearchNode? seed,
  Position? root,
  CancelSignal? isCancelled,
  LastPly? lastPly,
  SearchSnapshot? onSnapshot,
  void Function(SearchProgress)? onProgress,
}) {
  final asked = sources ?? WorldSources(made.world);
  return buildSearchTree(
    root: root ?? made.start,
    config: config ?? made.config,
    evaluator: asked,
    policy: asked,
    candidates: made.world.ranks ? asked : null,
    seed: seed,
    isCancelled: isCancelled ?? () => false,
    lastPly: lastPly,
    onSnapshot: onSnapshot,
    onProgress: onProgress,
  );
}

SearchNode? _treeIn(SearchResult result) => switch (result) {
  SearchComplete(:final tree) => tree,
  SearchIncomplete(:final tree) => tree,
  PolicyMissing(:final tree) => tree,
  EvaluationFailed(:final tree) => tree,
};

/// The shallowest positions went first, and of one depth the likeliest.
void _expectByDepth(SearchNode tree) {
  final all = positionsIn(tree).toList();
  final waiting = all.where((p) => p.$1 is FrontierNode);
  if (waiting.isEmpty) return;
  final next = waiting.map((p) => p.$2).reduce(math.min);
  final likeliest = waiting
      .where((p) => p.$2 == next)
      .map((p) => p.$3)
      .reduce(math.max);
  for (final (node, ply, reach) in all) {
    if (branchesOf(node).isEmpty) continue;
    expect(ply, lessThanOrEqualTo(next));
    if (ply == next) expect(reach, greaterThanOrEqualTo(likeliest));
  }
}

/// [tree] written to a file and read back.
SearchNode _reread(SearchNode tree, SearchConfig config) {
  final text = encodeTreeV4(tree, config, complete: false);
  return switch (decodeTreeV4(text)) {
    TreeDecoded(:final root) => root,
    final other => fail('expected a tree, got $other'),
  };
}

Future<void> _finishes(SearchCase made) async {
  final (fitted, solved) = _fitted(made);
  var nodes = 1;
  final result = await _search(
    fitted,
    onProgress: (progress) => nodes = progress.nodes,
    onSnapshot: (tree) => expectSolved(tree, solved!, whole: false),
  );
  if (solved == null) {
    expect(result, isA<EvaluationFailed>());
    expect(_treeIn(result), isNull);
    return;
  }
  final tree = _treeIn(result)!;
  expect(result is SearchComplete, !solved.anyBlocked);
  expectSolved(tree, solved, whole: !solved.anyBlocked);
  _expectByDepth(tree);
  expect(nodes, nodesIn(tree));
  expect(
    searchedTo(
      tree,
      fitted.config.horizonPlies!,
      replyFloor: fitted.config.replyFloor,
    ),
    result is SearchComplete,
  );
  switch (result) {
    case SearchComplete():
      expect(tree.valuation.value, closeTo(solved.value!, near));
      expect(tree.valuation.isExact || tree is OpponentNode, isTrue);
    case PolicyMissing(:final fen):
      expect(fitted.world.weights(positionFrom(fen.value)), isNull);
    case EvaluationFailed(:final fen):
      expect(fitted.world.score(positionFrom(fen.value)), isNull);
    case SearchIncomplete():
      fail('nothing asked it to stop');
  }
}

Future<void> _anyOrder(SearchCase made) async {
  final (fitted, _) = _fitted(made, most: 400);
  final rand = Rand(made.dice);
  final plain = await _search(fitted);
  final shuffled = await _search(
    fitted,
    sources: WorldSources(fitted.world, turns: (_) => rand.nextInt(12)),
  );
  expect(shuffled.runtimeType, plain.runtimeType);
  final (a, b) = (_treeIn(plain), _treeIn(shuffled));
  expect(a == null, b == null);
  if (a != null) expectSameTree(b!, a);
}

Future<void> _colours(SearchCase made) async {
  final ranked = made.copyWith(
    world: made.world.copyWith(
      ranks: true,
      scores: made.world.scores == ScoreStyle.level
          ? ScoreStyle.usual
          : made.world.scores,
    ),
  );
  final (fitted, _) = _fitted(ranked, most: 400);
  final other = SearchCase(
    root: turned(fitted.start).fen,
    world: fitted.world.copyWith(upsideDown: true),
    config: configWith(
      fitted.config,
      side: fitted.config.side.opposite,
      pins: {
        for (final MapEntry(:key, :value) in fitted.config.pins.entries)
          placementOf(turned(positionFrom('$key 0 1'))): {
            ...value.map(turnedUci),
          },
      },
    ),
  );
  final mine = await _search(fitted);
  final theirs = await _search(other);
  expect(theirs is SearchComplete, mine is SearchComplete);
  // Which of two unanswerable positions of a depth comes up first goes by
  // the names of the moves, and those are not the same on both boards.
  if (mine is! SearchComplete) return;
  _expectTurned((theirs as SearchComplete).tree, mine.tree);
}

/// [made] with the engine naming our best moves, as the app has it do. Moves
/// picked by the scores below them are not the same on every path: one that
/// repeats the position scores as a draw there.
SearchCase _ranked(SearchCase made) =>
    made.copyWith(world: made.world.copyWith(ranks: true));

Future<void> _transposes(SearchCase made) async {
  // Reach and the chapter tell the paths apart; repetition does too.
  final even = _ranked(
    made,
  ).copyWith(config: configWith(made.config, floor: 0, first: () => null));
  final (fitted, solved) = _fitted(even, most: 400);
  if (solved == null || solved.anyBlocked) return;
  if (solved.holds(
    (node) =>
        node.kind == SolvedKind.ended &&
        node.value == 0.5 &&
        node.below.isEmpty &&
        positionFrom(node.fen).hasSomeLegalMoves,
  )) {
    return;
  }
  final seen = <(String, int), double>{};
  for (final (node, ply, _) in positionsIn(_treeIn(await _search(fitted))!)) {
    final value = node.valuation.value;
    final held = seen.putIfAbsent((node.fen.value, ply), () => value);
    expect(value, closeTo(held, near), reason: node.fen.value);
  }
}

/// [actual] is [expected] with the colours changed: the same values and
/// shares under turned names.
void _expectTurned(SearchNode actual, SearchNode expected) {
  expect(actual.runtimeType, expected.runtimeType);
  expect(actual.evalForUs.cp, expected.evalForUs.cp);
  for (final (a, e) in [
    (actual.valuation.value, expected.valuation.value),
    (actual.valuation.lower, expected.valuation.lower),
    (actual.valuation.upper, expected.valuation.upper),
  ]) {
    expect(a, closeTo(e, near));
  }
  final mine = {for (final b in branchesOf(actual)) turnedUci(b.uci): b};
  final theirs = {for (final b in branchesOf(expected)) b.uci: b};
  expect(mine.keys.toSet(), theirs.keys.toSet());
  if (expected case OurNode(
    candidates: [final first, final second, ...],
  ) when first.child.valuation.value - second.child.valuation.value > near) {
    expect(
      turnedUci((actual as OurNode).chosen.move.uci),
      expected.chosen.move.uci,
    );
  }
  for (final MapEntry(key: uci, value: branch) in theirs.entries) {
    expect(mine[uci]!.probability, closeTo(branch.probability, near));
    _expectTurned(mine[uci]!.child, branch.child);
  }
}

Future<void> _resumes(SearchCase made) async {
  final (fitted, solved) = _fitted(made, most: 400);
  if (solved == null || solved.anyBlocked) return;
  final whole = _treeIn(await _search(fitted))!;
  final rand = Rand(made.dice);
  SearchNode? held;
  for (var stop = rand.between(1, 4); stop > 0; stop--) {
    final before = held;
    held = await _interrupted(fitted, held, rand);
    if (held == null) continue;
    expectSolved(held, solved, whole: false);
    _expectByDepth(held);
    // A pinned choice the loss window narrowed is not told from one the
    // chapter has changed, so that choice, and only that, is made again.
    final narrowed =
        fitted.config.lossLimitCp != null && fitted.config.pins.isNotEmpty;
    if (before != null && !narrowed) _expectKept(held, before);
    if (rand.nextBool()) held = _reread(held, fitted.config);
  }
  final sources = WorldSources(fitted.world);
  final result = await _search(fitted, seed: held, sources: sources);
  expect(result, isA<SearchComplete>());
  expectSameTree(_treeIn(result)!, whole);
  // Gone on from a finished tree there is nothing left to ask but the
  // shortlists the chapter's own moves may hide.
  expectSameTree(_treeIn(await _search(fitted, seed: _treeIn(result)))!, whole);
}

Future<void> _goesOn(SearchCase made) async {
  final config = configWith(
    made.config,
    loss: () => null,
    first: () => made.config.maxOurMoves == null
        ? null
        : math.max(made.config.rootMoves ?? 4, made.config.maxOurMoves!),
  );
  final (fitted, solved) = _fitted(
    _ranked(made).copyWith(config: config),
    most: 400,
  );
  if (solved == null || solved.anyBlocked) return;
  final rand = Rand(made.dice);
  final earlier = rand.chance(30)
      ? await _interrupted(fitted, null, rand)
      : _treeIn(await _search(fitted));
  if (earlier == null) return;
  final (node, ply, _) = rand.pick(
    positionsIn(earlier).where((p) => p.$2 <= 9).toList(),
  );
  final depth = rand.between(1, math.max(1, config.horizonPlies! - ply) + 1);
  final here = fitted.copyWith(
    root: node.fen.value,
    config: configWith(fitted.config, horizon: () => depth),
  );
  final (there, fresh) = _fitted(here, most: 600);
  final result = await _search(there, seed: node);
  if (fresh == null || fresh.anyBlocked) return;
  expect(result, isA<SearchComplete>());
  expectSolved(_treeIn(result)!, fresh, whole: true);
}

Future<void> _goesOnAfterChange(SearchCase made) async {
  final rand = Rand(made.dice);
  final config = configWith(
    made.config,
    loss: () => null,
    ours: () => made.config.maxOurMoves ?? 1,
    first: () => math.max(rand.between(1, 4), made.config.maxOurMoves ?? 1),
    floor: 0,
  );
  final shortlisted = _ranked(made).copyWith(config: config);
  final (then, solved) = _fitted(
    shortlisted.copyWith(
      config: configWith(config, pins: bothNames(pinsFor(shortlisted, rand))),
    ),
    most: 300,
  );
  if (solved == null || solved.anyBlocked) return;
  final earlier = _treeIn(await _search(then))!;
  final (node, ply, _) = rand.pick(
    positionsIn(earlier).where((p) => p.$2 <= 6).toList(),
  );
  final pins = bothNames(pinsFor(shortlisted, rand));
  final (now, fresh) = _fitted(
    then.copyWith(
      root: node.fen.value,
      config: configWith(
        then.config,
        horizon: () => math.max(1, then.config.horizonPlies! - ply),
        pins: rand.nextBool() ? pins : {...then.config.pins, ...pins},
      ),
    ),
    most: 400,
  );
  final result = await _search(
    now,
    seed: forgetDroppedPins(node, then.config.pins, now.config.pins),
  );
  if (fresh == null || fresh.anyBlocked) return;
  expect(result, isA<SearchComplete>());
  expectChosenAs(_treeIn(result)!, fresh, dropped: then.config.pins);
}

Future<void> _finishesLevel(SearchCase made) async {
  final (fitted, solved) = _fitted(made, most: 400);
  if (solved == null || solved.anyBlocked) return;
  final last = Rand(made.dice).between(1, 4);
  final result = await _search(fitted, lastPly: () => last);
  final tree = _treeIn(result)!;
  expectSolved(tree, solved, whole: false);
  for (final (node, ply, _) in positionsIn(tree)) {
    if (node is FrontierNode) expect(ply, last);
    if (branchesOf(node).isNotEmpty) expect(ply, lessThan(last));
  }
  final waiting = positionsIn(tree).any((p) => p.$1 is FrontierNode);
  expect(result is SearchComplete, !waiting);
}

Future<void> _cuts(SearchCase made) async {
  final config = configWith(made.config, floor: 0);
  final uncut = configWith(config, mass: () => null, most: () => null);
  final (fitted, solved) = _fitted(made.copyWith(config: uncut), most: 400);
  if (solved == null || solved.anyBlocked) return;
  final cut = configWith(config, horizon: () => fitted.config.horizonPlies);
  expectSameTree(
    cutReplies(
      _treeIn(await _search(fitted))!,
      mass: cut.replyMass,
      most: cut.maxReplies,
    ),
    _treeIn(await _search(fitted, config: cut))!,
  );
}

/// [made] searched from [seed] and stopped part way: cancelled, out of
/// budget, at the end of a level, or by a source that gave up.
Future<SearchNode?> _interrupted(
  SearchCase made,
  SearchNode? seed,
  Rand rand,
) async {
  final held = seed == null ? 0 : nodesIn(seed);
  var checks = 0;
  final until = rand.between(0, 120);
  final how = rand.nextInt(4);
  final last = rand.between(0, 4);
  final result = await _search(
    made,
    seed: seed,
    config: how == 1
        ? configWith(made.config, budget: () => held + rand.between(1, 120))
        : null,
    isCancelled: how == 0 ? () => checks++ >= until : null,
    lastPly: how == 2 ? () => last : null,
    sources: how == 3
        ? WorldSources(made.world, refuses: (_) => checks++ >= until)
        : null,
  );
  return _treeIn(result) ?? seed;
}

/// Everything [before] had expanded is still there in [after], what was
/// settled stays as it was, and no answer has become less sure.
void _expectKept(SearchNode after, SearchNode before) {
  final (value, then) = (after.valuation, before.valuation);
  expect(value.lower, greaterThanOrEqualTo(then.lower - near));
  expect(value.upper, lessThanOrEqualTo(then.upper + near));
  if (then.isExact) expect(value.value, closeTo(then.value, near));
  final now = {for (final b in branchesOf(after)) b.uci: b.child};
  for (final branch in branchesOf(before)) {
    expect(now, contains(branch.uci));
    _expectKept(now[branch.uci]!, branch.child);
  }
}

void main() {
  forAllAsync(
    'a finished search is the tree and the values of a plain '
    'recursion, and one a source stopped says so',
    searchCases,
    _finishes,
    runs: _runs,
  );

  forAllAsync(
    'the order the sources answer in changes nothing',
    searchCases,
    _anyOrder,
    runs: _runs ~/ 2,
  );

  forAllAsync(
    'changing the colours changes no value',
    searchCases,
    _colours,
    runs: _runs ~/ 2,
  );

  forAllAsync(
    'a position two move orders reach at one depth has one '
    'value',
    searchCases,
    _transposes,
    runs: _runs ~/ 2,
  );

  forAllAsync(
    'stopped anywhere, any number of times, and gone on from, in '
    'memory or from its file, a search ends in the same '
    'tree',
    searchCases,
    _resumes,
    runs: _runs,
  );

  // Seed 806575: a draw by repetition on the earlier path kept its level
  // score where the new search does not repeat. Seed 806687: a pin the engine
  // scored above the shortlist pushed one of the shortlist's moves out.
  forAllAsync(
    'a search gone on from any position of an earlier one, to any depth, is '
    'the search started there afresh',
    searchCases,
    _goesOn,
    runs: _runs * 2,
    regressionSeeds: const [806575, 806687],
  );

  forAllAsync(
    'a search gone on from after the chapter changed chooses as a '
    'fresh one does',
    searchCases,
    _goesOnAfterChange,
    runs: _runs * 2,
    regressionSeeds: const [806532],
  );

  forAllAsync(
    'a level finished on request leaves nothing above it to do and '
    'nothing under it begun',
    searchCases,
    _finishesLevel,
    runs: _runs ~/ 2,
  );

  forAllAsync(
    'a tree cut to its likeliest replies is the tree of a search '
    'that kept only those',
    searchCases,
    _cuts,
    runs: _runs ~/ 2,
  );
}
