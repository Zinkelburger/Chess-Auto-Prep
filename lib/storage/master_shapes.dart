/// The `shapes` table of the master games database: each game's material
/// changes and castling (`chess/game_shape.dart`), so `Material`,
/// `Imbalance`, `Bishops` and `Castling` rules read two million games in
/// well under a second without replaying one.
///
/// Shapes are kept a few thousand games to a row. A row covers the game ids
/// from `first` to `last` and holds, for each game it lists, the id's step
/// from the one before (a varint), a byte of castling (128 for a game whose
/// moves could not be read, which no rule keeps), the main line's plies,
/// and the events' length and bytes. Reading every row is a few hundred
/// blobs rather than two million rows, which is what makes the scan fast.
///
/// `master_games_import.dart` writes a game's shape in the transaction that
/// writes the game. Games imported before the table existed are indexed by
/// [indexShapes], a batch at a time, each batch one transaction: a stopped
/// or killed run keeps every batch it finished.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartchess/dartchess.dart';
import 'package:sqlite3/sqlite3.dart';

import '../chess/game_filter.dart';
import '../chess/game_shape.dart';
import 'master_games_import.dart';

/// Added after version 4 was fixed; the other readers ignore it.
const shapesTable =
    'CREATE TABLE IF NOT EXISTS shapes (first INTEGER PRIMARY KEY, '
    'last INTEGER NOT NULL, games INTEGER NOT NULL, data BLOB NOT NULL)';

/// Games to a row.
const shapeChunkGames = 4096;

const _unreadable = 0x80;

/// Whether the file has the table; one written before it existed has not
/// until something is imported or indexed.
bool hasShapes(Database db) => db
    .select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'shapes'",
    )
    .isNotEmpty;

/// How many games have a shape.
int shapedGames(Database db) => hasShapes(db)
    ? db.select('SELECT coalesce(sum(games), 0) AS n FROM shapes').first['n']
          as int
    : 0;

/// The shapes of games as they are written, in id order, into rows of
/// [shapeChunkGames].
final class ShapeWriter {
  ShapeWriter(this._db);

  final Database _db;
  final _games = <(int, GameShape?)>[];
  int? _first;

  /// The shape of the game just written as [id]; null when its moves could
  /// not be read. [from] is the first id the row covers when that is
  /// before [id].
  void add(int id, GameShape? shape, {int? from}) {
    _first ??= from ?? id;
    _games.add((id, shape));
    if (_games.length >= shapeChunkGames) flush();
  }

  /// Writes what is waiting as a row covering ids up to [through], or to
  /// its last game.
  void flush({int? through}) {
    final first = _first;
    if (first == null) return;
    final last = through ?? _games.last.$1;
    _db.execute('INSERT INTO shapes VALUES (?, ?, ?, ?)', [
      first,
      last,
      _games.length,
      encodeShapes(first, _games),
    ]);
    _games.clear();
    _first = through == null ? last + 1 : null;
  }
}

/// One row's blob: [games] in id order, the first no earlier than [first].
Uint8List encodeShapes(int first, List<(int, GameShape?)> games) {
  final out = BytesBuilder(copy: false);
  var before = first - 1;
  for (final (id, shape) in games) {
    _varint(out, id - before);
    before = id;
    out.addByte(shape?.castling ?? _unreadable);
    _varint(out, shape?.plies ?? 0);
    _varint(out, shape?.events.length ?? 0);
    if (shape != null) out.add(shape.events);
  }
  return out.takeBytes();
}

void _varint(BytesBuilder out, int value) {
  var rest = value;
  while (rest >= 0x80) {
    out.addByte(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  out.addByte(rest);
}

/// Which games pass each of [rules], all of them shape rules: one bit per
/// game id, `hits[rule][id >> 3] & (1 << (id & 7))`. A game without a shape
/// passes none, an `excludes` rule included.
List<Uint8List> shapeHits(Database db, List<HeaderRule> rules) {
  final top =
      db.select('SELECT coalesce(max(id), 0) AS n FROM games').first['n']
          as int;
  final hits = [for (final _ in rules) Uint8List((top >> 3) + 1)];
  if (!hasShapes(db)) return hits;
  final tests = [for (final rule in rules) rule.shapeTest];
  final negated = [for (final rule in rules) rule.rule == FilterRule.excludes];
  final rows = db.prepare('SELECT first, data FROM shapes');
  try {
    final cursor = rows.selectCursor();
    while (cursor.moveNext()) {
      _RowReader(
        cursor.current['data'] as Uint8List,
        cursor.current['first'] as int,
        top,
      ).mark(tests, negated, hits);
    }
  } finally {
    rows.close();
  }
  return hits;
}

/// One row of the table, read a game at a time.
final class _RowReader {
  _RowReader(this._data, int first, this._top) : _id = first - 1;

  final Uint8List _data;
  final int _top;
  int _id;
  var _at = 0;

  int _varint() {
    var value = 0;
    for (var shift = 0; ; shift += 7) {
      final byte = _data[_at++];
      value |= (byte & 0x7f) << shift;
      if (byte < 0x80) return value;
    }
  }

  /// Sets, in each of [hits], the bit of every game of the row that passes
  /// the test of the same index, or fails it where [negated].
  void mark(List<ShapeTest?> tests, List<bool> negated, List<Uint8List> hits) {
    while (_at < _data.length) {
      _id += _varint();
      final castling = _data[_at++];
      final plies = _varint();
      final length = _varint();
      final start = _at;
      _at += length;
      if (castling == _unreadable || _id > _top) continue;
      for (var rule = 0; rule < tests.length; rule++) {
        final test = tests[rule];
        if (test == null) continue;
        final passes = test.castling != null
            ? test.castling!(castling)
            : anyLastingMaterial(_data, start, _at, plies, test.state!);
        if (passes != negated[rule]) hits[rule][_id >> 3] |= 1 << (_id & 7);
      }
    }
  }
}

/// The shape of a stored main line (`1. e4 e5 2. Nf3`); null when a move
/// does not read.
GameShape? shapeOfMovetext(String movetext) {
  Position position = Chess.initial;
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
      yield token;
    }
  }

  try {
    return GameShape.ofMoves(played(), (_) => position.board.fen);
  } on FormatException {
    return null;
  }
}

