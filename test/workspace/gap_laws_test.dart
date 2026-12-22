/// The laws of the gap walk and the position index, over random small
/// repertoires that transpose, against a count made the long way round: every
/// path of the tree on its own, multiplied out from the start.
///
/// G1 the gaps are exactly the positions a naive look finds, most reached
/// first; G2 covered is a share, and what the gaps leave when the chapter
/// has one move of ours everywhere; G3 a position the repertoire answers is
/// never a gap; B1 the index answers every position with the moves and line
/// counts a naive count gives. `CAP_PROP_RUNS` and `CAP_PROP_SEED` soak or
/// replay any of them.
library;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/chess/repertoire_index.dart';
import 'package:chess_auto_prep/workspace/book/gap_walk.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/gen/repertoire_gen.dart';
import '../support/gen/tree_gen.dart';
import '../support/props.dart';

/// A repertoire, another chapter beside it, and a model of the opponent.
final class GapCase {
  const GapCase(this.chapter, this.other, this.seed, this.floor);

  final RepertoireSpec chapter;
  final RepertoireSpec? other;

  /// Which moves the model plays where, and how often.
  final int seed;
  final double floor;

  @override
  String toString() => 'seed $seed, floor $floor\n$chapter\nbeside\n$other';
}

final Generator<GapCase> gapCases = Generator(
  (r) {
    final chapter = _looping.sample(r);
    // Beside it now and then the same lines, which it stops short of: what
    // answers where this one ends.
    final stopsShort = r.chance(30);
    return GapCase(
      stopsShort ? _shortened(r, chapter) : chapter,
      stopsShort
          ? chapter
          : r.chance(30)
          ? repertoires.sample(r)
          : null,
      r.nextInt(1 << 20),
      r.pick(const [0.5, 0.2, 0.05, 0.01]),
    );
  },
  shrinker: (c) sync* {
    if (c.other != null) yield GapCase(c.chapter, null, c.seed, c.floor);
    for (final chapter in repertoires.shrink(c.chapter)) {
      yield GapCase(chapter, c.other, c.seed, c.floor);
    }
  },
);

/// [repertoires], now and then with a line that goes round to where it
/// started and plays its first moves again.
final Generator<RepertoireSpec> _looping = Generator((r) {
  final spec = repertoires.sample(r);
  if (!r.chance(25)) return spec;
  final round = 'Nf3 Nf6 Ng1 Ng8 Nf3 Nf6 Ng1 Ng8 Nf3 Nf6 e3'.split(' ');
  return RepertoireSpec(spec.side, [
    LineSpec(start: null, sans: round.take(r.between(3, 11)).toList()),
    for (final line in spec.lines)
      if (line.start == null) line,
  ]);
}, shrinker: repertoires.shrink);

RepertoireSpec _shortened(Rand r, RepertoireSpec spec) => RepertoireSpec(
  spec.side,
  [for (final line in spec.lines) line.take(r.between(1, line.sans.length))],
);

GameTree _tree(RepertoireSpec spec) =>
    parseChapter(name: 'Main', text: spec.render()).tree;

/// The model's answer at [fen]: a few of its moves, the chapter's first
/// among them often enough, or null for one position in twenty.
Map<String, double>? _shares(Fen fen, int seed) {
  final r = Rand(stableHash(fen.position, seed));
  if (r.chance(5)) return null;
  final moves = legalMovesOf(positionOf(fen)!)
    ..sort((a, b) => a.uci.compareTo(b.uci));
  if (moves.isEmpty) return const {};
  final weights = <String, int>{
    for (var i = r.between(1, 4); i > 0; i--)
      (r.chance(60) ? moves[r.nextInt(3) % moves.length] : r.pick(moves)).uci: r
          .between(1, 10),
  };
  final total = weights.values.fold(0, (sum, weight) => sum + weight);
  return weights.map((uci, weight) => MapEntry(uci, weight / total));
}

typedef _Naive = ({Map<String, double> gaps, bool unknown});

/// The gaps of [tree], by the moves that lead to each, each path worked out
/// from the start on its own.
_Naive _naiveGaps(GapCase c, GameTree tree, Side side, Set<String> answered) {
  final gaps = <String, double>{};
  var unknown = false;
  for (final path in _paths(tree.children, const NodePath.root())) {
    final line = tree.lineTo(path).toList();
    final reach = _reachOf(c, tree, line, side);
    if (reach == null || reach < c.floor) continue;
    final fen = line.isEmpty ? tree.rootFen : line.last.fen;
    if (_over(tree, line)) continue;
    final sans = line.map((node) => node.san).join(' ');
    final children = line.isEmpty ? tree.children : line.last.children;
    if (_ours(fen, side)) {
      if (children.isEmpty && !answered.contains(fen.position)) {
        gaps[sans] = reach;
      }
      continue;
    }
    final shares = _shares(fen, c.seed);
    if (shares == null) {
      unknown = true;
      continue;
    }
    for (final MapEntry(key: uci, value: share) in shares.entries) {
      if (reach * share < c.floor) continue;
      if (children.any((node) => node.uci == uci)) continue;
      final next = moveNode(fen, Move.parse(uci)!)!;
      if (answered.contains(next.fen.position)) continue;
      if (_over(tree, [...line, next])) continue;
      gaps['$sans ${next.san}'.trim()] = reach * share;
    }
  }
  return (gaps: gaps, unknown: unknown);
}

