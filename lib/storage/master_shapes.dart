/// The `shapes` table of the master games database: each game's material
/// changes and castling (`chess/game_shape.dart`), so `Material`,
/// `Imbalance`, `Bishops` and `Castling` rules read two million games in
/// well under a second without replaying one.
///
/// Rows and how they are written are `master_index.dart`'s. Each game is its
/// id's step, a byte of castling (or [unreadableGame]), the main line's
/// plies, and the events' length and bytes.
library;

import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../chess/game_filter.dart';
import '../chess/game_shape.dart';
import 'master_index.dart';

/// One row's blob: [games] in id order, the first no earlier than [first].
Uint8List encodeShapes(int first, List<IndexedGame> games) {
  final out = BytesBuilder(copy: false);
  var before = first - 1;
  for (final IndexedGame(:id, :shape) in games) {
    writeVarint(out, id - before);
    before = id;
    out.addByte(shape?.castling ?? unreadableGame);
    writeVarint(out, shape?.plies ?? 0);
    writeVarint(out, shape?.events.length ?? 0);
    if (shape != null) out.add(shape.events);
  }
  return out.takeBytes();
}

/// Which games pass each of [rules], all of them shape rules: one bit per
/// game id, `hits[rule][id >> 3] & (1 << (id & 7))`. A game without a shape
/// passes none, an `excludes` rule included.
List<Uint8List> shapeHits(Database db, List<HeaderRule> rules) {
  final top =
      db.select('SELECT coalesce(max(id), 0) AS n FROM games').first['n']
          as int;
  final hits = [for (final _ in rules) Uint8List((top >> 3) + 1)];
  if (!IndexTable.shapes.isIn(db)) return hits;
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
      if (castling == unreadableGame || _id > _top) continue;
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
