/// One person's games in the master games database: who in it a player of
/// the directory could be, and the games of those chosen as PGN.
///
/// The names are looked up through the table's name and FIDE ID indexes, so
/// both take a moment on two million games; neither reads the whole table.
library;

import 'package:collection/collection.dart';
import 'package:sqlite3/sqlite3.dart';

import '../chess/players/master_names.dart';
import '../diagnostics/log.dart';
import 'master_book.dart' show MasterMovetext, masterGamePgn;

/// A name as the games write it, with the FIDE ID beside it; null when the
/// games give none. The two together are what tells people apart.
typedef MasterName = ({String name, int? fide});

/// Someone in the database who could be the player asked for.
final class MasterPerson {
  const MasterPerson({
    required this.names,
    required this.match,
    required this.games,
    this.fide,
    this.firstYear,
    this.lastYear,
    this.bestRating,
  });

  /// Every way the games write them, most games first.
  final List<String> names;
  final int? fide;
  final NameMatch match;
  final int games;

  /// The years they played in, and their highest rating, where the games say.
  final int? firstYear, lastYear, bestRating;

  /// What their games are found by.
  List<MasterName> get keys => [
    for (final name in names) (name: name, fide: fide),
  ];
}

/// Who in [db] a player known by [names] could be, the certain ones first,
/// then by games. A [fide] ID settles it: its games are the player's
/// whatever name they carry, and games under another ID are not.
List<MasterPerson> masterPeople(Database db, List<String> names, {int? fide}) {
  final rows = <MasterName, _Tally>{};
  void read(String where, List<Object?> args) {
    for (final row in db.select(_tallySql(where), [...args, ...args])) {
      final key = (name: row['name'] as String, fide: row['fide'] as int?);
      rows[key] = _Tally(row);
    }
  }

  for (final word in {for (final name in names) ...firstWordsOf(name)}) {
    read('{name} = ? COLLATE NOCASE', [word]);
    // The word and what can end it. Bounds rather than LIKE, which would
    // not use the index with a value bound to it.
    for (final end in const [' ', ',', '-', '.', "'"]) {
      read('{name} >= ? COLLATE NOCASE AND {name} < ? COLLATE NOCASE', [
        '$word$end',
        '$word${String.fromCharCode(end.codeUnitAt(0) + 1)}',
      ]);
    }
  }
  NameMatch matchOf(String written) => names
      .map((name) => matchName(name, written))
      .fold(NameMatch.none, (a, b) => b.index > a.index ? b : a);
  rows.removeWhere((key, _) => matchOf(key.name) == NameMatch.none);
  // A person's games under names nothing like the ones asked for.
  for (final id in {?fide, for (final key in rows.keys) ?key.fide}) {
    read('{fide} = ?', [id]);
  }

  final people = <MasterPerson>[];
  final byPerson = groupBy(
    rows.entries,
    (MapEntry<MasterName, _Tally> row) =>
        row.key.fide == null ? row.key.name : row.key.fide!,
  );
  for (final group in byPerson.values) {
    final id = group.first.key.fide;
    if (fide != null && id != null && id != fide) continue;
    group.sort((a, b) => b.value.games.compareTo(a.value.games));
    people.add(
      MasterPerson(
        names: [for (final row in group) row.key.name],
        fide: id,
        match: id != null && id == fide
            ? NameMatch.exact
            : group
                  .map((row) => matchOf(row.key.name))
                  .reduce((a, b) => b.index > a.index ? b : a),
        games: group.fold(0, (sum, row) => sum + row.value.games),
        firstYear: group.map((row) => row.value.firstYear).nonNulls.minOrNull,
        lastYear: group.map((row) => row.value.lastYear).nonNulls.maxOrNull,
        bestRating: group.map((row) => row.value.rating).nonNulls.maxOrNull,
      ),
    );
  }
  return people..sort((a, b) {
    final byMatch = b.match.index.compareTo(a.match.index);
    return byMatch != 0 ? byMatch : b.games.compareTo(a.games);
  });
}

/// The games of [people] as PGN texts, each once, newest first as downloads
/// are, so a list cut short shows what they play now. A game whose moves
/// cannot be read is left out and logged.
List<String> masterGamesOf(Database db, List<MasterName> people) {
  final found = <int, Row>{};
  for (final (:name, :fide) in people) {
    for (final colour in const ['white', 'black']) {
      for (final row in db.select(
        'SELECT id, event, site, date, round, white, black, result, white_elo, '
        'black_elo, white_fide, black_fide, eco, movetext FROM games '
        'WHERE $colour = ? COLLATE NOCASE AND $colour = ? '
        'AND ${colour}_fide IS ?',
        [name, name, fide],
      )) {
        found[row['id'] as int] = row;
      }
    }
  }
  // `????.??.??` sorts after every digit; an undated game goes last.
  String day(Row game) => (game['date'] as String).replaceAll('?', '0');
  final games = found.values.toList()
    ..sort((a, b) {
      final byDate = day(b).compareTo(day(a));
      return byDate != 0 ? byDate : (b['id'] as int).compareTo(a['id'] as int);
    });
  final moves = MasterMovetext(db);
  final texts = <String>[];
  for (final game in games) {
    try {
      texts.add(masterGamePgn(game, moves.of(game), collected: true));
    } on FormatException catch (error) {
      log.w('read master game ${game['id']}', error);
    }
  }
  return texts;
}

/// Games of the players [where] keeps, as White and as Black, by the name
/// and FIDE ID they are written with. The arguments are given twice.
String _tallySql(String where) {
  String side(String colour) =>
      'SELECT $colour AS name, ${colour}_fide AS fide, date, '
      '${colour}_elo AS elo FROM games WHERE '
      '${where.replaceAll('{name}', colour).replaceAll('{fide}', '${colour}_fide')}';
  return 'SELECT name, fide, count(*) AS games, max(elo) AS elo, '
      "min(CASE WHEN date >= '1' AND date < '3' THEN date END) AS first, "
      "max(CASE WHEN date >= '1' AND date < '3' THEN date END) AS last "
      'FROM (${side('white')} UNION ALL ${side('black')}) GROUP BY name, fide';
}

final class _Tally {
  _Tally(Row row)
    : games = row['games'] as int,
      rating = row['elo'] as int?,
      firstYear = _year(row['first'] as String?),
      lastYear = _year(row['last'] as String?);

  final int games;
  final int? rating, firstYear, lastYear;

  static int? _year(String? date) => date == null || date.length < 4
      ? null
      : int.tryParse(date.substring(0, 4));
}
