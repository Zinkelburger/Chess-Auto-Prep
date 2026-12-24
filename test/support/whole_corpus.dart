import 'dart:async';

import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';

import 'scripted_corpus.dart';

/// Master games that are all indexed ([unplaced] of them not), and that
/// answer each search for a position when the test says so.
final class WholeCorpus extends ScriptedCorpus {
  int unplaced = 0;
  final _held = <Completer<CorpusResult<CorpusPosition>>>[];
  final searched = <CorpusFilter>[];

  /// Answers the search of [number]: one White win that [played], or no
  /// game.
  void answer(int number, {String? played}) {
    _reached = played != null;
    _held[number].complete(
      CorpusRead((
        games: PositionGames.none,
        answer: ExplorerAnswer(
          white: played == null ? 0 : 1,
          draws: 0,
          black: 0,
          moves: [
            if (played != null)
              ExplorerMove(uci: played, san: '', white: 1, draws: 0, black: 0),
          ],
        ),
      )),
    );
  }

  bool _reached = false;

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async => CorpusRead((
    games: 9,
    unindexed: 0,
    unplaced: unplaced,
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
  }) {
    reached.add(position);
    final answer = Completer<CorpusResult<CorpusPosition>>();
    _held.add(answer);
    unawaited(
      cancel?.then((_) {
        if (!answer.isCompleted) answer.complete(const CorpusFailure(''));
      }),
    );
    return answer.future;
  }

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    searched.add(filter);
    return CorpusRead((
      games: [
        if (_reached)
          (
            id: 7,
            white: 'Whole',
            black: 'Game',
            event: 'Open',
            date: '2026.09.27',
            eco: '',
            result: '1-0',
            whiteElo: 2400,
            blackElo: 0,
            moves: '1. e4 e5',
          ),
      ],
      more: false,
    ));
  }

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusFailure('');

  @override
  Future<CorpusResult<(int, int)>> importPgn(
    String source,
    String path,
  ) async => const CorpusRead((0, 0));
}
