// The mainline book over made-up worlds: stopped anywhere, saved, and gone
// on from to a greater branching depth, it is the book built that deep at
// once; no position in it goes without a score; and its draft leaves no
// answer of it out.

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/draft_lines.dart';
import 'package:chess_auto_prep/chess/generation/mainline_book.dart';
import 'package:chess_auto_prep/chess/generation/search_config.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/search_result.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4_reader.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/gen/search_world.dart';
import '../../support/gen/tree_gen.dart' show stableHash;
import '../../support/props.dart';
import 'solved_tree.dart' show positionFrom;
import 'tree_sameness.dart';

/// A book to build in [world], branching first at [narrow] and in the end at
/// [wide] half-moves, following the replies met in [floor] of the games.
typedef _Book = ({
  SearchWorld world,
  String root,
  Side side,
  int narrow,
  int wide,
  double floor,
  int dice,
});

final Generator<_Book> _books = Generator((rand) {
  final wide = rand.between(1, 5);
  return (
    world: SearchWorld(
      seed: rand.between(0, 1 << 30),
      replies: rand.pick(ReplyStyle.values),
    ),
    root: rand.pick(worldRoots),
    side: rand.pick(Side.values),
    narrow: rand.between(0, wide),
    wide: wide,
    floor: rand.pick(const [0, 0.02, 0.1, 0.3]),
    dice: rand.between(0, 1 << 30),
  );
});

/// ChessDB in [world]: a few moves with scores, best first, some level; one
/// position in eight it does not know, unless it knows [all].
BookMoves _chessDb(SearchWorld world, Fen fen, {bool all = false}) {
  final hash = stableHash(fen.position, world.seed);
  if (!all && hash % 8 == 0) return const BookMoves([]);
  final moves = world.ranking(positionFrom(fen.value))!.take(6).toList();
  return BookMoves([
    for (final (index, uci) in moves.indexed)
      (uci: uci, cp: 60 - (index * (hash % 3)) * 10),
  ]);
}

/// The engine in [world], where ChessDB knows nothing: its first choice.
ScoredBookMove _engine(SearchWorld world, Position position) => (
  uci: world.ranking(position)!.first,
  cp: stableHash(Fen(position.fen).position, world.seed ^ 11) % 400 - 200,
);

/// Every position of [tree] that is not the end of a game.
Iterable<SearchNode> _positions(SearchNode tree) sync* {
  if (tree is! TerminalNode) yield tree;
  yield* switch (tree) {
    OurNode(:final candidates) => candidates.expand((c) => _positions(c.child)),
    OpponentNode(:final replies) => replies.expand((r) => _positions(r.child)),
    _ => const <SearchNode>[],
  };
}

/// Every position of [tree] with its half-moves from the start, [plies] on.
Iterable<(SearchNode, int)> _placed(SearchNode tree, int plies) sync* {
  yield (tree, plies);
  yield* switch (tree) {
    OurNode(:final candidates) => candidates.expand(
      (c) => _placed(c.child, plies + 1),
    ),
    OpponentNode(:final replies) => replies.expand(
      (r) => _placed(r.child, plies + 1),
    ),
    _ => const <(SearchNode, int)>[],
  };
}

/// Whether [node] is a game over the book has not looked at yet, by a mate, a
/// stalemate or the fifty moves: it needs no score.
bool _over(SearchNode node) {
  final position = positionFrom(node.fen.value);
  return position.isGameOver || position.halfmoves >= 100;
}

/// The masters' games in [world]: whole games, none at one position in three.
List<PracticeMove> _masters(SearchWorld world, Fen fen) {
  if (stableHash(fen.position, world.seed ^ 7) % 3 == 0) return const [];
  final weights = world.weights(positionFrom(fen.value)) ?? const {};
  return [
    for (final MapEntry(key: uci, value: weight) in weights.entries)
      if (weight > 0) (uci: uci, games: (weight * 4).ceil()),
  ]..sort((a, b) => b.games.compareTo(a.games));
}

