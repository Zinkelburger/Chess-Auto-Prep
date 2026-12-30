import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/generation/mainline_book.dart';
import 'package:chess_auto_prep/chess/generation/search.dart'
    show SearchProgress;
import 'package:chess_auto_prep/chess/generation/search_config.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/search_result.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4_reader.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/chess/pv_text.dart';
import 'package:dartchess/dartchess.dart' show Position, Side;
import 'package:flutter_test/flutter_test.dart';

import 'tree_sameness.dart';

Fen after(String moves) {
  var fen = Fen.initial;
  for (final uci in moves.split(' ').where((m) => m.isNotEmpty)) {
    fen = pvMoves(fen, [uci]).single.after;
  }
  return fen;
}

String at(String moves) => after(moves).position;

/// ChessDB's scores, from the side to move: e4 best; after it c5 and e5
/// level; after 1.e4 c5 Nf3 and d4 tie and masters prefer d4.
Map<String, List<ScoredBookMove>> chessDb() => {
  at(''): [(uci: 'e2e4', cp: 30), (uci: 'd2d4', cp: 25)],
  at('e2e4'): [(uci: 'c7c5', cp: -30), (uci: 'e7e5', cp: -35)],
  at('e2e4 c7c5'): [(uci: 'g1f3', cp: 35), (uci: 'd2d4', cp: 35)],
  at('e2e4 e7e5'): [(uci: 'g1f3', cp: 40)],
  at('e2e4 c7c5 d2d4'): [(uci: 'c5d4', cp: -30)],
  at('e2e4 e7e5 g1f3'): [(uci: 'b8c6', cp: -40)],
};

Map<String, List<PracticeMove>> masters() => {
  at('e2e4'): [
    (uci: 'c7c5', games: 600),
    (uci: 'e7e5', games: 400),
    (uci: 'e7e6', games: 30),
  ],
  at('e2e4 c7c5'): [(uci: 'd2d4', games: 900), (uci: 'g1f3', games: 100)],
};

/// ChessDB's answer from [chessDb], nothing where it knows nothing.
BookAnswer known(Fen fen) => BookMoves(chessDb()[fen.position] ?? const []);

