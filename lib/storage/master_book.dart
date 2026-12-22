import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

import '../chess/explorer_answer.dart';
import '../chess/fen.dart';
import '../chess/pgn/game_text.dart';
import '../chess/players/player.dart' show fideIdOf;
import '../diagnostics/log.dart';

/// The master games on this machine, read as an opening book:
/// `<support>/master_games.db`, which `master_games_import.dart` writes.
///
/// The `book` table is keyed by a hash of the position's four FEN fields
/// (FNV-1a, 64-bit, the same sum the Python tools take), one row per move
/// played from it, with the results and, per row, the ids of the strongest
/// and the newest game that played it. Movetext in the `games` table is
/// zlib with a dictionary kept in `meta`.

sealed class BookLookup {
  const BookLookup();
}

final class BookFound extends BookLookup {
  const BookFound(this.answer);

  final ExplorerAnswer answer;
}

/// There is no database on this machine.
final class BookAbsent extends BookLookup {
  const BookAbsent();
}

/// The file is there but could not be read; the tab says so.
final class BookUnreadable extends BookLookup {
  const BookUnreadable(this.detail);

  final String detail;
}

/// Classical only was asked of a book whose classical counts are not
/// finished (`meta.classical_counts`); they would read as
/// a near-empty answer, so the tab says the index is missing instead.
final class BookClassicalIncomplete extends BookLookup {
  const BookClassicalIncomplete();
}

/// SQLite is a real boundary: [SqliteMasterBook] in the app, a scripted
/// one in tests.
abstract interface class MasterBook {
  /// Whether there is a database to ask. The tab lists TWIC only when
  /// there is.
  Future<bool> available();

  /// The moves from [fen], most played first, with games worth opening.
  /// [classicalOnly] counts classical over-the-board games and no others.
  Future<BookLookup> lookup(Fen fen, {required bool classicalOnly});

  /// The PGN of the game [id] names, or null when it cannot be read.
  Future<String?> gamePgn(String id);
}

/// How many games the answer names for TWIC: the strongest played by each
/// move, then the newest, each group with at least half the room when it
/// has the games for it.
const twicGamesListed = 12;

/// SQLite can wait on the importer or a cold disk. Run reads off the UI
/// isolate so source/filter clicks and closing menus never wait on that lock.
final class SqliteMasterBook implements MasterBook {
  SqliteMasterBook(this.path);
  final String path;

  @override
  Future<bool> available() => _readBook(path, (book) => book.available());

  @override
  Future<BookLookup> lookup(Fen fen, {required bool classicalOnly}) =>
      _readBook(path, (book) => book.lookup(fen, classicalOnly: classicalOnly));

  @override
  Future<String?> gamePgn(String id) =>
      _readBook(path, (book) => book.gamePgn(id));
}

Future<T> _readBook<T>(
  String path,
  Future<T> Function(_SqliteMasterReader) read,
) => Isolate.run(() async {
  final book = _SqliteMasterReader(path);
  try {
    return await read(book);
  } finally {
    book.close();
  }
});

final class _SqliteMasterReader implements MasterBook {
  _SqliteMasterReader(this.path);

  /// `<support>/master_games.db`.
  final String path;

  Database? _db;

  @override
  Future<bool> available() async {
    if (!await File(path).exists()) return false;
    try {
      return _open().select('SELECT 1 FROM games LIMIT 1').isNotEmpty;
    } on Object {
      return false;
    }
  }

  @override
  Future<BookLookup> lookup(Fen fen, {required bool classicalOnly}) async {
    if (!await File(path).exists()) return const BookAbsent();
    try {
      final db = _open();
      if (db.select('SELECT 1 FROM games LIMIT 1').isEmpty) {
        return const BookAbsent();
      }
      if (classicalOnly && !_classicalComplete(db)) {
        return const BookClassicalIncomplete();
      }
      final rows = db.select(_bookSql, [positionKey(fen)]);
      final moves = <ExplorerMove>[];
      final strongestOf = <String, int>{};
      final newest = <int>{};
      for (final row in rows) {
        final move = _moveOf(row, classicalOnly: classicalOnly);
        if (move.games == 0) continue;
        moves.add(move);
        final column = classicalOnly ? 'topClassical' : 'top';
        strongestOf[move.uci] = row[column] as int;
        newest.add(row['recent'] as int);
      }
      moves.sort((a, b) => b.games.compareTo(a.games));
      final games = _listed(
        // In the moves' order, most played first.
        strongest: _gameRows(db, {
          for (final move in moves) ?strongestOf[move.uci],
        }),
        newest: [
          for (final game in _gameRows(db, newest))
            // The book keeps no newest classical game of its own.
            if (!classicalOnly || game['authority'] == 0) game,
        ],
      );
      return BookFound(
        ExplorerAnswer(moves: moves, games: games.map(_summaryOf).toList()),
      );
    } on Object catch (error) {
      log.w('read the master book at $path', error);
      return BookUnreadable('$error');
    }
  }

