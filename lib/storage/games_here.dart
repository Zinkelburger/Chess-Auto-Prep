/// Whether an import meets a game the master games database has already.
///
/// Asked of SQLite one game at a time that means reading every game of one
/// of its players, five thousand for some. A TWIC issue is a week of play,
/// so a day's games are read once instead and looked up in memory.
library;

import 'package:sqlite3/sqlite3.dart';

import 'master_book.dart' show MasterMovetext;
import 'master_index.dart' show sameGame, sameGameColumns;
import 'master_reads.dart';

/// A game about to be stored, as far as another could be the same one.
typedef ArrivingGame = ({
  String date,
  String white,
  String black,
  int plies,
  String event,
  String round,
  String result,
  String movetext,
});

final class GamesHere {
  GamesHere(this._db)
    : _onDay = _db.prepare(
        'SELECT id, white, black, ply_count FROM games WHERE date = ?',
      ),
      _one = _db.prepare(
        'SELECT white, black, ply_count, $sameGameColumns, movetext '
        'FROM games WHERE id = ?',
      );

  final Database _db;
  final PreparedStatement _onDay;
  final PreparedStatement _one;

  /// Read once the first game is in, and with it the dictionary.
  late final _movetext = MasterMovetext(MasterReads(_db));

  /// The games of each day read so far, under a number of their players and
  /// length, which two different games of a day rarely share.
  final _days = <String, Map<int, List<int>>>{};
  var _held = 0;

  /// A collection of every year would hold the whole database.
  static const _most = 500000;

  /// Whether the database has [game]: TWIC prints some tournaments in two
  /// issues, and a collection repeats games TWIC has.
  bool has(ArrivingGame game) {
    if (!_named(game)) return false;
    final ids = _day(game.date)[_number(game.white, game.black, game.plies)];
    return ids != null && ids.any((id) => _isSame(id, game));
  }

  /// Remembers [game], just stored as [id].
  void add(int id, ArrivingGame game) {
    if (_named(game)) {
      _put(_day(game.date), id, game.white, game.black, game.plies);
    }
  }

  void close() {
    _onDay.close();
    _one.close();
  }

  static bool _named(ArrivingGame game) =>
      ![game.white, game.black].any((name) => name.isEmpty || name == '?');

  Map<int, List<int>> _day(String date) {
    if (_days[date] case final day?) return day;
    if (_held > _most) {
      _days.clear();
      _held = 0;
    }
    final day = _days[date] = {};
    final rows = _onDay.selectCursor([date]);
    while (rows.moveNext()) {
      final row = rows.current;
      _put(
        day,
        row.columnAt(0) as int,
        row.columnAt(1) as String,
        row.columnAt(2) as String,
        row.columnAt(3) as int,
      );
    }
    return day;
  }

  void _put(
    Map<int, List<int>> day,
    int id,
    String white,
    String black,
    int plies,
  ) {
    final ids = day[_number(white, black, plies)] ??= [];
    if (ids.contains(id)) return;
    ids.add(id);
    _held++;
  }

  static int _number(String white, String black, int plies) =>
      Object.hash(white.toLowerCase(), black.toLowerCase(), plies);

  bool _isSame(int id, ArrivingGame game) {
    final other = _one.select([id]).first;
    bool same(String column, String value) =>
        (other[column] as String).toLowerCase() == value.toLowerCase();
    return other['ply_count'] == game.plies &&
        same('white', game.white) &&
        same('black', game.black) &&
        sameGame(
          plies: game.plies,
          sameEntry:
              other['event'] == game.event &&
              other['round'] == game.round &&
              other['result'] == game.result,
        ) &&
        _movetext.of(other) == game.movetext;
  }
}
