// Looking for a position on the Databases page: over a real database, what
// the board, the table and the list say of it as moves are played, games are
// looked at and rules narrow them; and which searches a newer one drops.
import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/features/databases/position_board.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_games_import.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/scripted_corpus.dart';
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

/// Three games into the open Sicilian after 3.d4, one of them by 1.Nf3, one
/// into it three moves late, and a French.
const _games = [
  ('Anand', '1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6', '1-0'),
  ('Botvinnik', '1. Nf3 c5 2. e4 d6 3. d4 Nf6', '0-1'),
  ('Caruana', '1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Qxd4 a6', '1/2-1/2'),
  (
    'Ding',
    '1. e4 c5 2. Nf3 d6 3. Ng1 Nf6 4. Nf3 Ng8 5. Ng1 Nf6 6. Nf3 Ng8 7. d4 cxd4',
    '1-0',
  ),
  ('Euwe', '1. e4 e6 2. d4 d5', '0-1'),
];

BoardLine _line(String moves) =>
    BoardLine(Fen.initial, lineTree(Fen.initial, moves.split(' ')).mainLine);

DatabaseLibrary _over(
  MasterCorpus corpus, {
  String path = '/master_games.db',
  Duration rest = Duration.zero,
}) => DatabaseLibrary(
  path: path,
  corpus: corpus,
  picker: ScriptedPicker(),
  documents: ScriptedDocumentStore(),
  collections: '/collections',
  pending: PendingWrites(),
  rest: rest,
);

/// Answers the search for a position when the test says so.
final class _HeldCorpus extends ScriptedCorpus {
  final held = <Completer<CorpusPosition>>[];
  int stopped = 0;

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async => const CorpusRead((
    games: 9,
    unindexed: 0,
    unplaced: 0,
    bytes: 100,
    firstDate: '',
    lastDate: '',
    firstIssue: 0,
    lastIssue: 0,
    imports: 0,
  ));

  @override
  Future<CorpusResult<CorpusPosition>> reaching(
    String path,
    Fen position, {
    Future<void>? cancel,
  }) async {
    reached.add(position);
    if (position == Fen.initial) {
      return CorpusRead((
        games: PositionGames.none,
        answer: ExplorerAnswer.empty,
      ));
    }
    unawaited(cancel?.then((_) => stopped++));
    final answer = Completer<CorpusPosition>();
    held.add(answer);
    return CorpusRead(await answer.future);
  }

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async => const CorpusRead((games: [], more: false));

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusFailure('');

  @override
  Future<CorpusResult<(int, int)>> importPgn(
    String source,
    String path,
  ) async => const CorpusRead((0, 0));
}

/// An answer that can be told from another by its count of 1.e4.
CorpusPosition _found(int games) => (
  games: PositionGames.none,
  answer: ExplorerAnswer(
    moves: [
      ExplorerMove(uci: 'e7e5', san: '', white: games, draws: 0, black: 0),
    ],
  ),
);

