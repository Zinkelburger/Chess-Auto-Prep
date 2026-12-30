import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/generation/played_policy.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/search_opponents.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:dartchess/dartchess.dart' show Position, Side;
import 'package:flutter_test/flutter_test.dart';

import '../chess/generation/scripted_sources.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_explorer.dart';
import '../support/scripted_policy.dart';
import '../support/session_fixture.dart';

/// White king and pawn against a bare king: few moves, so a run is small.
const kingAndPawn = '4k3/8/8/8/8/8/4P3/4K3 w - - 0 1';

/// White may castle either way; Black to move in the mirror.
const castles = 'r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1';

/// A model that counts what it is asked and answers with [weights] as they
/// are, summing to whatever they sum to.
final class _Model implements OpponentPolicy {
  _Model(this.weights);

  final Map<String, double> weights;
  final asked = <String>[];

  @override
  Future<PolicyResult> policyFor(Position position) async {
    asked.add(position.fen);
    return PolicyFound(Policy(weights));
  }
}

double _sum(Iterable<double> shares) => shares.fold(0, (a, b) => a + b);

Map<String, double>? _shares(PolicyResult result, Position position) =>
    (result as PolicyFound).policy.sharesOver(
      legalMovesOf(position).map((move) => move.uci),
    );

/// Every opponent position under [node], with the shares of its replies.
Iterable<List<double>> _replyShares(SearchNode node) sync* {
  switch (node) {
    case OurNode(:final candidates):
      for (final c in candidates) {
        yield* _replyShares(c.child);
      }
    case OpponentNode(:final replies):
      yield [for (final r in replies) r.probability];
      for (final r in replies) {
        yield* _replyShares(r.child);
      }
    default:
  }
}

