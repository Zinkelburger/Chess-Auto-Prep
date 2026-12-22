/// Expectimax the slow way, written from docs/ALGORITHM.md and nothing else.
///
/// [solve] walks every path from the root by plain recursion, with no levels,
/// no budget, no sharing and no resuming, and says what each position on it
/// is worth, which moves it holds and what could not be answered. The app's
/// search is compared with it node by node, so nothing here may be taken
/// from `lib/chess/generation`: the rules are spelled out again on purpose.
/// Only the answers to be compared use the app's settings type.
library;

import 'dart:math' as math;

import 'package:chess_auto_prep/chess/generation/search_config.dart';
import 'package:dartchess/dartchess.dart';

import 'gen/search_world.dart';
import 'props.dart' show legalMovesOf;

/// What a position on a path turned out to be.
enum SolvedKind {
  /// The game is over there.
  ended,

  /// Valued where it stands: the horizon, or games come there too rarely.
  horizon,
  ours,
  theirs,

  /// A source it needs has no answer, so nothing may be claimed below it.
  blocked,
}

/// One position of the solved tree. [value] is null where something below
/// it is [SolvedKind.blocked].
final class Solved {
  Solved({
    required this.kind,
    required this.fen,
    required this.score,
    required this.value,
    this.shares = const {},
    this.below = const {},
  });

  final SolvedKind kind;
  final String fen;

  /// The engine's centipawns for the prepared side; a finished game carries
  /// ±10000 or 0.
  final int score;
  final double? value;

  /// The opponent's shares by move, at their positions.
  final Map<String, double> shares;

  /// Where each move held leads, by standard UCI.
  final Map<String, Solved> below;

  int get size => below.values.fold(1, (sum, child) => sum + child.size);

  bool get anyBlocked =>
      kind == SolvedKind.blocked || below.values.any((c) => c.anyBlocked);

  bool holds(bool Function(Solved node) test) =>
      test(this) || below.values.any((child) => child.holds(test));
}

/// More positions than a case may have: the caller makes it shallower.
final class TooLarge implements Exception {
  const TooLarge();
}

/// The tree [config] asks for from [root], or null when the root itself
/// cannot be scored. Throws [TooLarge] past [most] positions.
Solved? solve(
  Position root,
  SearchConfig config,
  SearchWorld world, {
  int most = 2500,
}) => _Solver(config, world, most)._start(root);

typedef _Step = ({String uci, Position after, int score});

final class _Solver {
  _Solver(this.config, this.world, this.most);

  final SearchConfig config;
  final SearchWorld world;
  final int most;
  int _visited = 0;

  Solved? _start(Position root) {
    final path = [placementOf(root)];
    final score = _score(root, path);
    return score == null ? null : _visit(root, path, score, 1);
  }

  /// 1 for our win, a half for a draw, 0 for our loss; null while the game
  /// goes on. Mate comes before any draw.
  double? _result(Position position, List<String> path) {
    if (position.isCheckmate) return position.turn == config.side ? 0 : 1;
    final repeated = path.where((earlier) => earlier == path.last).length >= 3;
    return !position.hasSomeLegalMoves ||
            position.isInsufficientMaterial ||
            position.halfmoves >= 100 ||
            repeated
        ? 0.5
        : null;
  }

  /// The score for our side of [position], null when no engine gives one.
  int? _score(Position position, List<String> path) {
    final result = _result(position, path);
    if (result != null) {
      return result == 0.5
          ? 0
          : result == 1
          ? 10000
          : -10000;
    }
    final reported = world.score(position);
    if (reported == null) return null;
    return position.turn == config.side ? reported : -reported;
  }

  Solved _visit(Position at, List<String> path, int score, double reach) {
    if (++_visited > most) throw const TooLarge();
    Solved leaf(SolvedKind kind, double? value) =>
        Solved(kind: kind, fen: at.fen, score: score, value: value);

    final result = _result(at, path);
    if (result != null) return leaf(SolvedKind.ended, result);
    final ply = path.length - 1;
    final horizon = config.horizonPlies;
    if ((horizon != null && ply >= horizon) || reach < config.replyFloor) {
      return leaf(SolvedKind.horizon, expectedFrom(score));
    }
    final mine = at.turn == config.side;
    final shares = mine ? null : _replies(at);
    final steps = mine
        ? _choices(at, path)
        : shares == null
        ? null
        : _played(at, path, shares.keys);
    if (steps == null) return leaf(SolvedKind.blocked, null);
    final below = {
      for (final step in steps)
        step.uci: _visit(
          step.after,
          [...path, placementOf(step.after)],
          step.score,
          reach * (shares?[step.uci] ?? 1),
        ),
    };
    return Solved(
      kind: mine ? SolvedKind.ours : SolvedKind.theirs,
      fen: at.fen,
      score: score,
      value: _backedUp(below, shares),
      shares: shares ?? const {},
      below: below,
    );
  }

