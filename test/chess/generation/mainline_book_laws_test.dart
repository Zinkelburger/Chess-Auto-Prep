// The mainline book over made-up worlds: stopped anywhere, saved, and gone
// on from to a greater branching depth, it is the book built that deep at
// once; and no position in it goes without a score.

import 'package:chess_auto_prep/chess/fen.dart';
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
/// position in eight it does not know.
BookMoves _chessDb(SearchWorld world, Fen fen) {
  final hash = stableHash(fen.position, world.seed);
  if (hash % 8 == 0) return const BookMoves([]);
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

/// Whether [node] is a game over the book has not looked at yet, by a mate, a
/// stalemate or the fifty moves: it needs no score.
bool _over(SearchNode node) {
  final position = positionFrom(node.fen.value);
  return position.isGameOver || position.halfmoves >= 100;
}

/// The masters' games in [world]: whole games, none at one position in three.
List<PlayedMove> _masters(SearchWorld world, Fen fen) {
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
      linePlies: 7,
      replyFloor: book.floor,
    ),
    movesAt: (fen) async {
      asked++;
      if (how == 0 && asked > until) return const BookLost();
      if (how == 1 && asked > 1 && asked % 3 == 0) return const BookMissed();
      return _chessDb(book.world, fen);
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
    // moves the book had not come to yet.
    regressionSeeds: const [5000160, 806635],
  );
}
