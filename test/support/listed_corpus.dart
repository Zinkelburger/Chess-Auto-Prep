import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';

import 'scripted_corpus.dart';

CorpusGame listedGame(int id, {int whiteElo = 2400, String eco = 'B22'}) => (
  id: id,
  white: 'White $id',
  black: 'Black $id',
  event: 'Open',
  date: '2026.09.27',
  eco: eco,
  result: '1-0',
  whiteElo: whiteElo,
  blackElo: 2300,
  moves: '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6',
);

const someGames = (
  games: 250,
  unindexed: 0,
  unplaced: 0,
  bytes: 3 << 20,
  firstDate: '',
  lastDate: '',
  firstIssue: 0,
  lastIssue: 0,
  imports: 0,
);

/// [total] games, a hundred to a page, and [answer] for the size.
base class ListedCorpus extends ScriptedCorpus {
  ListedCorpus({
    this.total = 250,
    this.answer = someGames,
    this.imports = false,
  }) {
    counted = total;
  }
  final int total;

  /// How many games each indexing batch reads.
  int batch = 100;
  int batches = 0;

  /// While set, a search for a position waits here.
  Completer<void>? looking;

  @override
  Future<CorpusResult<CorpusPosition>> reaching(
    String path,
    Fen position, {
    Future<void>? cancel,
  }) async {
    await looking?.future;
    return super.reaching(path, position, cancel: cancel);
  }

  /// While set, an indexing batch waits here.
  Completer<void>? indexing;

  /// Whether an import finishes; otherwise it runs until the test ends.
  final bool imports;
  CorpusSize answer;
  final searched = <CorpusFilter>[];

  /// While set, a game asked for is held here.
  Completer<CorpusResult<String>>? held;

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async =>
      CorpusRead(answer);

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async {
    searched.add(filter);
    final end = (filter.offset + 100).clamp(0, total);
    return CorpusRead((
      games: [
        for (var id = filter.offset; id < end; id++)
          if (id == 0)
            listedGame(0, whiteElo: 0)
          else
            listedGame(id, eco: id == 3 ? '' : 'B22'),
      ],
      more: end < total,
    ));
  }

  @override
  Future<CorpusResult<String>> game(String path, int id) =>
      held?.future ?? Future.value(const CorpusRead('1. e4 *'));

  @override
  Future<CorpusResult<(int, int)>> importPgn(String source, String path) =>
      imports
      ? Future.value(const CorpusRead((5, 0)))
      : Completer<CorpusResult<(int, int)>>().future;

  @override
  Future<CorpusResult<({int indexed, int left})>> indexGames(
    String path,
  ) async {
    await indexing?.future;
    batches++;
    final read = batch.clamp(0, answer.unindexed);
    answer = (
      games: answer.games,
      unindexed: answer.unindexed - read,
      unplaced: answer.unplaced - read,
      bytes: answer.bytes,
      firstDate: answer.firstDate,
      lastDate: answer.lastDate,
      firstIssue: answer.firstIssue,
      lastIssue: answer.lastIssue,
      imports: answer.imports,
    );
    return CorpusRead((indexed: read, left: answer.unindexed));
  }
}