  /// The best of our moves, or the opponent's average.
  double? _backedUp(Map<String, Solved> below, Map<String, double>? shares) {
    if (below.values.any((child) => child.value == null)) return null;
    if (shares == null) {
      return below.values.map((child) => child.value!).reduce(math.max);
    }
    var sum = 0.0;
    for (final MapEntry(key: uci, value: child) in below.entries) {
      sum += shares[uci]! * child.value!;
    }
    return sum;
  }

  /// [ucis] played from [at] and scored; null when one has no score.
  List<_Step>? _played(Position at, List<String> path, Iterable<String> ucis) {
    final moves = {for (final move in legalMovesOf(at)) nameOf(at, move): move};
    final steps = <_Step>[];
    for (final uci in ucis) {
      final after = at.play(moves[uci]!);
      final score = _score(after, [...path, placementOf(after)]);
      if (score == null) return null;
      steps.add((uci: uci, after: after, score: score));
    }
    return steps;
  }

  /// Our moves at [at]: the chapter's alone, except at our first move of a
  /// shortlisted search, where they are set beside the shortlist and never
  /// cut from it; then those within the loss window.
  List<_Step>? _choices(Position at, List<String> path) {
    final legal = [for (final move in legalMovesOf(at)) nameOf(at, move)]
      ..sort();
    final named = config.pins[placementOf(at)] ?? const <String>{};
    final pinned = {
      for (final move in legalMovesOf(at))
        if (named.contains(nameOf(at, move)) || named.contains(move.uci))
          nameOf(at, move),
    };
    final first = path.length - 1 < 2;
    final count = config.maxOurMoves == null
        ? null
        : first
        ? config.rootMoves
        : config.maxOurMoves;
    if (pinned.isNotEmpty && !(first && count != null)) {
      return _withinWindow(_played(at, path, pinned));
    }
    if (count == null || legal.length <= count) {
      return _withinWindow(_played(at, path, legal));
    }
    if (world.ranks) {
      final ranked = world.ranking(at)?.take(count);
      if (ranked == null) return null;
      return _withinWindow(_played(at, path, {...ranked, ...pinned}));
    }
    // No ranking to ask: every move is scored and the best are retained.
    final scored = _withinWindow(_played(at, path, legal));
    if (scored == null) return null;
    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.uci.compareTo(b.uci);
    });
    return [
      for (final (index, step) in scored.indexed)
        if (index < count || pinned.contains(step.uci)) step,
    ];
  }

  List<_Step>? _withinWindow(List<_Step>? steps) {
    final window = config.lossLimitCp;
    if (steps == null || window == null) return steps;
    final best = steps.map((step) => step.score).reduce(math.max);
    return [
      for (final step in steps)
        if (step.score >= best - window) step,
    ];
  }

  /// The model's shares over the legal replies, cut to the likeliest and
  /// made whole again; null when it gives none of them any.
  Map<String, double>? _replies(Position at) {
    final weights = world.weights(at);
    if (weights == null) return null;
    final legal = [
      for (final move in legalMovesOf(at))
        if (weights[nameOf(at, move)] case final weight?
            when weight > 0 && weight < double.infinity)
          (nameOf(at, move), weight),
    ];
    if (legal.isEmpty) return null;
    final whole = legal.fold(0.0, (sum, reply) => sum + reply.$2);
    legal.sort((a, b) {
      final byShare = b.$2.compareTo(a.$2);
      return byShare != 0 ? byShare : a.$1.compareTo(b.$1);
    });
    final kept = <(String, double)>[];
    var covered = 0.0;
    for (final (uci, weight) in legal) {
      if (kept.isNotEmpty) {
        if (config.maxReplies case final most? when kept.length >= most) break;
        if (config.replyMass case final mass? when covered >= mass - 1e-12) {
          break;
        }
      }
      kept.add((uci, weight / whole));
      covered += weight / whole;
    }
    return {for (final (uci, share) in kept) uci: share / covered};
  }
}

/// `U(cp) = 1 / (1 + exp(-0.00368208 * cp))`, a mate score being 0 or 1.
double expectedFrom(int cp) => cp > 9000
    ? 1
    : cp < -9000
    ? 0
    : 1 / (1 + math.exp(-0.00368208 * cp));