/// How often a game comes down [line], or null when it stops on the way: the
/// game is over there, the model cannot say, or it never plays the move.
double? _reachOf(GapCase c, GameTree tree, List<MoveNode> line, Side side) {
  var reach = 1.0;
  for (var ply = 0; ply < line.length; ply++) {
    final before = ply == 0 ? tree.rootFen : line[ply - 1].fen;
    if (reach < c.floor || _over(tree, line.sublist(0, ply))) return null;
    if (_ours(before, side)) continue;
    final share = _shares(before, c.seed)?[line[ply].uci];
    if (share == null) return null;
    reach *= share;
  }
  return reach;
}

/// Whether the game is over after [line], a third repetition included.
bool _over(GameTree tree, List<MoveNode> line) {
  final fens = [tree.rootFen, ...line.map((node) => node.fen)];
  final position = positionOf(fens.last)!;
  final seen = fens.where((fen) => fen.position == fens.last.position);
  return position.isGameOver || position.halfmoves >= 100 || seen.length >= 3;
}

bool _ours(Fen fen, Side side) => fen.whiteToMove == (side == Side.white);

List<NodePath> _paths(List<MoveNode> nodes, NodePath at) => [
  at,
  for (final (index, node) in nodes.indexed)
    ..._paths(node.children, at.child(index)),
];

Iterable<List<MoveNode>> _lines(List<MoveNode> nodes) sync* {
  for (final node in nodes) {
    if (node.children.isEmpty) yield [node];
    for (final rest in _lines(node.children)) {
      yield [node, ...rest];
    }
  }
}

void main() {
  forAllAsync('G1-G3 the gap walk against every path on its own', gapCases, (
    c,
  ) async {
    final tree = _tree(c.chapter);
    final side = c.chapter.side;
    final answered = {
      ...answeredPositions(tree, side),
      if (c.other case final other?) ...answeredPositions(_tree(other), side),
    };
    final walk = (await walkGaps(
      tree: tree,
      side: side,
      floor: c.floor,
      shares: (fen) async => _shares(fen, c.seed),
      overtaken: () => false,
      elsewhere: {for (final position in answered) position: 'x'},
    ))!;
    final naive = _naiveGaps(c, tree, side, answered);
    final found = <String, double>{};
    for (final gap in walk.gaps) {
      final sans = tree.lineTo(gap.at).map((node) => node.san).join(' ');
      switch (gap) {
        case MissingReply(:final san):
          found['$sans $san'.trim()] = gap.reach;
        case DeadEnd():
          found[sans] = gap.reach;
          expect(answered, isNot(contains(tree.fenAt(gap.at).position)));
      }
    }
    expect(found, hasLength(walk.gaps.length), reason: 'a gap twice');
    expect(found.keys.toSet(), naive.gaps.keys.toSet(), reason: 'G1');
    for (final MapEntry(key: sans, value: reach) in found.entries) {
      expect(reach, closeTo(naive.gaps[sans]!, 1e-9), reason: sans);
    }
    for (var i = 1; i < walk.gaps.length; i++) {
      expect(walk.gaps[i - 1].reach >= walk.gaps[i].reach, isTrue);
    }
    expect(walk.positionsUnanswered > 0, naive.unknown);
    _checkCovered(walk, tree, side);
  });

  forAll('B1 the index against a naive count', _looping, (spec) {
    final tree = _tree(spec);
    final index = RepertoireIndex.of(tree, spec.side);
    // Every position, each move from it, and the lines that play it there.
    final counts = <String, Map<String, int>>{tree.rootFen.position: {}};
    for (final line in _lines(tree.children)) {
      final played = <(String, String)>{};
      var fen = tree.rootFen;
      for (final node in line) {
        played.add((fen.position, node.uci));
        fen = node.fen;
        counts.putIfAbsent(fen.position, () => {});
      }
      for (final (position, uci) in played) {
        final here = counts[position]!;
        here[uci] = (here[uci] ?? 0) + 1;
      }
    }
    for (final MapEntry(key: position, value: moves) in counts.entries) {
      final got = index.movesAt(position);
      expect(
        got?.map((uci, move) => MapEntry(uci, move.lines)),
        moves,
        reason: position,
      );
      for (final move in got!.values) {
        final at = pathOfSans(tree, move.sans)!;
        expect(tree.fenAt(at).position, move.node.fen.position);
        expect(tree.fenAt(at.parent).position, position);
      }
      if (index.into(position) case final into?) {
        expect(tree.fenAt(pathOfSans(tree, into.sans)!).position, position);
      } else {
        expect(position, tree.rootFen.position);
      }
    }
  });
}

/// G2: a share, which is everything the gaps do not take when no choice of
/// ours sets two of them against each other, and never less than that.
void _checkCovered(GapWalk walk, GameTree tree, Side side) {
  expect(walk.covered, inInclusiveRange(0, 1));
  final missing = walk.gaps.fold(0.0, (sum, gap) => sum + gap.reach);
  final oneChoice = _paths(tree.children, const NodePath.root()).every((path) {
    final children = tree.nodeAt(path)?.children ?? tree.children;
    return children.length < 2 || !_ours(tree.fenAt(path), side);
  });
  if (oneChoice) {
    expect(walk.covered, closeTo(1 - missing, 1e-9));
  } else {
    expect(walk.covered, greaterThanOrEqualTo(1 - missing - 1e-9));
  }
  expect(walk.covered < 1 - 1e-9, walk.gaps.isNotEmpty);
}