void main() {
  Future<SearchResult> build({
    Fen root = Fen.initial,
    int linePlies = 4,
    int branchPlies = 8,
    double replyFloor = 0.05,
    Map<String, Set<String>> pins = const {},
    Future<BookAnswer> Function(Fen)? movesAt,
    Map<String, List<PracticeMove>>? played,
    SearchNode? seed,
    List<SearchProgress>? progress,
    List<SearchNode>? snapshots,
    Future<ScoredBookMove?> Function(Position)? engineAt,
  }) => buildMainlineBook(
    root: positionOf(root)!,
    config: MainlineConfig(
      side: Side.white,
      linePlies: linePlies,
      branchPlies: branchPlies,
      replyFloor: replyFloor,
      pins: pins,
    ),
    movesAt: movesAt ?? (fen) async => known(fen),
    practiceAt: (fen) async => (played ?? masters())[fen.position] ?? const [],
    engineAt: engineAt,
    seed: seed,
    onProgress: progress?.add,
    onSnapshot: snapshots?.add,
  );

  /// The book stopped after ChessDB's first [answers] answers.
  Future<SearchNode> stoppedAfter(int answers) async {
    var asked = 0;
    final stopped = await build(
      movesAt: (fen) async => ++asked > answers ? const BookLost() : known(fen),
    );
    return (stopped as SearchIncomplete).tree;
  }

  test('a repetition used as a new root gets a fresh move', () async {
    final cycle = {
      at(''): 'g1f3',
      at('g1f3'): 'g8f6',
      at('g1f3 g8f6'): 'f3g1',
      at('g1f3 g8f6 f3g1'): 'f6g8',
    };
    final asked = <Fen>[];
    Future<BookAnswer> knightMove(Fen fen) async {
      asked.add(fen);
      return BookMoves([(uci: cycle[fen.position]!, cp: 0)]);
    }

    final original = await build(linePlies: 9, movesAt: knightMove, played: {});
    var node = (original as SearchComplete).tree;
    for (var turn = 0; turn < 4; turn++) {
      final reply = (node as OurNode).chosen.child as OpponentNode;
      node = reply.replies.single.child;
    }
    expect((node as TerminalNode).kind, TerminalKind.repetition);

    Future<SearchResult> fromHere({SearchNode? seed}) => build(
      root: node.fen,
      linePlies: 1,
      movesAt: knightMove,
      played: {},
      seed: seed,
    );
    final fresh = (await fromHere() as SearchComplete).tree as OurNode;
    asked.clear();
    final resumed = (await fromHere(seed: node) as SearchComplete).tree;
    expect(asked, contains(node.fen));
    final move = (resumed as OurNode).chosen;
    expect(move.move.uci, fresh.chosen.move.uci);
    expect(move.child.fen, fresh.chosen.child.fen);
  });

  test('our move is ChessDB\'s best; theirs are the masters\' replies, '
      'weighted by their games, until most of them are covered', () async {
    final tree = (await build() as SearchComplete).tree as OurNode;
    expect(tree.candidates.map((c) => c.move.san), ['e4']);
    final replies = (tree.chosen.child as OpponentNode).replies;
    expect(replies.map((r) => r.move.san), ['c5', 'e5']);
    expect(replies.map((r) => r.probability), [0.6, 0.4]);
    final sicilian = replies.first.child as OurNode;
    expect(
      sicilian.chosen.move.san,
      'd4',
      reason: 'a tie goes to the move masters played most',
    );
    final afterD4 = sicilian.chosen.child as OpponentNode;
    expect(afterD4.replies.single.move.san, 'cxd4');
    expect(
      afterD4.replies.single.probability,
      1,
      reason: 'where masters never went ChessDB\'s best is all of it',
    );
    expect(
      afterD4.replies.single.child,
      isA<HorizonNode>(),
      reason: 'the line is as long as it may be',
    );
  });

  test('past the branching depth the opponent plays what masters play most, '
      'and ChessDB\'s best where they never went', () async {
    // ChessDB would have Black answer 1.e4 with c5; masters prefer e5.
    final played = {
      at('e2e4'): const [(uci: 'e7e5', games: 690), (uci: 'c7c5', games: 190)],
    };
    List<String> replies(SearchNode tree) => [
      for (final r in ((tree as OurNode).chosen.child as OpponentNode).replies)
        r.move.san,
    ];
    final built = await build(branchPlies: 1, played: played);
    expect(replies((built as SearchComplete).tree), ['e5']);
    final off = await build(branchPlies: 1, played: {});
    expect(replies((off as SearchComplete).tree), ['c5']);
    // A book that ended with ChessDB's best takes up theirs when gone on
    // from.
    final resumed = await build(branchPlies: 1, played: played, seed: off.tree);
    expectSameTree((resumed as SearchComplete).tree, built.tree);
  });

  test('a book gone on from with a greater branching depth follows the '
      'masters\' replies that far, as one built at that depth does', () async {
    Set<String> replies(SearchNode tree) => {
      for (final r in ((tree as OurNode).chosen.child as OpponentNode).replies)
        '${r.move.san} ${r.probability}',
    };
    final narrow = (await build(branchPlies: 1) as SearchComplete).tree;
    expect(replies(narrow), {'c5 1.0'});
    final fresh = (await build(branchPlies: 2) as SearchComplete).tree;
    final asked = <String>[];
    final resumed = await build(
      branchPlies: 2,
      seed: narrow,
      movesAt: (fen) async {
        asked.add(fen.position);
        return known(fen);
      },
    );
    final tree = (resumed as SearchComplete).tree;
    expect(replies(tree), replies(fresh));
    expectSameTree(tree, fresh);
    expect(
      asked,
      isNot(contains(at('e2e4 c7c5'))),
      reason: 'the line it had is kept',
    );

    // ChessDB not answering costs the book nothing it had.
    final missed = await build(
      branchPlies: 2,
      seed: narrow,
      movesAt: (_) async => const BookMissed(),
    );
    expect((missed as SearchIncomplete).reason, StopReason.unanswered);
    expectSameTree(missed.tree, narrow);
  });

  test('a line ends where ChessDB knows nothing more', () async {
    final tree = (await build(linePlies: 10) as SearchComplete).tree as OurNode;
    final open = (tree.chosen.child as OpponentNode).replies[1].child;
    final afterNc6 =
        ((open as OurNode).chosen.child as OpponentNode).replies.single.child;
    expect(afterNc6, isA<HorizonNode>());
    expect(afterNc6.evalForUs.cp, 40, reason: 'valued by the move into it');
  });

  test('a line ChessDB knows nothing more of stays finished through a save, '
      'and a resume does not ask about it again', () async {
    // e5 is a masters' reply ChessDB does not score, and it knows nothing
    // after it either: a dead end with no score of its own.
    Future<BookAnswer> answers(Fen fen) async => switch (fen.position) {
      final p when p == at('e2e4') => const BookMoves([(uci: 'c7c5', cp: -30)]),
      final p when p == at('e2e4 e7e5') => const BookMoves([]),
      _ => known(fen),
    };
    const linePlies = 10;
    final built =
        (await build(linePlies: linePlies, movesAt: answers)) as SearchComplete;
    final saved = encodeTreeV4(
      built.tree,
      const SearchConfig(
        side: Side.white,
        horizonPlies: linePlies,
        lossLimitCp: null,
      ),
      complete: true,
    );
    final read = decodeTreeV4(saved) as TreeDecoded;
    final replies =
        ((read.root as OurNode).chosen.child as OpponentNode).replies;
    final afterCxd4 =
        ((replies.first.child as OurNode).chosen.child as OpponentNode)
            .replies
            .single
            .child;
    expect(afterCxd4, isA<HorizonNode>(), reason: 'ply 4, scored');
    expect(afterCxd4.evalForUs.cp, 30);
    final e5 = replies.firstWhere((r) => r.move.san == 'e5').child;
    expect(e5, isA<HorizonNode>(), reason: 'ply 2, never scored');
    expect(e5.evaluated, isFalse);

    final asked = <String>[];
    final resumed = await build(
      linePlies: linePlies,
      seed: read.root,
      movesAt: (fen) async {
        asked.add(fen.position);
        return answers(fen);
      },
    );
    expect(resumed, isA<SearchComplete>());
    expect(asked, isEmpty);
  });

  test('ChessDB going quiet stops the book with what it has, and a resume '
      'goes on from there', () async {
    var answers = 0;
    final stopped = await build(
      movesAt: (fen) async => ++answers > 2 ? const BookLost() : known(fen),
    );
    expect(stopped, isA<SearchIncomplete>());
    final partial = (stopped as SearchIncomplete).tree as OurNode;
    final replies = (partial.chosen.child as OpponentNode).replies;
    expect(replies.first.child, isA<FrontierNode>());
    final resumed = await build(seed: partial);
    expect(resumed, isA<SearchComplete>());
    final whole = (resumed as SearchComplete).tree as OurNode;
    final sicilian =
        (whole.chosen.child as OpponentNode).replies.first.child as OurNode;
    expect(sicilian.chosen.move.san, 'd4');
  });

  test(
    'a resume goes on level by level from the shallowest position left',
    () async {
      // Stopped after the root, 1.e4 and 1...c5: 2.d4 (three plies in) and
      // 1...e5 (two) are left to do.
      final partial = await stoppedAfter(3);
      final asked = <String>[];
      await build(
        seed: partial,
        movesAt: (fen) async {
          asked.add(fen.position);
          return asked.length > 1 ? const BookLost() : known(fen);
        },
      );
      expect(asked.first, at('e2e4 e7e5'));
    },
  );

  test('replies added to a finished book are built level by level, the '
      'likeliest first', () async {
    // Every reply to 1.e4 but c5 is new, and each line runs on from there.
    final finished = await build(branchPlies: 1, linePlies: 6);
    final asked = <Fen>[];
    await build(
      linePlies: 6,
      replyFloor: 0.01,
      seed: (finished as SearchComplete).tree,
      played: {
        at('e2e4'): const [
          (uci: 'c7c5', games: 600),
          (uci: 'e7e6', games: 100),
          (uci: 'e7e5', games: 90),
        ],
      },
      movesAt: (fen) async {
        asked.add(fen);
        return BookMoves([
          (uci: legalMovesOf(positionOf(fen)!).first.uci, cp: 0),
        ]);
      },
    );
    int ply(Fen fen) => 2 * (fen.fullMove - 1) + (fen.whiteToMove ? 0 : 1);
    final plies = asked.map(ply).toList();
    expect(plies, [...plies]..sort());
    expect(
      asked.map((fen) => fen.position).where((p) => p.contains(' w ')).take(2),
      [at('e2e4 e7e6'), at('e2e4 e7e5')],
    );
  });

  test('a resume shows the tree each time it starts a deeper level, and '
      'counts what the seed already holds', () async {
    final progress = <SearchProgress>[];
    final snapshots = <SearchNode>[];
    await build(
      seed: await stoppedAfter(3),
      progress: progress,
      snapshots: snapshots,
    );
    // The seed holds the root, e4, c5, e5 and d4; 1...e5 adds 2.Nf3.
    expect(progress.first, (nodes: 6, depth: 3));
    expect(snapshots, hasLength(2), reason: 'levels three and four');
  });

  test('a fresh book counts the root and what it adds, a level down', () async {
    final progress = <SearchProgress>[];
    await build(progress: progress);
    expect(progress.first, (nodes: 2, depth: 1));
  });

  group('the masters\' replies followed', () {
    Future<List<String>> followed(
      List<PracticeMove> replies, {
      double replyFloor = 0.01,
    }) async {
      final result = await build(
        linePlies: 2,
        replyFloor: replyFloor,
        played: {at('e2e4'): replies},
      );
      final tree = (result as SearchComplete).tree as OurNode;
      return [
        for (final r in (tree.chosen.child as OpponentNode).replies) r.move.uci,
      ];
    }

    // One reply is most of the games, as 2.Nf3 is after 1.e4 e5, and the
    // rest are still openings to have an answer to.
    const played = [
      (uci: 'e7e5', games: 880),
      (uci: 'c7c5', games: 60),
      (uci: 'e7e6', games: 40),
      (uci: 'c7c6', games: 11),
      (uci: 'd7d6', games: 9),
    ];

    test('are every one met in the share of games asked for', () async {
      expect(await followed(played), ['e7e5', 'c7c5', 'e7e6', 'c7c6']);
      expect(await followed(played, replyFloor: 0.05), ['e7e5', 'c7c5']);
    });

    test('are the most played one alone where all are rare', () async {
      expect(await followed(played, replyFloor: 0.9), ['e7e5']);
    });

    test('leave out a reply played in fewer than ten games', () async {
      expect(
        await followed(replyFloor: 0, [
          (uci: 'c7c5', games: 100),
          (uci: 'e7e5', games: 9),
        ]),
        ['c7c5'],
      );
    });

    // 1.e4 c5 (one game in ten) 2.d4 and then cxd4 or e6, half each.
    final deeper = {
      at('e2e4'): const [(uci: 'e7e5', games: 90), (uci: 'c7c5', games: 10)],
      at('e2e4 c7c5'): masters()[at('e2e4 c7c5')]!,
      at('e2e4 c7c5 d2d4'): const [
        (uci: 'c5d4', games: 50),
        (uci: 'e7e6', games: 50),
      ],
    };
    Future<SearchNode> built(double floor, {SearchNode? seed}) async {
      final result = await build(
        replyFloor: floor,
        played: deeper,
        seed: seed,
        engineAt: (_) async => (uci: 'a2a3', cp: 0),
      );
      return (result as SearchComplete).tree;
    }

    test('are counted from the start: half of a rare line\'s games are not '
        'half of all', () async {
      Set<String> third(SearchNode tree) => {
        for (final r
            in ((((tree as OurNode).chosen.child as OpponentNode).replies
                                .firstWhere((r) => r.move.san == 'c5')
                                .child
                            as OurNode)
                        .chosen
                        .child
                    as OpponentNode)
                .replies)
          r.move.san,
      };
      expect(third(await built(0.06)), {'cxd4'});
      expect(third(await built(0.05)), {'cxd4', 'e6'});
    });

    test('grow when a finished book is gone on from with rarer ones asked '
        'for', () async {
      final few = await built(0.06);
      expectSameTree(await built(0.05, seed: few), await built(0.05));
    });
  });

  test('ChessDB out of reach from the start is a failure, not an empty '
      'book', () async {
    expect(
      await build(movesAt: (_) async => const BookLost()),
      isA<EvaluationFailed>(),
    );
    expect(
      await build(movesAt: (_) async => const BookMissed()),
      isA<EvaluationFailed>(),
    );
  });

  test('a position ChessDB was slow at is asked about again, the first one '
      'too', () async {
    final slow = <String>{};
    final result = await build(
      movesAt: (fen) async =>
          slow.add(fen.position) ? const BookMissed() : known(fen),
    );
    expectSameTree(
      (result as SearchComplete).tree,
      (await build() as SearchComplete).tree,
    );
  });

  group('a position two move orders lead to', () {
    // 1. Nf3 d5 2. d4 Nf6 and 1. Nf3 Nf6 2. d4 d5.
    const orders = ['g1f3 d7d5 d2d4 g8f6', 'g1f3 g8f6 d2d4 d7d5'];
    final meeting = at(orders.first);
    final played = {
      at('g1f3'): [(uci: 'd7d5', games: 60), (uci: 'g8f6', games: 40)],
      at('g1f3 d7d5 d2d4'): [(uci: 'g8f6', games: 60)],
      at('g1f3 g8f6 d2d4'): [(uci: 'd7d5', games: 40)],
    };
    BookAnswer moves(Fen fen) => BookMoves([
      if (fen.position == at('')) (uci: 'g1f3', cp: 10),
      if (fen.position == at('g1f3')) (uci: 'd7d5', cp: -10),
      if (fen.position == at('g1f3 d7d5') || fen.position == at('g1f3 g8f6'))
        (uci: 'd2d4', cp: 10),
      if (fen.position == at('g1f3 d7d5 d2d4') ||
          fen.position == at('g1f3 g8f6 d2d4'))
        (uci: 'e7e6', cp: -10),
    ]);
    List<String> answers(SearchNode tree) {
      final found = <String>[];
      void walk(SearchNode node) {
        if (node is OurNode) {
          if (node.fen.position == meeting) found.add(node.chosen.move.uci);
          walk(node.chosen.child);
        } else if (node is OpponentNode) {
          for (final reply in node.replies) {
            walk(reply.child);
          }
        }
      }

      walk(tree);
      return found;
    }

    test('is answered with one move, though ChessDB names two it scores the '
        'same in another order each time', () async {
      var asked = 0;
      final built = await build(
        linePlies: 6,
        played: played,
        movesAt: (fen) async {
          if (fen.position != meeting) return moves(fen);
          const tied = [(uci: 'c2c4', cp: 10), (uci: 'e2e3', cp: 10)];
          return BookMoves((++asked).isOdd ? tied : [...tied.reversed]);
        },
      );
      final chosen = answers((built as SearchComplete).tree);
      expect(chosen, hasLength(2));
      expect(chosen.toSet(), hasLength(1));
    });

    test('is asked of Stockfish once', () async {
      var thought = 0;
      final built = await build(
        linePlies: 6,
        played: played,
        movesAt: (fen) async => moves(fen),
        engineAt: (_) async {
          thought++;
          return (uci: 'c2c4', cp: 10);
        },
      );
      expect(answers((built as SearchComplete).tree), ['c2c4', 'c2c4']);
      expect(thought, 1);
    });
  });

  test('ChessDB going quiet part way stops the book as incomplete, for that '
      'reason, keeping what it built', () async {
    var asked = 0;
    final result = await build(
      movesAt: (fen) async => ++asked == 1 ? known(fen) : const BookLost(),
    );
    final stopped = result as SearchIncomplete;
    expect(stopped.reason, StopReason.sourceUnavailable);
    expect((stopped.tree as OurNode).candidates.single.move.san, 'e4');
  });

  test('a masters\' reply ChessDB does not score is worth what ChessDB says '
      'of its own position, not their best move\'s score', () async {
    final tree =
        (await build(
                      linePlies: 2,
                      movesAt: (fen) async => fen.position == at('e2e4')
                          ? const BookMoves([(uci: 'c7c5', cp: -30)])
                          : known(fen),
                    )
                    as SearchComplete)
                .tree
            as OurNode;
    final replies = (tree.chosen.child as OpponentNode).replies;
    final e5 = replies.firstWhere((r) => r.move.san == 'e5');
    final c5 = replies.firstWhere((r) => r.move.san == 'c5');
    expect(e5.child.evaluated, isTrue);
    expect(e5.child.evalForUs.cp, 40);
    expect(c5.child.evalForUs.cp, 30);
  });

  group('where ChessDB knows nothing, the engine', () {
    // Masters answer 1.e4 with e5, which ChessDB neither scores nor knows.
    Future<BookAnswer> silentOnE5(Fen fen) async => switch (fen.position) {
      final p when p == at('e2e4') => const BookMoves([(uci: 'c7c5', cp: -30)]),
      final p when p.contains('/4p3/4P3/') => const BookMoves([]),
      _ => known(fen),
    };
    late List<String> asked;
    setUp(() => asked = []);

    /// Plays 2.Nf3 after 1.e4 e5 and calls it +0.80 for us.
    Future<ScoredBookMove?> engine(Position position) async {
      asked.add(Fen(position.fen).position);
      return (uci: 'g1f3', cp: 80);
    }

    SearchNode e5In(SearchNode tree) =>
        ((tree as OurNode).chosen.child as OpponentNode).replies
            .firstWhere((r) => r.move.san == 'e5')
            .child;

    test('scores a masters\' reply and gives our answer to it, once', () async {
      final built = await build(movesAt: silentOnE5, engineAt: engine);
      final tree = (built as SearchComplete).tree as OurNode;
      final e5 = e5In(tree) as OurNode;
      expect(e5.evalForUs.cp, 80);
      expect(e5.chosen.move.san, 'Nf3');
      expect(e5.valuation.value, expectedScore(const Eval(80)));
      expect(
        e5.chosen.child,
        isA<HorizonNode>(),
        reason: 'past our answer the line ends where ChessDB does',
      );
      expect(asked, [at('e2e4 e7e5')]);
    });

    test('scores a masters\' reply on a line\'s last move too', () async {
      final built = await build(
        linePlies: 2,
        movesAt: silentOnE5,
        engineAt: engine,
      );
      final e5 = e5In((built as SearchComplete).tree);
      expect(e5, isA<HorizonNode>());
      expect(e5.evalForUs.cp, 80);
    });

    test('is asked nothing while ChessDB knows the way', () async {
      await build(engineAt: engine);
      expect(asked, isEmpty);
    });

    test('answers a reply ChessDB scores but has no move against', () async {
      final built = await build(
        engineAt: engine,
        movesAt: (fen) async =>
            fen.position == at('e2e4 e7e5') ? const BookMoves([]) : known(fen),
      );
      final e5 = e5In((built as SearchComplete).tree) as OurNode;
      expect(e5.chosen.move.san, 'Nf3');
    });

    test('starts a book from a position ChessDB has never seen', () async {
      final built = await build(
        root: after('e2e4 e7e5'),
        movesAt: silentOnE5,
        engineAt: engine,
      );
      final tree = (built as SearchComplete).tree as OurNode;
      expect(tree.chosen.move.san, 'Nf3');
    });

    // Masters go on after 2.Nf3 with Nc6 and Nf6, a position ChessDB has
    // never seen either.
    final further = {
      ...masters(),
      at('e2e4 e7e5 g1f3'): [
        (uci: 'b8c6', games: 60),
        (uci: 'g8f6', games: 40),
      ],
    };
    Future<ScoredBookMove?> deeper(Position position) async {
      asked.add(Fen(position.fen).position);
      return switch (asked.last) {
        final p when p == at('e2e4 e7e5') => (uci: 'g1f3', cp: 80),
        final p when p == at('e2e4 e7e5 g1f3 b8c6') => (uci: 'f1b5', cp: 50),
        _ => (uci: 'f3e5', cp: 60),
      };
    }

    test('answers the masters\' replies after its own move too', () async {
      final built = await build(
        movesAt: silentOnE5,
        engineAt: deeper,
        played: further,
      );
      final e5 = e5In((built as SearchComplete).tree) as OurNode;
      final replies = (e5.chosen.child as OpponentNode).replies;
      expect(replies.map((r) => r.move.san), ['Nc6', 'Nf6']);
      expect(replies.map((r) => r.probability), [0.6, 0.4]);
      expect(replies.map((r) => r.child.evalForUs.cp), [50, 60]);
      expect(e5.chosen.child.evalForUs.cp, 80, reason: 'its own score stays');
    });

    test('goes on from a line that ended at its own move', () async {
      final short = await build(movesAt: silentOnE5, engineAt: deeper);
      final whole = await build(
        movesAt: silentOnE5,
        engineAt: deeper,
        played: further,
      );
      final resumed = await build(
        movesAt: silentOnE5,
        engineAt: deeper,
        played: further,
        seed: (short as SearchComplete).tree,
      );
      expectSameTree(
        (resumed as SearchComplete).tree,
        (whole as SearchComplete).tree,
      );
    });

    test('giving no answer leaves the replies there to do, never one '
        'counted as level, and a resume asks again', () async {
      final built = await build(
        movesAt: silentOnE5,
        engineAt: (_) async => null,
      );
      final incomplete = built as SearchIncomplete;
      expect(incomplete.reason, StopReason.unscored);
      final afterE4 = (incomplete.tree as OurNode).chosen.child;
      expect(afterE4, isA<FrontierNode>());
      expect(afterE4.evalForUs.cp, 30, reason: 'ChessDB\'s own score');

      final resumed = await build(
        seed: incomplete.tree,
        movesAt: silentOnE5,
        engineAt: engine,
      );
      final whole = await build(movesAt: silentOnE5, engineAt: engine);
      expectSameTree(
        (resumed as SearchComplete).tree,
        (whole as SearchComplete).tree,
      );
    });

    test('scores a dead end saved before the engine was asked', () async {
      final old = (await build(movesAt: silentOnE5) as SearchComplete).tree;
      expect(e5In(old).evaluated, isFalse);
      final resumed = await build(
        seed: old,
        movesAt: silentOnE5,
        engineAt: engine,
      );
      expect(e5In((resumed as SearchComplete).tree).evalForUs.cp, 80);
    });
  });

  test('one position ChessDB does not answer is left to do while the rest '
      'is built, and a resume asks about it again', () async {
    final result = await build(
      movesAt: (fen) async =>
          fen.position == at('e2e4 c7c5') ? const BookMissed() : known(fen),
    );
    final incomplete = result as SearchIncomplete;
    expect(incomplete.reason, StopReason.unanswered);
    final replies =
        ((incomplete.tree as OurNode).chosen.child as OpponentNode).replies;
    expect(replies.first.child, isA<FrontierNode>(), reason: 'the miss');
    expect(
      replies[1].child,
      isA<OurNode>(),
      reason: 'the line beside it is still built',
    );
    final resumed = await build(seed: incomplete.tree);
    expect(resumed, isA<SearchComplete>());
  });

  test('a run out of requests stops the book as a budget does, not as '
      'ChessDB going quiet', () async {
    var asked = 0;
    final result = await build(
      movesAt: (fen) async => ++asked > 2 ? const BookSpent() : known(fen),
    );
    final stopped = result as SearchIncomplete;
    expect(stopped.reason, StopReason.nodeBudget);
    expect((stopped.tree as OurNode).candidates.single.move.san, 'e4');
  });

  group('where the chapter already has a move the book', () {
    // The chapter answers 1.e4 c5 with 2.Nc3, which ChessDB does not score,
    // and 1.e4 e5 with 2.Nf3 as ChessDB does.
    final pins = {
      at('e2e4 c7c5'): {'b1c3'},
      at('e2e4 e7e5'): {'g1f3'},
    };
    Future<SearchNode> pinned(
      Map<String, Set<String>> pins, {
      SearchNode? seed,
    }) async {
      final result = await build(
        pins: pins,
        seed: seed,
        movesAt: (fen) async => fen.position == at('e2e4 c7c5 b1c3')
            ? const BookMoves([(uci: 'b8c6', cp: -15)])
            : known(fen),
      );
      return (result as SearchComplete).tree;
    }

    OurNode sicilian(SearchNode tree) =>
        ((tree as OurNode).chosen.child as OpponentNode).replies
                .firstWhere((r) => r.move.san == 'c5')
                .child
            as OurNode;

    test('plays it, scored by its own position', () async {
      final node = sicilian(await pinned(pins));
      expect(node.candidates.map((c) => c.move.san), ['Nc3']);
      expect(node.chosen.child.evalForUs.cp, 15);
      expect(node.evalForUs.cp, 35, reason: 'ChessDB\'s verdict stays its own');
    });

    test('changes to it when gone on from', () async {
      final before = await pinned(const {});
      expect(sicilian(before).chosen.move.san, 'd4');
      expectSameTree(await pinned(pins, seed: before), await pinned(pins));
    });

    test('ignores a move that is not legal there', () async {
      expectSameTree(
        await pinned({
          at('e2e4 c7c5'): {'e1e3'},
        }),
        await pinned(const {}),
      );
    });
  });

  group('castling, which masters spell king onto rook', () {
    // 1.e4 e5 2.Nf3 Nc6 3.Bc4 Bc5 4.O-O Nf6 5.d3, Black to move.
    const giuoco = 'e2e4 e7e5 g1f3 b8c6 f1c4 f8c5 e1h1 g8f6 d2d3';
    const played = [(uci: 'e8h8', games: 70), (uci: 'd7d6', games: 30)];
    Future<SearchResult> castle(
      List<ScoredBookMove> scored, {
      int branchPlies = 8,
      List<PracticeMove> practice = played,
    }) => buildMainlineBook(
      root: positionOf(after(giuoco))!,
      config: MainlineConfig(
        side: Side.white,
        linePlies: 1,
        branchPlies: branchPlies,
      ),
      movesAt: (fen) async =>
          BookMoves(fen.position == at(giuoco) ? scored : const []),
      practiceAt: (fen) async =>
          fen.position == at(giuoco) ? practice : const [],
    );

    test(
      'is a reply the book keeps, so the shares still add up to one',
      () async {
        final result = await castle(const [
          (uci: 'e8g8', cp: -20),
          (uci: 'd7d6', cp: -30),
        ]);
        final replies =
            ((result as SearchComplete).tree as OpponentNode).replies;
        expect(replies.map((r) => r.move.uci), ['e8g8', 'd7d6']);
        expect(replies.map((r) => r.move.san), ['O-O', 'd6']);
        expect(replies.map((r) => r.probability), [0.7, 0.3]);
        expect(
          replies.fold(0.0, (sum, r) => sum + r.probability),
          closeTo(1, 1e-9),
        );
        expect(
          replies.first.child.evalForUs.cp,
          20,
          reason: 'ChessDB scores castling under its own spelling',
        );
      },
    );

    test('counts its masters\' games when ChessDB scores it level with '
        'another move', () async {
      final result = await castle(const [
        (uci: 'd7d6', cp: -20),
        (uci: 'e8g8', cp: -20),
      ], branchPlies: 0);
      final replies = ((result as SearchComplete).tree as OpponentNode).replies;
      expect(replies.single.move.uci, 'e8g8');
    });

    test('adds up its games under both spellings and gives an illegal move '
        'no share', () async {
      final result = await castle(
        const [(uci: 'e8g8', cp: -20), (uci: 'd7d6', cp: -30)],
        practice: const [
          (uci: 'e8h8', games: 60),
          (uci: 'd7d6', games: 30),
          (uci: 'e8g8', games: 10),
          (uci: 'e8e6', games: 10),
        ],
      );
      final replies = ((result as SearchComplete).tree as OpponentNode).replies;
      expect(replies.map((r) => r.move.uci), ['e8g8', 'd7d6']);
      expect(replies.first.probability, closeTo(0.7, 1e-9));
      expect(replies.last.probability, closeTo(0.3, 1e-9));
    });
  });
}