/// Indexes the next games that have no shape, up to [workers] rows of
/// [chunk] games, and says how many it indexed and how many are still
/// without one. Runs off the UI isolate; the rows are worked out on
/// [workers] isolates at once and written in one transaction.
Future<({int indexed, int left})> indexShapes(
  String path, {
  int? workers,
  int chunk = shapeChunkGames,
}) async {
  final threads = workers ?? max(1, min(8, Platform.numberOfProcessors ~/ 2));
  final batch = withMasterGames(path, (db) => _nextBatch(db, threads, chunk));
  if (batch == null) return (indexed: 0, left: 0);
  final rows = await Future.wait([
    for (final slice in batch.slices)
      Isolate.run(() => _shapesOf(slice, batch.dictionary)),
  ]);
  return withMasterGames(path, (db) {
    db.execute('BEGIN IMMEDIATE');
    try {
      var first = batch.first;
      var indexed = 0;
      for (final (index, games) in rows.indexed) {
        final last = index == rows.length - 1 && batch.through != null
            ? batch.through!
            : games.last.$1;
        db.execute('INSERT INTO shapes VALUES (?, ?, ?, ?)', [
          first,
          last,
          games.length,
          encodeShapes(first, games),
        ]);
        indexed += games.length;
        first = last + 1;
      }
      if (rows.isEmpty) {
        // A stretch of ids with no games in it, closed so it is not read
        // again.
        db.execute('INSERT INTO shapes VALUES (?, ?, 0, ?)', [
          batch.first,
          batch.through,
          Uint8List(0),
        ]);
      }
      db.execute('COMMIT');
      final games = db.select('SELECT count(*) AS n FROM games').first['n'];
      return (indexed: indexed, left: (games as int) - shapedGames(db));
    } on Object {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  });
}

typedef _Slice = List<(int, Uint8List)>;

/// The next games without a shape: the first stretch of ids no row covers,
/// from [first] and, when another row follows it, [through] the id before
/// that row. Null when every game has one.
({int first, int? through, List<_Slice> slices, List<int> dictionary})?
_nextBatch(Database db, int workers, int chunk) {
  var first = 1;
  int? through;
  for (final row in db.select(
    'SELECT first, last FROM shapes ORDER BY first',
  )) {
    final from = row['first'] as int;
    if (from > first) {
      through = from - 1;
      break;
    }
    first = max(first, (row['last'] as int) + 1);
  }
  final limit = workers * chunk;
  final games = db.select(
    'SELECT id, movetext FROM games WHERE id >= ? AND id <= ? '
    'ORDER BY id LIMIT ?',
    [first, through ?? 0x7fffffffffffffff, limit],
  );
  if (games.isEmpty && through == null) return null;
  final slices = <_Slice>[];
  for (var at = 0; at < games.length; at += chunk) {
    slices.add([
      for (final row in games.skip(at).take(chunk))
        (row['id'] as int, row['movetext'] as Uint8List),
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
    slices: slices,
    dictionary: dictionary.isEmpty
        ? const []
        : dictionary.first['value'] as List<int>,
  );
}

List<(int, GameShape?)> _shapesOf(_Slice games, List<int> dictionary) {
  final zlib = ZLibDecoder(dictionary: dictionary.isEmpty ? null : dictionary);
  return [
    for (final (id, movetext) in games) (id, _shapeOfBlob(zlib, movetext)),
  ];
}

GameShape? _shapeOfBlob(ZLibDecoder zlib, Uint8List movetext) {
  try {
    return shapeOfMovetext(utf8.decode(zlib.convert(movetext)));
  } on FormatException {
    return null;
  }
}