  /// Up to [twicGamesListed] games, none twice: [strongest] as given, then
  /// [newest] by date.
  static List<Row> _listed({
    required List<Row> strongest,
    required List<Row> newest,
  }) {
    // `2026.??.??` counts as the start of the year, not past its December.
    String playedOn(Row game) => (game['date'] as String).replaceAll('?', '0');
    final cited = {for (final game in strongest) game['id']};
    final others = newest.where((game) => !cited.contains(game['id'])).length;
    final top = strongest
        .take(max(twicGamesListed ~/ 2, twicGamesListed - others))
        .toList();
    final shown = {for (final game in top) game['id']};
    final recent = newest.where((game) => !shown.contains(game['id'])).toList()
      ..sort((a, b) => playedOn(b).compareTo(playedOn(a)));
    return [...top, ...recent.take(twicGamesListed - top.length)];
  }

  List<Row> _gameRows(Database db, Set<int> ids) => [
    for (final id in ids) ?_gameRow(db, id),
  ];

  @override
  Future<String?> gamePgn(String id) async {
    final number = int.tryParse(id);
    if (number == null || !await available()) return null;
    try {
      final db = _open();
      final row = _gameRow(db, number);
      return row == null
          ? null
          : masterGamePgn(row, MasterMovetext(db).of(row));
    } on Object catch (error) {
      log.w('read game $id from the master book', error);
      return null;
    }
  }

  Database _open() {
    final open = _db;
    if (open != null) return open;
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    db.execute('PRAGMA busy_timeout = 2000');
    return _db = db;
  }

  void close() {
    _db?.close();
    _db = null;
  }

  static const _bookSql =
      'SELECT move, games, white_wins, draws, black_wins, top_game AS top, '
      'top_classical_game AS topClassical, recent_game AS recent, '
      'classical_games, '
      'classical_white_wins, classical_draws, classical_black_wins '
      'FROM book WHERE pos = ?';

  static const _gameSql =
      'SELECT id, event, site, date, round, white, black, result, '
      'white_elo, black_elo, eco, authority, movetext FROM games WHERE id = ?';

  ExplorerMove _moveOf(Row row, {required bool classicalOnly}) {
    final uci = row['move'] as String;
    return classicalOnly
        ? ExplorerMove(
            uci: uci,
            san: '',
            white: row['classical_white_wins'] as int,
            draws: row['classical_draws'] as int,
            black: row['classical_black_wins'] as int,
          )
        : ExplorerMove(
            uci: uci,
            san: '',
            white: row['white_wins'] as int,
            draws: row['draws'] as int,
            black: row['black_wins'] as int,
          );
  }

  Row? _gameRow(Database db, int id) {
    final rows = db.select(_gameSql, [id]);
    return rows.isEmpty ? null : rows.first;
  }

  ExplorerGame _summaryOf(Row game) => ExplorerGame(
    id: '${game['id']}',
    white: game['white'] as String,
    black: game['black'] as String,
    whiteElo: game['white_elo'] as int?,
    blackElo: game['black_elo'] as int?,
    result: game['result'] as String,
    year: _yearOf(game['date'] as String),
    event: game['event'] as String,
  );

  static int? _yearOf(String date) =>
      date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null;

  /// Whether every row's classical counts are built. A migrated or
  /// rebuilding file is marked `incomplete`; a missing key reads as built,
  /// as older files have none.
  bool _classicalComplete(Database db) {
    final rows = db.select('SELECT value FROM meta WHERE key = ?', [
      'classical_counts',
    ]);
    if (rows.isEmpty) return true;
    final marker = switch (rows.first['value']) {
      final List<int> bytes => utf8.decode(bytes, allowMalformed: true),
      final String text => text,
      _ => null,
    };
    return marker == 'complete';
  }
}

/// A row of `games` as a PGN game: the seven tags, the ratings and the ECO
/// code, then [movetext] and the
/// result, which the database keeps in its column rather than the moves.
/// Among other games ([collected]) it says its FIDE IDs, which tell players
/// of one name apart, and always has an event, where a file's games begin.
String masterGamePgn(Row game, String movetext, {bool collected = false}) {
  final event = game['event'] as String;
  final tags = <String, Object?>{
    'Event': collected && event.isEmpty ? '?' : event,
    'Site': game['site'],
    'Date': game['date'],
    'Round': game['round'],
    'White': game['white'],
    'Black': game['black'],
    'Result': game['result'],
    'WhiteElo': game['white_elo'],
    'BlackElo': game['black_elo'],
    if (collected) ...{
      'WhiteFideId': fideIdOf(game['white_fide']),
      'BlackFideId': fideIdOf(game['black_fide']),
    },
    'ECO': game['eco'],
  };
  // Through [PgnTag], which escapes a backslash as well as a quote: a
  // value ending in one would otherwise swallow its closing quote.
  final lines = [
    for (final MapEntry(:key, :value) in tags.entries)
      if (value != null && '$value'.isNotEmpty) PgnTag(key, '$value').text,
  ];
  return '${lines.join('\n')}\n\n$movetext ${game['result']}\n';
}

/// Unpacks `games.movetext`: zlib, with the dictionary `meta` keeps.
final class MasterMovetext {
  MasterMovetext(this._db);

  final Database _db;
  late final _zlib = ZLibDecoder(dictionary: _dictionary());

  /// The main line of [game]; throws [FormatException] when it is damaged.
  String of(Row game) =>
      utf8.decode(_zlib.convert(game['movetext'] as List<int>));

  List<int>? _dictionary() {
    final rows = _db.select('SELECT value FROM meta WHERE key = ?', [
      'movetext_dict',
    ]);
    return switch (rows.firstOrNull?['value']) {
      final List<int> bytes when bytes.isNotEmpty => bytes,
      _ => null,
    };
  }
}
