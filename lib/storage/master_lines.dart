/// The `lines` table of the master games database: every game's main line
/// packed into about a byte a move (`chess/packed_line.dart`), so a position
/// is looked for in all of two million games in well under a second, by any
/// move order and at any move.
///
/// Rows and how they are written are `master_index.dart`'s. Each game is its
/// id's step, a byte of how it ended ([_ends], or [unreadableGame]), a byte
/// of how many pieces were left, the length of its line (a varint) and the
/// line. The pieces left settle most games for an ending without a move of
/// them being read.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../chess/explorer_answer.dart';
import '../chess/fen.dart';
import '../chess/packed_line.dart';
import 'master_index.dart';

const _ends = ['1-0', '1/2-1/2', '0-1'];

/// One row's blob: [games] in id order, the first no earlier than [first].
Uint8List encodeLines(int first, List<IndexedGame> games) {
  final out = BytesBuilder(copy: false);
  var before = first - 1;
  for (final game in games) {
    writeVarint(out, game.id - before);
    before = game.id;
    final line = game.line;
    final end = _ends.indexOf(game.result);
    out.addByte(line == null || end < 0 ? unreadableGame : end);
    out.addByte(line?.pieces ?? 0);
    writeVarint(out, line?.moves.length ?? 0);
    if (line != null) out.add(line.moves);
  }
  return out.takeBytes();
}

/// The games that reach a position, in the order of their ids: the game
/// [ids], how many [plies] into each it is first reached, the [moves] played
/// from it there ([PackedMove]) and how each game ended ([_ends]).
final class PositionGames {
  const PositionGames(this.ids, this.plies, this.moves, this.results);

  static final none = PositionGames(
    Int32List(0),
    Uint16List(0),
    Uint16List(0),
    Uint8List(0),
  );

  /// [parts], each of games of its own, as one.
  factory PositionGames.joined(List<PositionGames> parts) {
    final held = [
      for (final part in parts)
        if (part.length > 0) part,
    ]..sort((a, b) => a.ids.first.compareTo(b.ids.first));
    final length = held.fold(0, (sum, part) => sum + part.length);
    final all = PositionGames(
      Int32List(length),
      Uint16List(length),
      Uint16List(length),
      Uint8List(length),
    );
    var at = 0;
    for (final part in held) {
      all.ids.setAll(at, part.ids);
      all.plies.setAll(at, part.plies);
      all.moves.setAll(at, part.moves);
      all.results.setAll(at, part.results);
      at += part.length;
    }
    return all;
  }

  final Int32List ids;
  final Uint16List plies;
  final Uint16List moves;
  final Uint8List results;

  int get length => ids.length;

  /// How many plies into the game [id] the position is; null for a game
  /// that does not reach it.
  int? plyIn(int id) {
    var low = 0;
    var high = length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (ids[middle] < id) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < length && ids[low] == id ? plies[low] : null;
  }

  /// One bit per game id: whether it is here.
  Uint8List get bits {
    final bits = Uint8List(length == 0 ? 0 : (ids.last >> 3) + 1);
    for (final id in ids) {
      bits[id >> 3] |= 1 << (id & 7);
    }
    return bits;
  }

  /// What was played from the position, by the games whose bit is set in
  /// [among] or by all of them: a game counts once, for the first time it was
  /// there. One that ended there is in the totals and in no row.
  ExplorerAnswer answer([Uint8List? among]) {
    final totals = [0, 0, 0];
    final counts = <int, List<int>>{};
    for (var i = 0; i < length; i++) {
      final id = ids[i];
      if (among != null &&
          (id >> 3 >= among.length || among[id >> 3] & 1 << (id & 7) == 0)) {
        continue;
      }
      totals[results[i]]++;
      if (moves[i] != 0) (counts[moves[i]] ??= [0, 0, 0])[results[i]]++;
    }
    return _answerOf(totals, {
      for (final MapEntry(:key, :value) in counts.entries)
        PackedMove(key).uci: value,
    });
  }
}