void main() {
  final afterE4 = afterUci(positionOf(kingAndPawn), 'e2e4');

  test('games become shares of one: an illegal move takes none, and the two '
      'spellings of castling are one move', () {
    final played = playedPolicy(afterE4, const [
      (uci: 'e8d8', games: 60),
      (uci: 'e8f7', games: 30),
      (uci: 'a1a1', games: 10),
    ]);
    expect(played.games, 90, reason: 'the illegal move is not a game here');
    final shares = played.policy.sharesOver(
      legalMovesOf(afterE4).map((move) => move.uci),
    )!;
    expect(shares['e8d8'], closeTo(2 / 3, 1e-12));
    expect(shares['e8f7'], closeTo(1 / 3, 1e-12));
    expect(_sum(shares.values), closeTo(1, 1e-12));

    final castling = playedPolicy(positionOf(castles), const [
      (uci: 'e1h1', games: 5),
      (uci: 'e1g1', games: 15),
      (uci: 'e1c1', games: 20),
    ]);
    expect(castling.games, 40);
    expect(castling.policy.weights, hasLength(2));
    expect(castling.policy.weights.values, containsAll([20.0, 20.0]));
  });

  group('a database as the opponent', () {
    PlayedAt table(Map<String, List<({String uci, int games})>> byFen) =>
        (fen) async => PlayedFound(byFen[fen.value] ?? const []);

    test('answers where it has the games, and leaves a position with fewer '
        'to Maia whole; either way the shares sum to one', () async {
      final afterE3 = afterUci(positionOf(kingAndPawn), 'e2e3');
      // A model whose weights sum to three, and one that sums to a fiftieth.
      for (final weights in [
        {'e8d8': 2.0, 'e8f7': 1.0},
        {'e8d8': 0.015, 'e8f7': 0.005},
      ]) {
        final model = _Model(weights);
        final opponent = DatabaseOpponent(
          name: 'Lichess masters',
          played: table({
            afterE4.fen: const [
              (uci: 'e8d8', games: 70),
              (uci: 'e8f7', games: 30),
            ],
            afterE3.fen: const [(uci: 'e8e7', games: 9)],
          }),
          fallback: model,
          fallbackUnder: 10,
        );
        final games = await opponent.policyFor(afterE4);
        expect((games as PolicyFound).from, RepliesFrom.games);
        final fromGames = _shares(games, afterE4)!;
        expect(fromGames, {'e8d8': 0.7, 'e8f7': 0.3});
        expect(model.asked, isEmpty);
        final maia = await opponent.policyFor(afterE3);
        expect((maia as PolicyFound).from, RepliesFrom.maia);
        final fromMaia = _shares(maia, afterE3)!;
        expect(model.asked, [afterE3.fen]);
        expect(fromMaia.keys, isNot(contains('e8e7')), reason: 'not blended');
        expect(
          fromMaia['e8d8'],
          closeTo(weights['e8d8']! / _sum(weights.values), 1e-12),
        );
        expect(_sum(fromMaia.values), closeTo(1, 1e-12));
      }
    });

    test('with no fallback answers from any game and stops where it has '
        'none; a database that cannot be asked stops it too', () async {
      final model = _Model({'e8d8': 1});
      final sparse = DatabaseOpponent(
        name: 'TWIC games',
        played: table({
          afterE4.fen: const [(uci: 'e8d8', games: 1)],
        }),
      );
      expect(_shares(await sparse.policyFor(afterE4), afterE4), {'e8d8': 1.0});
      final root = positionOf(kingAndPawn);
      expect(
        (await sparse.policyFor(root) as PolicyUnavailable).reason,
        'TWIC games has no games at this position',
      );
      final offline = DatabaseOpponent(
        name: 'Lichess masters',
        played: (_) async => const PlayedUnavailable('No connection.'),
        fallback: model,
        fallbackUnder: 10,
      );
      expect(
        (await offline.policyFor(afterE4) as PolicyUnavailable).reason,
        'No connection.',
      );
      expect(model.asked, isEmpty, reason: 'offline is not few games');
    });

    test(
      'past the moves the TWIC table holds, says that is where it stops',
      () async {
        final book = ScriptedBook(
          present: true,
          answer: (_, _) => const BookFound(ExplorerAnswer.empty),
        );
        // An opponent asks about a position once, whatever its clocks, so each
        // question here is put to a new one.
        Future<String> said(String clocks) async =>
            (await DatabaseOpponent(
                      name: 'TWIC games',
                      played: twicPlayed(book),
                    ).policyFor(
                      positionOf('4k3/8/8/8/8/8/4P3/4K3 b - - $clocks'),
                    )
                    as PolicyUnavailable)
                .reason;
        expect(await said('0 15'), 'TWIC games has no games at this position');
        expect(await said('0 16'), 'The TWIC table stops at move 15');
      },
    );

    test('asks about a position once', () async {
      final asked = <Fen>[];
      final opponent = DatabaseOpponent(
        name: 'TWIC games',
        played: (fen) async {
          asked.add(fen);
          return const PlayedFound([(uci: 'e8d8', games: 3)]);
        },
      );
      await Future.wait([
        opponent.policyFor(afterE4),
        opponent.policyFor(afterE4),
      ]);
      expect(asked, hasLength(1));
    });
  });

  test('a search over a database with Maia behind it gives every opponent '
      'position replies that sum to one', () async {
    final fixture = await openSession('[Event "x"]\n[Result "*"]\n\n*\n');
    final analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    addTearDown(fixture.dispose);
    addTearDown(analysis.dispose);
    await fixture.session.showAnalysisBoard(
      analysisBoard(side: Side.white, root: const Fen(kingAndPawn)),
    );
    final model = _Model({'e8d8': 2.0, 'e8f7': 1.0, 'e8e7': 0.5});
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: DatabaseOpponent(
          name: 'Lichess masters',
          played: (fen) async => PlayedFound(
            fen.value == afterE4.fen
                ? const [(uci: 'e8d8', games: 70), (uci: 'e8f7', games: 30)]
                : const [(uci: 'e8d8', games: 2)],
          ),
          fallback: model,
          fallbackUnder: 10,
        ),
        release: () async {},
      ),
    );
    addTearDown(search.dispose);
    await search.start(
      const SearchRequest(elo: 2200, depthPlies: 4, rootMoves: 6),
    );
    expect(search.state, isA<SearchDone>());
    final nodes = _replyShares(search.found!.tree).toList();
    expect(nodes.length, greaterThan(2));
    expect(model.asked, isNotEmpty, reason: 'some positions fell to Maia');
    for (final shares in nodes) {
      expect(_sum(shares), closeTo(1, 1e-9));
      expect(shares.every((share) => share > 0 && share <= 1), isTrue);
    }
  });

  test('a database that cannot answer stops the run and says why in its own '
      'words; what was built is kept', () async {
    final fixture = await openSession('[Event "x"]\n[Result "*"]\n\n*\n');
    final analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    addTearDown(fixture.dispose);
    addTearDown(analysis.dispose);
    await fixture.session.showAnalysisBoard(
      analysisBoard(side: Side.white, root: const Fen(kingAndPawn)),
    );
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: DatabaseOpponent(
          name: 'Lichess masters',
          played: (_) async =>
              const PlayedUnavailable('Lichess is rate-limiting requests.'),
        ),
        release: () async {},
      ),
    );
    addTearDown(search.dispose);
    await search.start(
      const SearchRequest(
        elo: 2200,
        depthPlies: 3,
        replies: ReplySource.masters,
      ),
    );
    final done = search.state as SearchDone;
    expect(done.complete, isFalse);
    expect(done.stoppedBy, 'Lichess is rate-limiting requests.');
    expect(search.found?.tree, isA<OurNode>(), reason: 'the first moves kept');
  });

  test('a request names its opponent so a saved search is never continued '
      'from another', () {
    const maia = SearchRequest(elo: 2200);
    const masters = SearchRequest(
      elo: 2200,
      replies: ReplySource.masters,
      fallbackUnder: 10,
    );
    const strict = SearchRequest(elo: 2200, replies: ReplySource.masters);
    expect(maia.replyKey, 'maia');
    expect(masters.replyKey, 'masters+maia<10');
    expect(strict.replyKey, 'masters');
    const dsc = SearchRequest(elo: 2200, model: OpponentModel.dsc);
    const mastersDsc = SearchRequest(
      elo: 2200,
      model: OpponentModel.dsc,
      replies: ReplySource.masters,
      fallbackUnder: 10,
    );
    expect(dsc.replyKey, 'dsc');
    expect(mastersDsc.replyKey, 'masters+dsc<10');
    expect(dsc.compatibleWith(maia), isFalse);
    expect(mastersDsc.compatibleWith(masters), isFalse);
    expect(
      const SearchRequest(
        elo: 2200,
        model: OpponentModel.dsc,
        replies: ReplySource.masters,
      ).compatibleWith(strict),
      isTrue,
      reason: 'with no fallback the model is never asked',
    );
    expect(
      const SearchRequest(elo: 2200, replies: ReplySource.lichess).replyKey,
      startsWith('lichess:Blitz,Rapid,Classical:'),
    );
    expect(maia.compatibleWith(masters), isFalse);
    expect(masters.compatibleWith(strict), isFalse);
    expect(
      const SearchRequest(elo: 2200, fallbackUnder: 10).compatibleWith(maia),
      isTrue,
      reason: 'Maia has nothing to fall back to',
    );
  });

  group('the opponent a request names', () {
    final start = positionOf(
      'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
    );
    late ScriptedBook book;
    setUp(() {
      // 300 games at the start, none anywhere else.
      book = ScriptedBook(
        present: true,
        answer: (fen, _) => BookFound(
          fen.position == Fen(start.fen).position
              ? startAnswer
              : ExplorerAnswer.empty,
        ),
      );
    });

    OpponentPolicy twicWith(int? fallbackUnder) => opponentFor(
      SearchRequest(
        elo: 1500,
        replies: ReplySource.twic,
        fallbackUnder: fallbackUnder,
      ),
      models: const OpponentModels.same(_Maia({'g1f3': 1})),
      explorer: ScriptedExplorerApi(),
      book: book,
    );

    test('leaves a position with fewer games than asked to Maia, and takes '
        'the games from exactly that many', () async {
      final few = await twicWith(301).policyFor(start);
      expect((few as PolicyFound).from, RepliesFrom.maia);
      final enough = await twicWith(300).policyFor(start);
      expect((enough as PolicyFound).from, RepliesFrom.games);
    });

    test(
      'asks the model the request names, alone or behind the games',
      () async {
        const models = EachModel(
          maia: _Maia({'g1f3': 1}),
          dsc: _Maia({'c2c4': 1}),
        );
        Future<Iterable<String>> replies(SearchRequest request) async {
          final found =
              await opponentFor(
                    request,
                    models: models,
                    explorer: ScriptedExplorerApi(),
                    book: book,
                  ).policyFor(start)
                  as PolicyFound;
          return found.policy.weights.keys;
        }

        expect(await replies(const SearchRequest(elo: 1500)), ['g1f3']);
        expect(
          await replies(
            const SearchRequest(elo: 1500, model: OpponentModel.dsc),
          ),
          ['c2c4'],
        );
        expect(
          await replies(
            const SearchRequest(
              elo: 1500,
              model: OpponentModel.dsc,
              replies: ReplySource.twic,
              fallbackUnder: 301,
            ),
          ),
          ['c2c4'],
        );
      },
    );

    test(
      'with no fallback asked for, stops where the games have none',
      () async {
        final opponent = twicWith(null);
        expect(
          (await opponent.policyFor(start) as PolicyFound).from,
          RepliesFrom.games,
        );
        final afterE4 = afterUci(start, 'e2e4');
        expect(await opponent.policyFor(afterE4), isA<PolicyUnavailable>());
      },
    );

    test('counts every game on this machine, over the board or not', () async {
      await twicWith(null).policyFor(start);
      expect(book.asked.single.$2, isFalse);
      final masters = await MastersPlayed(book).at(Fen(start.fen));
      expect(masters.map((move) => move.uci), ['e2e4', 'd2d4']);
      expect(book.asked.last.$2, isFalse);
      book.answer = (_, _) => const BookAbsent();
      expect(await MastersPlayed(book).at(Fen(start.fen)), isEmpty);
    });
  });

  test('the engine is asked again for a ranking it failed, not for one it '
      'gave', () async {
    final start = positionOf(kingAndPawn);
    final afterE4Here = afterUci(start, 'e2e4');
    final source = _Ranking({
      start.fen: null,
      afterE4Here.fen: ['e8d8'],
    });
    final answers = CandidateAnswers(source);
    expect(await answers.candidates(afterE4Here, 1), ['e8d8']);
    expect(await answers.candidates(start, 1), isNull);
    source.ranked[start.fen] = ['e2e4'];
    expect(await answers.candidates(start, 1), ['e2e4']);
    await answers.candidates(start, 1);
    await answers.candidates(afterE4Here, 1);
    expect(source.asked, [afterE4Here.fen, start.fen, start.fen]);
  });

  test('the engine\'s line is kept only where it gave one', () async {
    final start = positionOf(kingAndPawn);
    final afterE4Here = afterUci(start, 'e2e4');
    final depths = <String, int>{};
    final lines = <String, List<String>>{};
    final answers = EngineAnswers(
      _Lines({
        start.fen: const Evaluated(Eval(30), depth: 12, pv: ['e2e4']),
        afterE4Here.fen: const Evaluated(Eval(-30), depth: 12),
      }),
      depths: depths,
      lines: lines,
    );
    await answers.evaluate(start);
    await answers.evaluate(afterE4Here);
    expect(lines, {
      Fen(start.fen).position: ['e2e4'],
    });
    expect(depths.length, 2);
  });
}

/// A Maia that answers every position with [shares].
final class _Maia implements MovePolicy {
  const _Maia(this.shares);

  final Map<String, double> shares;

  @override
  Future<ModelAnswer> policy(Fen fen, int elo) async => ModelShares(shares);
}

/// An engine shortlist the test writes by FEN; null fails the ranking.
final class _Ranking implements CandidateSource {
  _Ranking(this.ranked);

  final Map<String, List<String>?> ranked;
  final asked = <String>[];

  @override
  Future<List<String>?> candidates(Position position, int count) async {
    asked.add(position.fen);
    return ranked[position.fen];
  }
}

/// An engine whose answers the test writes by FEN.
final class _Lines implements PositionEvaluator {
  const _Lines(this.answers);

  final Map<String, Evaluated> answers;

  @override
  Future<EvaluationResult> evaluate(Position position) async =>
      answers[position.fen]!;
}
