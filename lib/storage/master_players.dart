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
import 'master_index.dart' show notLeftOut;
import 'master_reads.dart';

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
  final kept = notLeftOut(MasterReads(db));
  void read(String where, Object value) {
    for (final row in db.select(_tallySql('$where AND $kept'), [
      value,
      value,
    ])) {
      final key = (name: row['name'] as String, fide: row['fide'] as int?);
      rows[key] = _Tally(row);
    }
  }

  NameMatch matchOf(String written) => names
      .map((name) => matchName(name, written))
      .fold(NameMatch.none, (a, b) => b.index > a.index ? b : a);
  final written = _namesLike(
    db,
    names,
  ).where((name) => matchOf(name) != NameMatch.none);
  for (final name in {for (final name in written) _folded(name)}) {
    read('{name} = ? COLLATE NOCASE', name);
  }
  // A person's games under names nothing like the ones asked for.
  for (final id in {?fide, for (final key in rows.keys) ?key.fide}) {
    read('{fide} = ?', id);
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

/// Every name in [db] that starts as one fitting [names] could.
///
/// The name indexes are stepped from one name to the next, so a name costs
/// one look however many games it has, and only the names that start with
/// the right letters are looked at. For a surname alone that is all of them.
Set<String> _namesLike(Database db, List<String> names) {
  final letters = [for (final name in names) firstLettersOf(name)];
  final whole = letters.contains(null);
  final starts = whole
      ? const {''}
      : {for (final some in letters) ...?some?.map(_folded)};
  final found = <String>{};
  for (final colour in const ['white', 'black']) {
    final first = db.prepare(nextNameSql(colour, '>=', bounded: !whole));
    final next = db.prepare(nextNameSql(colour, '>', bounded: !whole));
    try {
      for (final start in starts) {
        // Up to the character after it.
        final end = [if (!whole) String.fromCharCode(start.runes.first + 1)];
        found.addAll(_stepped(first, next, start, end));
      }
    } finally {
      first.close();
      next.close();
    }
  }
  return found;
}

Iterable<String> _stepped(
  PreparedStatement first,
  PreparedStatement next,
  String start,
  List<String> end,
) sync* {
  var row = first.select([start, ...end]).firstOrNull;
  while (row != null) {
    final name = row['name'] as String;
    yield name;
    row = next.select([name, ...end]).firstOrNull;
  }
}

/// The name after one, or at or after it, and before an end when [bounded];
/// names that differ only in the case of plain letters are one.
String nextNameSql(String colour, String after, {required bool bounded}) =>
    'SELECT $colour AS name FROM games WHERE $colour $after ? COLLATE NOCASE '
    '${bounded ? 'AND $colour < ? COLLATE NOCASE ' : ''}'
    'ORDER BY $colour COLLATE NOCASE LIMIT 1';

/// [name] with its plain letters in lower case, as the index compares it.
String _folded(String name) =>
    name.replaceAllMapped(RegExp('[A-Z]+'), (m) => m[0]!.toLowerCase());

/// The games one name plays as [colour] beside one FIDE ID, 0 for none:
/// found by the name. Left to compare the ID by its column, SQLite would go
/// through every game in the database that has none.
String gamesOfNameSql(String colour) =>
    'SELECT id, event, site, date, round, white, black, result, white_elo, '
    'black_elo, white_fide, black_fide, eco, movetext FROM games '
    'WHERE $colour = ? COLLATE NOCASE AND $colour = ? '
    'AND coalesce(${colour}_fide, 0) = ?';

/// The games of [people] as PGN texts, each once, newest first as downloads
/// are, so a list cut short shows what they play now. A game whose moves
/// cannot be read is left out and logged.
List<String> masterGamesOf(Database db, List<MasterName> people) {
  final found = <int, Row>{};
  final kept = notLeftOut(MasterReads(db));
  for (final (:name, :fide) in people) {
    for (final colour in const ['white', 'black']) {
      for (final row in db.select('${gamesOfNameSql(colour)} AND $kept', [
        name,
        name,
        fide ?? 0,
      ])) {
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
  final moves = MasterMovetext(MasterReads(db));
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
      'SELECT $colour AS name, nullif(${colour}_fide, 0) AS fide, date, '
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
