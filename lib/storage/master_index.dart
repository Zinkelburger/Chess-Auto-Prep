/// The index tables of the master games database: what a search reads of
/// each game without unpacking its moves. `shapes` holds the material
/// changes and castling (`master_shapes.dart`), `lines` the moves a
/// position is looked for in (`master_lines.dart`).
///
/// Both are kept a few thousand games to a row. A row covers the game ids
/// from `first` to `last` and holds, for each game it lists, the id's step
/// from the one before (a varint) and what its table says of the game.
/// Reading every row is a few hundred blobs rather than two million rows,
/// which is what makes a pass over all games fast.
///
/// `master_games_import.dart` writes a game's entries in the transaction
/// that writes the game. Games imported before a table existed are indexed
/// by [indexGames], a batch at a time, each batch one transaction: a stopped
/// or killed run keeps every batch it finished.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:sqlite3/sqlite3.dart';

import '../chess/game_shape.dart';
import '../chess/packed_line.dart';
import 'master_games_import.dart';
import 'master_lines.dart';
import 'master_reads.dart';
import 'master_shapes.dart';

/// The games no search, count or player's list shows: those whose moves
/// cannot be played from the initial position — the Chess960 games earlier
/// imports took for ordinary ones — and the later copies of a game TWIC
/// published twice. Today's imports take neither, so only [indexGames]
/// writes here; the games themselves stay where they are.
const leftOutTable =
    'CREATE TABLE IF NOT EXISTS left_out (id INTEGER PRIMARY KEY)';

/// The condition that a row of `games` is not one of them.
String notLeftOut(MasterReads db) =>
    _hasTable(db, 'left_out') ? 'id NOT IN (SELECT id FROM left_out)' : '1';

/// How many there are.
int gamesLeftOut(MasterReads db) => _hasTable(db, 'left_out')
    ? db.select('SELECT count(*) AS n FROM left_out').first['n'] as int
    : 0;

bool _hasTable(MasterReads db, String name) => db.select(
  "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
  [name],
).isNotEmpty;

/// The tables of the index. All were added after version 4 was fixed; the
/// other readers ignore them.
enum IndexTable {
  shapes,
  lines;

  String get create =>
      'CREATE TABLE IF NOT EXISTS $name (first INTEGER PRIMARY KEY, '
      'last INTEGER NOT NULL, games INTEGER NOT NULL, data BLOB NOT NULL)';

  /// Whether the file has the table; one written before it existed has not
  /// until something is imported or indexed.
  bool isIn(MasterReads db) => _hasTable(db, name);

  /// How many games it holds.
  int gamesIn(MasterReads db) => isIn(db)
      ? db.select('SELECT coalesce(sum(games), 0) AS n FROM $name').first['n']
            as int
      : 0;

  Uint8List _encode(int first, List<IndexedGame> games) => switch (this) {
    shapes => encodeShapes(first, games),
    lines => encodeLines(first, games),
  };

  void _insert(Database db, int first, int last, List<IndexedGame> games) =>
      db.execute('INSERT INTO $name VALUES (?, ?, ?, ?)', [
        first,
        last,
        games.length,
        _encode(first, games),
      ]);
}

/// Games to a row.
const indexChunkGames = 4096;

/// What the tables keep of the game [id]; its [shape] and [line] are null
/// when its moves could not be read.
typedef IndexedGame = ({
  int id,
  String result,
  GameShape? shape,
  PackedLine? line,
});

/// Marks a game whose moves could not be read, which no rule keeps.
const unreadableGame = 0x80;