/// [totals] and the [moves] played, White's wins, draws and Black's wins
/// each, as the explorer reads them: most played first.
ExplorerAnswer _answerOf(List<int> totals, Map<String, List<int>> moves) =>
    ExplorerAnswer(
      moves: [
        for (final MapEntry(key: uci, value: [white, draws, black])
            in moves.entries)
          ExplorerMove(
            uci: uci,
            san: '',
            white: white,
            draws: draws,
            black: black,
          ),
      ]..sort((a, b) => b.games.compareTo(a.games)),
      white: totals[0],
      draws: totals[1],
      black: totals[2],
    );

/// What [parts], each of games of its own, say together.
ExplorerAnswer joinedAnswers(Iterable<ExplorerAnswer> parts) {
  final totals = [0, 0, 0];
  final moves = <String, List<int>>{};
  void add(List<int> to, int white, int draws, int black) {
    to[0] += white;
    to[1] += draws;
    to[2] += black;
  }

  for (final part in parts) {
    add(totals, part.whiteTotal, part.drawTotal, part.blackTotal);
    for (final move in part.moves) {
      final to = moves[move.uci] ??= [0, 0, 0];
      add(to, move.white, move.draws, move.black);
    }
  }
  return _answerOf(totals, moves);
}

/// The games that reach [fen] ([Fen.position], see [PositionFinder]) in the
/// [part]th of [of] stretches of the table, so that many isolates can share
/// the work.
PositionGames gamesReaching(Database db, Fen fen, {int part = 0, int of = 1}) {
  final finder = PositionFinder.of(fen);
  if (finder == null || !IndexTable.lines.isIn(db)) return PositionGames.none;
  final firsts = [
    for (final row in db.select('SELECT first FROM lines ORDER BY first'))
      row['first'] as int,
  ];
  final found = _Found({
    if (notLeftOut(db) != '1')
      for (final row in db.select('SELECT id FROM left_out')) row['id'] as int,
  });
  final read = db.prepare('SELECT data FROM lines WHERE first = ?');
  try {
    final from = firsts.length * part ~/ of;
    final to = firsts.length * (part + 1) ~/ of;
    for (final first in firsts.sublist(from, to)) {
      _search(
        read.select([first]).first['data'] as Uint8List,
        first,
        finder,
        found,
      );
    }
  } finally {
    read.close();
  }
  return found.taken;
}

void _search(Uint8List data, int first, PositionFinder finder, _Found found) {
  var id = first - 1;
  var at = 0;
  int varint() {
    var value = 0;
    for (var shift = 0; ; shift += 7) {
      final byte = data[at++];
      value |= (byte & 0x7f) << shift;
      if (byte < 0x80) return value;
    }
  }

  while (at < data.length) {
    id += varint();
    final end = data[at++];
    final pieces = data[at++];
    final length = varint();
    final start = at;
    at += length;
    if (end == unreadableGame || !finder.couldReach(pieces)) continue;
    final ply = finder.find(data, start, at);
    if (ply >= 0) found.add(id, ply, finder.next, end);
  }
}

/// [PositionGames] as they are found, in lists that grow by doubling.
final class _Found {
  _Found(this._leftOut);

  /// Games never shown, wherever they get to.
  final Set<int> _leftOut;
  var _ids = Int32List(1024);
  var _plies = Uint16List(1024);
  var _moves = Uint16List(1024);
  var _results = Uint8List(1024);
  var _length = 0;

  void add(int id, int ply, PackedMove move, int result) {
    if (_leftOut.contains(id)) return;
    if (_length == _ids.length) _grow();
    _ids[_length] = id;
    _plies[_length] = min(ply, 0xffff);
    _moves[_length] = move.bits;
    _results[_length++] = result;
  }

  void _grow() {
    final size = _length * 2;
    _ids = Int32List(size)..setAll(0, _ids);
    _plies = Uint16List(size)..setAll(0, _plies);
    _moves = Uint16List(size)..setAll(0, _moves);
    _results = Uint8List(size)..setAll(0, _results);
  }

  PositionGames get taken => PositionGames(
    Int32List.sublistView(_ids, 0, _length),
    Uint16List.sublistView(_plies, 0, _length),
    Uint16List.sublistView(_moves, 0, _length),
    Uint8List.sublistView(_results, 0, _length),
  );
}