Future<SearchResult> _build(
  _Book book,
  int branchPlies, {
  SearchNode? seed,
  Rand? stops,
  int linePlies = 7,
}) {
  final how = stops?.nextInt(5);
  final until = stops?.between(1, 12) ?? 0;
  var asked = 0;
  var thought = 0;
  return buildMainlineBook(
    root: positionFrom(book.root),
    config: MainlineConfig(
      side: book.side,
      branchPlies: branchPlies,
      linePlies: linePlies,
      replyFloor: book.floor,
    ),
    movesAt: (fen) async {
      asked++;
      if (how == 0 && asked > until) return const BookLost();
      if (how == 1 && asked > 1 && asked % 3 == 0) return const BookMissed();
      return _chessDb(book.world, fen, all: linePlies > 7);
    },
    practiceAt: (fen) async => _masters(book.world, fen),
    engineAt: (position) async =>
        how == 4 && ++thought >= until ? null : _engine(book.world, position),
    isCancelled: () => how == 2 && asked >= until,
    lastPly: () => how == 3 ? until : null,
    seed: seed,
  );
}

SearchNode? _treeIn(SearchResult result) => switch (result) {
  SearchComplete(:final tree) || SearchIncomplete(:final tree) => tree,
  _ => null,
};

/// [tree] saved and read back.
SearchNode _reread(SearchNode tree, Side side) {
  final config = SearchConfig(side: side, horizonPlies: 7, lossLimitCp: null);
  final text = encodeTreeV4(tree, config, complete: false);
  return (decodeTreeV4(text) as TreeDecoded).root;
}

void _expectScored(SearchNode tree) {
  for (final node in _positions(tree)) {
    expect(node.evaluated || _over(node), isTrue, reason: node.fen.value);
  }
}

void main() {
  forAllAsync(
    'a book stopped anywhere and gone on from, to a greater '
    'branching depth, is the one built that deep at once',
    _books,
    (book) async {
      final rand = Rand(book.dice);
      final whole = await _build(book, book.wide);
      expect(whole, isA<SearchComplete>());
      SearchNode? held;
      for (var stop = rand.between(1, 4); stop > 0; stop--) {
        final branch = stop == 1 ? book.wide : book.narrow;
        final stopped = _treeIn(
          await _build(book, branch, seed: held, stops: rand),
        );
        held = stopped ?? held;
        if (held != null) _expectScored(held);
        if (held != null && rand.nextBool()) held = _reread(held, book.side);
      }
      final result = await _build(book, book.wide, seed: held);
      expect(result, isA<SearchComplete>());
      expectSameTree(_treeIn(result)!, _treeIn(whole)!);
      _expectScored(_treeIn(whole)!);
    },
    runs: 120,
    // A game drawn on a line's last move, in a book paused before it looked
    // there, read back as a line ChessDB scored; and one drawn by the fifty
    // moves the book had not come to yet. Then two whose engine scored a
    // reply past the branching depth just before a pause.
    regressionSeeds: const [5000160, 806635, 4680, 707172],
  );

  forAllAsync(
    'a book gone on from at any position in it is the one built there, its '
    'lines as long',
    _books,
    (book) async {
      // Our move at a position is the first chosen there, so a book that
      // comes to one twice may hold another choice than one built from it.
      final whole = _treeIn(await _build(book, book.wide))!;
      final inside = [
        for (final (node, plies) in _placed(whole, 0))
          if (plies > 0 && (node is OurNode || node is OpponentNode))
            (node, plies),
      ];
      if (inside.isEmpty) return;
      final (node, plies) = Rand(book.dice).pick(inside);
      final there = (
        world: book.world,
        root: node.fen.value,
        side: book.side,
        narrow: book.narrow,
        wide: book.wide,
        floor: book.floor,
        dice: book.dice,
      );
      final on = await _build(
        there,
        book.wide,
        seed: withLinesReopened(node, plies: plies, linePlies: 7),
      );
      final fresh = await _build(there, book.wide);
      expect(on, isA<SearchComplete>());
      expect(
        expectedLine(_treeIn(on)!).length,
        expectedLine(_treeIn(fresh)!).length,
      );
    },
    runs: 120,
  );

  // Only a deep book has lines that are near-copies of another for most of
  // their length and still have a long end of their own.
  forAllAsync(
    'every answer in a deep book is in the draft made of it',
    _books,
    (book) async {
      // Following every reply eight deep would take all day.
      if (book.floor == 0) return;
      final built = await _build(book, 4 + book.wide, linePlies: 26);
      final tree = _treeIn(built)!;
      final lines = linesOf(tree, decided: draftDecisions(tree));
      final plan = planDraft(lines);
      if (plan.entries.length == DraftPlan.cap) return;
      final written = {
        for (final entry in plan.entries) ...[
          ...entry.line.decisions,
          for (final (_, side) in entry.sidelines) ...side.decisions,
        ],
      };
      for (final line in lines) {
        expect(written, containsAll(line.decisions));
      }
    },
    runs: 60,
  );
}