void writeVarint(BytesBuilder out, int value) {
  var rest = value;
  while (rest >= 0x80) {
    out.addByte(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  out.addByte(rest);
}

/// The games as they are written, in id order, into rows of both tables.
final class IndexWriter {
  IndexWriter(this._db);

  final Database _db;
  final _games = <IndexedGame>[];

  void add(IndexedGame game) {
    _games.add(game);
    if (_games.length >= indexChunkGames) flush();
  }

  /// Writes what is waiting.
  void flush() {
    if (_games.isEmpty) return;
    for (final table in IndexTable.values) {
      table._insert(_db, _games.first.id, _games.last.id, _games);
    }
    _games.clear();
  }
}

/// The shape and packed moves of a stored main line (`1. e4 e5 2. Nf3`);
/// null when a move does not read.
({GameShape shape, PackedLine line})? readMovetext(String movetext) {
  Position position = Chess.initial;
  final moves = <Move>[];
  Iterable<String> played() sync* {
    for (final token in movetext.split(' ')) {
      if (token.isEmpty || token.endsWith('.')) continue;
      final Move? move;
      try {
        move = position.parseSan(token);
      } on RangeError {
        // The parser indexes past the end of a token that is no move, such
        // as the `+/-` or `--` an old import kept: one unreadable game,
        // not a failed batch.
        throw FormatException('Unreadable move', token);
      }
      if (move == null) throw FormatException('Unreadable move', token);
      position = position.playUnchecked(move);
      moves.add(move);
      yield token;
    }
  }

  try {
    final shape = GameShape.ofMoves(played(), (_) => position.board.fen);
    return (shape: shape, line: packLine(moves));
  } on FormatException {
    return null;
  }
}

/// Indexes the next games some table does not hold, up to [workers] rows of
/// [chunk] games, and says how many it indexed and how many some table is
/// still without. Runs off the UI isolate; the rows are worked out on
/// [workers] isolates at once and written in one transaction. Throws
/// [DatabaseSetAside] when the database turns out to be unreadable: what was
/// read belongs to the copy, and the new file must not be given it.
Future<({int indexed, int left})> indexGames(
  String path, {
  int? workers,
  int chunk = indexChunkGames,
}) async {
  final threads = workers ?? max(1, min(8, Platform.numberOfProcessors ~/ 2));
  final batch = _unlessSetAside(path, (db) => _nextBatch(db, threads, chunk));
  if (batch == null) return (indexed: 0, left: 0);
  final rows = await Future.wait([
    for (final slice in batch.slices)
      Isolate.run(() => _read(slice, batch.dictionary)),
  ]);
  return _unlessSetAside(path, (db) {
    db.execute('BEGIN IMMEDIATE');
    try {
      var first = batch.first;
      var indexed = 0;
      // A stretch of ids with no games in it is closed by an empty row, so
      // it is not read again.
      for (final (index, games) in (rows.isEmpty ? [_none] : rows).indexed) {
        final closes = index >= rows.length - 1 && batch.through != null;
        final last = closes ? batch.through! : games.last.id;
        for (final table in batch.tables) {
          table._insert(db, first, last, games);
        }
        indexed += games.length;
        first = last + 1;
        for (final game in games) {
          if (game.line == null) _leaveOut(db, game.id);
        }
      }
      final left = _unindexed(db);
      // Once every old game is in the index, those that are there twice.
      if (left == 0 && batch.tables.contains(IndexTable.lines)) {
        repeatedGames(db).forEach((id) => _leaveOut(db, id));
      }
      db.execute('COMMIT');
      return (indexed: indexed, left: left);
    } on Object {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  });
}

/// The database was unreadable: it is kept as [copy] and a new one started.
final class DatabaseSetAside implements Exception {
  const DatabaseSetAside(this.copy);
  final String copy;

  @override
  String toString() => setAsideSentence(copy);
}

/// [work] on the database at [path] ([withMasterGames]), but never on the new
/// one started when that is unreadable.
T _unlessSetAside<T>(String path, T Function(Database) work) {
  String? copy;
  return withMasterGames(
    path,
    (db) => copy == null ? work(db) : throw DatabaseSetAside(copy!),
    setAside: (name) => copy = name,
  );
}

void _leaveOut(Database db, int id) =>
    db.execute('INSERT OR IGNORE INTO left_out VALUES (?)', [id]);

/// The games that are an earlier one again ([sameGame]).
List<int> repeatedGames(Database db) {
  final repeated = <int>[];
  final read = db.prepare(
    'SELECT $sameGameColumns, movetext FROM games WHERE id = ?',
  );
  try {
    // Without the moves, which would double what SQLite has to sort.
    for (final group in db.select(
      'SELECT group_concat(id) AS ids, ply_count FROM games '
      "WHERE white NOT IN ('', '?') AND black NOT IN ('', '?') "
      'GROUP BY date, white, black, ply_count HAVING count(*) > 1',
    )) {
      final kept = <Row>[];
      final ids = [
        for (final id in (group['ids'] as String).split(',')) int.parse(id),
      ]..sort();
      for (final id in ids) {
        final game = read.select([id]).first;
        final again = kept.any(
          (other) =>
              _countsAsOne(group['ply_count'] as int, other, game) &&
              const ListEquality<int>().equals(
                other['movetext'] as List<int>,
                game['movetext'] as List<int>,
              ),
        );
        again ? repeated.add(id) : kept.add(game);
      }
    }
  } finally {
    read.close();
  }
  return repeated;
}

bool _countsAsOne(int plies, Row other, Row game) => sameGame(
  plies: plies,
  sameEntry: [
    for (final column in sameGameColumns.split(', '))
      other[column] == game[column],
  ].every((same) => same),
);

/// What two short games must share besides their moves to be one game.
const sameGameColumns = 'event, round, result';

/// Whether two games of the same players on the same day, with the same
/// [plies] moves, are one game: TWIC prints a tournament again under other
/// round numbers, but two people may well play the same short draw twice,
/// and then only the [sameEntry] in the same round is.
bool sameGame({required int plies, required bool sameEntry}) =>
    sameEntry || plies >= 30;

const _none = <IndexedGame>[];

/// How many games some table is without.
int _unindexed(Database db) {
  final games = db.select('SELECT count(*) AS n FROM games').first['n'] as int;
  final fewest = IndexTable.values
      .map((table) => table.gamesIn(MasterReads(db)))
      .reduce(min);
  return games - fewest;
}

typedef _Slice = List<({int id, String result, Uint8List movetext})>;

/// The next games some table is without: the first stretch of ids that the
/// same [tables] have no row for, from [first] and, when it ends before the
/// last id there can be, [through] its last. Null when every table holds
/// every game.
({
  int first,
  int? through,
  List<IndexTable> tables,
  List<_Slice> slices,
  List<int> dictionary,
})?
_nextBatch(Database db, int workers, int chunk) {
  final gaps = {
    for (final table in IndexTable.values) table: _firstGap(db, table),
  };
  final first = gaps.values.map((gap) => gap.first).reduce(min);
  final tables = [
    for (final MapEntry(key: table, value: gap) in gaps.entries)
      if (gap.first == first) table,
  ];
  // Where a stretch missing from one table meets one missing from the other
  // too, the batch stops, so a row is only ever written where there is none.
  final ends = [
    for (final gap in gaps.values)
      if (gap.first == first) ?gap.through else gap.first - 1,
  ];
  final through = ends.isEmpty ? null : ends.reduce(min);
  final limit = workers * chunk;
  final games = db.select(
    'SELECT id, result, movetext FROM games WHERE id >= ? AND id <= ? '
    'ORDER BY id LIMIT ?',
    [first, through ?? _noEnd, limit],
  );
  if (games.isEmpty && through == null) return null;
  final slices = <_Slice>[];
  for (var at = 0; at < games.length; at += chunk) {
    slices.add([
      for (final row in games.skip(at).take(chunk))
        (
          id: row['id'] as int,
          result: row['result'] as String,
          movetext: row['movetext'] as Uint8List,
        ),
    ]);
  }
  final dictionary = db.select(
    "SELECT value FROM meta WHERE key = 'movetext_dict'",
  );
  return (
    first: first,
    // More games may follow in the same stretch: it is closed only by the
    // batch that reads its last.
    through: games.length < limit ? through : null,
    tables: tables,
    slices: slices,
    dictionary: dictionary.isEmpty
        ? const []
        : dictionary.first['value'] as List<int>,
  );
}

const _noEnd = 0x7fffffffffffffff;

/// The first stretch of ids no row of [table] covers; [through] is its last
/// id when a row follows it.
({int first, int? through}) _firstGap(Database db, IndexTable table) {
  var first = 1;
  for (final row in db.select(
    'SELECT first, last FROM ${table.name} ORDER BY first',
  )) {
    final from = row['first'] as int;
    if (from > first) return (first: first, through: from - 1);
    first = max(first, (row['last'] as int) + 1);
  }
  return (first: first, through: null);
}

List<IndexedGame> _read(_Slice games, List<int> dictionary) {
  final zlib = ZLibDecoder(dictionary: dictionary.isEmpty ? null : dictionary);
  return [
    for (final game in games)
      if (_readBlob(zlib, game.movetext) case final read)
        (
          id: game.id,
          result: game.result,
          shape: read?.shape,
          line: read?.line,
        ),
  ];
}

({GameShape shape, PackedLine line})? _readBlob(
  ZLibDecoder zlib,
  Uint8List movetext,
) {
  try {
    return readMovetext(utf8.decode(zlib.convert(movetext)));
  } on FormatException {
    return null;
  }
}
