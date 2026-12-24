/// The laws of the gap walk and the position index, over random small
/// repertoires that transpose, against a count made the long way round: every
/// position's reach raised until nothing raises it further.
///
/// G1 the walk goes to the positions a naive look reaches, as often, and its
/// gaps are the ones neither chapter answers; G2 covered at every position is
/// what the positions after its moves make it; G3 it is all of it exactly
/// where no gap is ahead; B1 the index answers every position with the moves and line
/// counts a naive count gives. `CAP_PROP_RUNS` and `CAP_PROP_SEED` soak or
/// replay any of them.
library;

import 'dart:math' as math;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/chess/repertoire_index.dart';
import 'package:chess_auto_prep/workspace/book/gap_walk.dart';
import 'package:chess_auto_prep/workspace/book/walked_book.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/gen/repertoire_gen.dart';
import '../support/gen/tree_gen.dart';
import '../support/props.dart';
import '../support/session_fixture.dart' show chapterRef;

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

/// Every position the two trees hold, with the moves written there.
Map<String, Map<String, Fen>> _written(GameTree tree) {
  final moves = <String, Map<String, Fen>>{};
  void visit(Fen fen, List<MoveNode> children) {
    final here = moves[fen.position] ??= {};
    for (final child in children) {
      here[child.uci] = child.fen;
      visit(child.fen, child.children);
    }
  }

  visit(tree.rootFen, tree.children);
  return moves;
}

/// What can come after [fen], each with its share: one for a move of ours,
/// from the open chapter where it has any; null when the model cannot say.
Map<Fen, double>? _after(
  GapCase c,
  Map<String, Map<String, Fen>> own,
  Map<String, Map<String, Fen>> other,
  Fen fen,
) {
  if (_ours(fen, c.chapter.side)) {
    final here = own[fen.position] ?? const {};
    final moves = here.isEmpty ? other[fen.position] ?? const {} : here;
    if (moves.isNotEmpty) return {for (final after in moves.values) after: 1};
    final position = positionOf(fen)!;
    // By another order of moves: any move that comes to a written position.
    return {
      for (final move in legalMovesOf(position))
        if (moveNode(fen, move)!.fen case final after
            when own.containsKey(after.position) ||
                other.containsKey(after.position))
          after: 1,
    };
  }
  if (positionOf(fen)!.isGameOver) return const {};
  return _shares(
    fen,
    c.seed,
  )?.map((uci, share) => MapEntry(moveNode(fen, Move.parse(uci)!)!.fen, share));
}

/// How often each position comes up, by the likeliest way there.
Map<String, (Fen, double)> _reached(
  GapCase c,
  Fen root,
  Map<Fen, double>? Function(Fen fen) after,
) {
  final reached = {root.position: (root, 1.0)};
  for (var raised = true; raised;) {
    raised = false;
    for (final (fen, reach) in reached.values.toList()) {
      for (final MapEntry(key: next, value: share)
          in (after(fen) ?? const <Fen, double>{}).entries) {
        final onward = reach * share;
        if (onward < c.floor) continue;
        if (onward <= (reached[next.position]?.$2 ?? 0)) continue;
        reached[next.position] = (next, onward);
        raised = true;
      }
    }
  }
  return reached;
}

bool _ours(Fen fen, Side side) => fen.whiteToMove == (side == Side.white);

Iterable<List<MoveNode>> _lines(List<MoveNode> nodes) sync* {
  for (final node in nodes) {
    if (node.children.isEmpty) yield [node];
    for (final rest in _lines(node.children)) {
      yield [node, ...rest];
    }
  }
}

void main() {
  forAllAsync(
    'G1-G3 the gap walk against every position on its own',
    gapCases,
    (c) async {
      final tree = _tree(c.chapter);
      final side = c.chapter.side;
      final beside = switch (c.other) {
        final other? when other.side == side => _tree(other),
        _ => null,
      };
      final own = _written(tree);
      final other = beside == null
          ? const <String, Map<String, Fen>>{}
          : _written(beside);
      Map<Fen, double>? after(Fen fen) => _after(c, own, other, fen);

      final walk = (await walkGaps(
        root: tree.rootFen,
        book: WalkedBook(
          open: RepertoireIndex.of(tree, side),
          others: [
            if (beside != null)
              (chapterRef('Mine', 'Beside'), RepertoireIndex.of(beside, side)),
          ],
        ),
        side: side,
        floor: c.floor,
        shares: (fen) async => _shares(fen, c.seed),
        overtaken: () => false,
      ))!;

      final naive = _reached(c, tree.rootFen, after);
      var unknown = false;
      for (final MapEntry(key: position, value: (fen, reach))
          in naive.entries) {
        expect(walk.reachOf(position), closeTo(reach, 1e-9), reason: position);
        final next = after(fen);
        if (next == null) unknown = true;
        final gap =
            _ours(fen, side) && next!.isEmpty && !positionOf(fen)!.isGameOver;
        expect(walk.gapAt(position) != null, gap, reason: 'G1 $position');
        if (walk.gapAt(position) case final found?) {
          final held = own.containsKey(position) || other.containsKey(position);
          expect(found, held ? isA<DeadEnd>() : isA<MissingReply>());
          expect(found.unanswered, position);
          expect(found.reach, closeTo(reach, 1e-9));
        }
        _checkCovered(walk, fen, reach, next, c, own);
      }
      expect(walk.reached, hasLength(naive.length));
      expect(walk.positionsUnanswered > 0, unknown);
      for (var i = 1; i < walk.gaps.length; i++) {
        expect(walk.gaps[i - 1].reach >= walk.gaps[i].reach, isTrue);
      }
    },
  );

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

/// G2 and G3 at [fen], which [next] can follow.
void _checkCovered(
  GapWalk walk,
  Fen fen,
  double reach,
  Map<Fen, double>? next,
  GapCase c,
  Map<String, Map<String, Fen>> own,
) {
  final position = fen.position;
  final covered = walk.coveredAt(position);
  if (next == null) return expect(covered, isNull);
  final gap = walk.gapAt(position) != null;
  if (covered != null) {
    expect(covered, inInclusiveRange(0, 1));
    final ahead = walk.gapsFrom(position);
    expect(ahead.toSet(), hasLength(ahead.length), reason: 'a gap twice');
    expect(covered > 1 - 1e-6, ahead.isEmpty, reason: 'G3 $position');
  }
  final after = [
    for (final MapEntry(key: fen, value: share) in next.entries)
      if (reach * share >= c.floor) (walk.coveredAt(fen.position), share),
  ];
  if (gap || after.isEmpty) return expect(covered, gap ? 0 : 1);
  final all = [for (final (covered, _) in after) covered];
  final ours = _ours(fen, c.chapter.side);
  if (ours && (own[position]?.isEmpty ?? true)) {
    // The rest of the book is there to choose from: the best counts.
    final known = all.nonNulls;
    if (known.isEmpty) return expect(covered, isNull);
    return expect(covered, closeTo(known.reduce(math.max), 1e-6));
  }
  if (all.contains(null)) return expect(covered, isNull);
  final expected = ours
      ? all.nonNulls.reduce(math.min)
      : 1 - after.fold(0.0, (sum, a) => sum + a.$2 * (1 - a.$1!));
  expect(covered, closeTo(expected, 1e-6), reason: 'G2 $position');
}