void main() {
  group('over a real database', () {
    late Directory temp;
    late DatabaseLibrary library;
    late PositionBoard board;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('database-positions-');
      final path = p.join(temp.path, 'master_games.db');
      final pgn = File(p.join(temp.path, 'games.pgn'))
        ..writeAsStringSync(
          [
            for (final (white, moves, result) in _games)
              '[Event "Open"]\n[Site "?"]\n[Date "2026.07.12"]\n[Round "1"]\n'
                  '[White "$white"]\n[Black "Short"]\n[Result "$result"]\n\n'
                  '$moves $result\n',
          ].join('\n'),
        );
      expect(importMasterPgn(path, pgn.path), (_games.length, 0));
      library = _over(const SqliteMasterCorpus(), path: path);
      board = PositionBoard(library);
    });
    tearDown(() async {
      board.dispose();
      library.dispose();
      await temp.delete(recursive: true);
    });

    /// Until the list, its count and the table are all of the search.
    Future<void> settled() async {
      for (var tries = 0; tries < 2000; tries++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (library.activity == DatabaseActivity.idle && library.answered) {
          return;
        }
      }
      fail('the search never ended: ${library.problem}');
    }

    List<String> listed() =>
        [for (final game in library.page.games) game.white]..sort();
    Map<String, int> table() => {
      for (final move in library.answer!.answer.moves) move.uci: move.games,
    };
    CorpusGame of(String white) =>
        library.page.games.singleWhere((game) => game.white == white);

    test('a position finds the games that reach it by any order and at any '
        'move, what they played next, and a move goes deeper', () async {
      await library.refresh();
      await settled();
      expect(listed(), hasLength(5));
      expect(table(), {'e2e4': 4, 'g1f3': 1});

      board.put(_line('e4 c5 Nf3 d6 d4'));
      await settled();
      expect(listed(), ['Anand', 'Botvinnik', 'Caruana', 'Ding']);
      expect(library.total, 4);
      expect(table(), {'c5d4': 3, 'g8f6': 1});
      expect(library.answer!.answer.moves.first.white, 2);

      board.playFromSearch('c5d4');
      await settled();
      expect(listed(), ['Anand', 'Caruana', 'Ding']);
      expect(table(), {'f3d4': 1, 'd1d4': 1});

      board.back();
      await settled();
      expect(table(), {'c5d4': 3, 'g8f6': 1});
    });

    test('the rules narrow the games of the position and its table, and '
        'Clear filters keeps the position', () async {
      board.put(_line('e4 c5 Nf3 d6 d4'));
      await settled();
      await library.applyRules(
        library.filter.rules.copyWith(
          rules: const [
            HeaderRule(field: 'Result', rule: FilterRule.equals, value: '1-0'),
          ],
        ),
      );
      await settled();
      expect(listed(), ['Anand', 'Ding']);
      expect(library.total, 2);
      expect(table(), {'c5d4': 2});
      await library.clearRules();
      await settled();
      expect(library.total, 4);
      expect(library.position, board.line.fen);
    });

    test(
      'a game comes up where it reaches the position; stepping through it '
      'searches nothing, and a move of one’s own searches from there',
      () async {
        board.put(_line('e4 c5 Nf3 d6 d4'));
        await settled();
        final searched = board.line.fen;
        board.show(of('Ding'));
        expect(board.line.at, 13);
        expect(board.line.fen.isAt(searched.position), isTrue);
        board.toStart();
        board.forward();
        expect(board.line.last!.san, 'e4');
        expect(library.position, searched);
        expect(board.game!.white, 'Ding');

        board.play('e7e6');
        await settled();
        expect(board.game, isNull);
        expect([for (final move in board.line.moves) move.san], ['e4', 'e6']);
        expect(listed(), ['Euwe']);
      },
    );

    test('↑ and ↓ walk the games, Esc puts the position back, and a game '
        'that is no longer listed leaves the board', () async {
      board.put(_line('e4 c5 Nf3 d6 d4'));
      await settled();
      final games = library.page.games;
      await board.walk(1);
      expect(board.game, games[0]);
      await board.walk(1);
      expect(board.game, games[1]);
      await board.walk(-1);
      await board.walk(-1);
      expect(board.game, games[0], reason: 'the first game stays');
      expect(board.close(), isTrue);
      expect(board.line.fen, library.position);
      expect(board.close(), isFalse);

      board.show(of('Anand'));
      await library.search(
        library.filter.copyWith(
          rules: library.filter.rules.copyWith(
            rules: const [HeaderRule(value: 'Ding')],
          ),
        ),
      );
      expect(board.game, isNull);
    });

    test('a Moves rule opens its games at the end of its moves', () async {
      await library.search(
        const CorpusFilter(
          rules: GameFilter(
            rules: [HeaderRule(field: movesField, value: 'Nf3 d6 d4 cxd4')],
          ),
        ),
      );
      await settled();
      board.show(of('Caruana'));
      expect(board.line.last!.san, 'cxd4');
    });
  });

  group('a newer search', () {
    late _HeldCorpus corpus;
    setUp(() => corpus = _HeldCorpus());

    test('stops the one it overtakes, whose answer is dropped', () async {
      final library = _over(corpus);
      addTearDown(library.dispose);
      final after = _line('e4 e5 Nf3');
      library.look(after.to(1).fen);
      await pumpEventQueue();
      library.look(after.to(3).fen);
      await pumpEventQueue();
      expect(corpus.stopped, 1);
      corpus.held[0].complete(_found(111));
      await pumpEventQueue();
      corpus.held[1].complete(_found(222));
      await pumpEventQueue();
      expect(library.answered, isTrue);
      expect(library.answer!.position, after.fen);
      expect(library.answer!.answer.total, 222);
    });

    test('of a position the board is walked past is not made, and one looked '
        'at before is answered from memory', () async {
      final library = _over(corpus, rest: const Duration(milliseconds: 30));
      addTearDown(library.dispose);
      final board = PositionBoard(library)..put(_line('e4 e5 Nf3 Nc6'));
      addTearDown(board.dispose);
      await pumpEventQueue();
      corpus.held.single.complete(_found(4));
      await pumpEventQueue();
      final end = board.line.fen;
      board
        ..back()
        ..back()
        ..back();
      expect(library.answered, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(corpus.reached, [end, board.line.fen]);
      corpus.held.last.complete(_found(1));
      await pumpEventQueue();
      board.toEnd();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(corpus.reached, hasLength(2));
      expect(library.answer!.answer.total, 4);
    });

    test('handed over takes the place of the rules there were', () async {
      final library = _over(corpus);
      addTearDown(library.dispose);
      final board = PositionBoard(library);
      addTearDown(board.dispose);
      library.editRules(
        const GameFilter(rules: [HeaderRule(value: 'Carlsen')]),
      );
      board.search(_line('e4 e5'), GameFilter.none, side: Side.black);
      expect(board.orientation, Side.black);
      expect(library.filter.rules.active, isEmpty);
      expect(library.position, board.line.fen);
      board.put(startLine);
      expect(library.filter.rules.position, isNull);
    });
  });
}
