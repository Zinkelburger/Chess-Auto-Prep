/// A [GameFilter]'s rules as a condition on the `games` table of the master
/// games database: the same rules the PGN Viewer's Filter tab applies to an
/// open file, asked of two million games.
///
/// A rule SQLite can answer itself becomes SQL, so the common ones (a
/// player, a rating, a date, an ECO code, a result, a game length) use the
/// table's indexes and stop at the first page. The shape rules look a game
/// up in the bits `master_shapes.dart` worked out for all games at once.
/// Every other rule is asked in Dart of the rows SQLite hands over, with
/// [HeaderRule.keeps] exactly as the viewer does: a regular expression, and
/// a move sequence, which reads the stored moves.
///
/// SQLite is given no function of ours to call. A search nobody waits for
/// that does not stop by itself is killed (`master_reads.dart`), and an
/// isolate killed while SQLite is calling into it takes the whole process
/// down: SQLite carries on to the next row and calls again, which the VM
/// answers by aborting.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../chess/game_filter.dart';
import '../chess/move_sequence.dart';
import 'master_index.dart';
import 'master_reads.dart';
import 'master_shapes.dart';

/// Which games pass each shape rule of a filter, kept between the pages of
/// one search: [key] names the rules and [shaped] how many games had a
/// shape when they were read.
typedef ShapeHits = ({String key, int shaped, List<Uint8List> hits});

/// A condition on a row of `games`, with a `?` for each of [args].
typedef GameCondition = ({String sql, List<Object?> args});

/// What [filter] asks of a game: a condition SQLite answers, and the rules
/// only Dart can, asked of each row in turn by [walk].
final class GameQuery {
  /// Reads [filter] for [db]. [known] is what an earlier page of the same
  /// search found for the shape rules.
  GameQuery(this._db, GameFilter filter, {ShapeHits? known})
    : _any = filter.any {
    final rules = filter.active;
    final shapeRules = [
      for (final rule in rules)
        if (rule.readsShape && rule.shapeTest != null) rule,
    ];
    if (shapeRules.isNotEmpty) {
      final key = [
        for (final rule in shapeRules)
          '${rule.field}\n${rule.rule.name}\n${rule.value}',
      ].join('\n\n');
      final shaped = IndexTable.shapes.gamesIn(_db);
      hits = known != null && known.key == key && known.shaped == shaped
          ? known
          : (key: key, shaped: shaped, hits: shapeHits(_db, shapeRules));
    }
    // SQLite asks the conditions of a row in the order written and stops at
    // the first that settles it, so the shape bits go after the columns.
    final columns = <String>[];
    final shapes = <GameCondition>[];
    var shape = 0;
    for (final rule in rules) {
      if (rule.readsShape) {
        shapes.add(
          rule.shapeTest == null
              ? (sql: '0', args: const [])
              : hasBit(hits!.hits[shape++]),
        );
      } else if (_sql(rule) case final sql?) {
        columns.add(sql);
      } else {
        // Moves cost the most to read, so a header rule is asked first.
        _asked.insert(rule.field == movesField ? _asked.length : 0, rule);
      }
    }
    for (final (:sql, :args) in shapes) {
      columns.add(sql);
      _args.addAll(args);
    }
    _sqlPart = columns
        .map((sql) => '($sql)')
        .join(filter.any ? ' OR ' : ' AND ');
  }

  final MasterReads _db;

  final bool _any;

  /// The rules SQLite can answer, joined as the filter joins them; empty
  /// when there are none.
  late final String _sqlPart;
  final _args = <Object?>[];

  /// The rules only Dart can answer.
  final _asked = <HeaderRule>[];

  /// What the shape rules found, to hand to the next page's query.
  ShapeHits? hits;

  /// The whole filter as one condition; null when Dart has to be asked too,
  /// which [walk] does.
  GameCondition? get condition => _asked.isEmpty
      ? (sql: _sqlPart.isEmpty ? '1' : '($_sqlPart)', args: _args)
      : null;

  /// Visits the id of every game that passes the filter and [also], in
  /// [order], until [visit] answers false.
  void walk(GameCondition also, bool Function(int id) visit, {String? order}) {
    // With `any`, a row SQLite's rules keep needs no more asking and one
    // they turn down may still pass, so their answer comes along with it.
    final settles = _any && _asked.isNotEmpty && _sqlPart.isNotEmpty;
    final narrows = !settles && _sqlPart.isNotEmpty;
    final columns = {
      for (final rule in _asked)
        for (final header in rule.headersRead) header,
    }.toList();
    final readsMoves = _asked.any((rule) => rule.field == movesField);
    final sql =
        'SELECT id, ${settles ? '($_sqlPart)' : '0'}, '
        '${readsMoves ? 'movetext' : 'NULL'}'
        '${[for (final header in columns) ', ${_columns[header]}'].join()} '
        'FROM games WHERE ${also.sql}${narrows ? ' AND ($_sqlPart)' : ''}'
        '${order == null ? '' : ' ORDER BY $order'}';
    _db.using(sql, (statement) {
      final rows = statement.selectCursor([
        if (settles) ..._args,
        ...also.args,
        if (narrows) ..._args,
      ]);
      while (rows.moveNext()) {
        _db.goOn();
        final row = rows.current;
        String? header(String name) {
          final value = row.columnAt(3 + columns.indexOf(name));
          return value == null ? null : '$value';
        }

        bool keeps(HeaderRule rule) => rule.field == movesField
            ? _playsMoves(rule, row.columnAt(2))
            : rule.keeps(header);
        final kept =
            _asked.isEmpty ||
            row.columnAt(1) == 1 ||
            (_any ? _asked.any(keeps) : _asked.every(keeps));
        if (kept && !visit(row.columnAt(0) as int)) return;
      }
    });
  }

  static const _columns = {
    'White': 'white',
    'Black': 'black',
    'Event': 'event',
    'Site': 'site',
    'Round': 'round',
    'Date': 'date',
    'Result': 'result',
    'ECO': 'eco',
    'WhiteElo': 'white_elo',
    'BlackElo': 'black_elo',
  };

  static const _ratings = {'white_elo', 'black_elo'};

  /// [rule] as SQL, its values added to [_args]; null when only
  /// [HeaderRule.keeps] can answer it.
  String? _sql(HeaderRule rule) {
    final value = rule.value.trim();
    final before = _args.length;
    final sql = switch (rule.field) {
      movesField => _length(rule, value),
      playerField => _player(rule),
      ratingField => _both(rule, value),
      gameTypeField => _gameType(rule),
      final field => switch (_columns[field]) {
        // A header the database does not keep is an empty one.
        null => rule.keepsText('') ? '1' : '0',
        final column when _ratings.contains(column) => _number(
          column,
          rule.rule,
          value,
        ),
        final column => _text(column, rule.rule, value, date: field == 'Date'),
      },
    };
    if (sql == null) _args.length = before;
    return sql;
  }

  String? _length(HeaderRule rule, String value) {
    final moves = num.tryParse(value);
    if (moves == null) return null;
    _args.add(moves);
    return switch (rule.rule) {
      FilterRule.atLeast => '(ply_count + 1) / 2 >= ?',
      FilterRule.atMost => '(ply_count + 1) / 2 <= ?',
      _ => null,
    };
  }

  String? _player(HeaderRule rule) {
    final names = [
      for (final name in rule.value.split(';'))
        if (name.trim().isNotEmpty) name.trim(),
    ];
    final excludes = rule.rule == FilterRule.excludes;
    if (names.isEmpty) return excludes ? '1' : '0';
    final parts = <String>[];
    for (final name in names) {
      final white = _text('white', rule.rule, name);
      final black = _text('black', rule.rule, name);
      if (white == null || black == null) return null;
      parts.add(excludes ? '($white AND $black)' : '($white OR $black)');
    }
    return parts.join(excludes ? ' AND ' : ' OR ');
  }

  String? _both(HeaderRule rule, String value) {
    final white = _number('white_elo', rule.rule, value);
    final black = _number('black_elo', rule.rule, value);
    return white == null || black == null ? null : '$white AND $black';
  }

  /// The stored `authority` is [gameTypeOf] of the game's headers, so the
  /// rule is asked of the three names once rather than of every game.
  String _gameType(HeaderRule rule) {
    final types = [
      for (final (type, name) in gameTypes.indexed)
        if (rule.keepsText(name)) type,
    ];
    return types.isEmpty ? '0' : 'authority IN (${types.join(', ')})';
  }

  /// A rating column, which is a number or missing; a missing rating fails
  /// every comparison, as an unknown one does in a file.
  String? _number(String column, FilterRule rule, String value) {
    final number = num.tryParse(value);
    if (number == null) return null;
    final sql = switch (rule) {
      FilterRule.atLeast => '$column >= ?',
      FilterRule.atMost => '$column <= ?',
      // A file holds the rating as it is written, so 2600.0 is not 2600.
      FilterRule.equals when number is int && '$number' == value =>
        '$column = ?',
      _ => null,
    };
    if (sql != null) _args.add(number);
    return sql;
  }

  /// A text column. SQLite folds case for ASCII only, so a value with
  /// other letters is left to Dart, which folds them all.
  String? _text(
    String column,
    FilterRule rule,
    String value, {
    bool date = false,
  }) {
    if (value.codeUnits.any((unit) => unit >= 0x80)) return null;
    const known = "!= '' AND";
    switch (rule) {
      case FilterRule.contains:
        _args.add(value.toLowerCase());
        return 'instr(lower($column), ?) > 0';
      case FilterRule.excludes:
        _args.add(value.toLowerCase());
        return 'instr(lower($column), ?) = 0';
      case FilterRule.equals:
        _args.add(value);
        return '$column = ? COLLATE NOCASE';
      case FilterRule.startsWith:
        _args.add(
          '${value.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%',
        );
        return "$column LIKE ? ESCAPE '\\'";
      case FilterRule.atLeast:
        // Two numbers compare as numbers in a file; a date never is one.
        if (!date && num.tryParse(value) != null) return null;
        _args.add(value);
        return "$column >= ? AND $column $known $column NOT LIKE '?%'";
      case FilterRule.atMost:
        if (!date && num.tryParse(value) != null) return null;
        if (date) {
          // `≤ 2023` keeps all of 2023, as in a file.
          _args
            ..add(value.length)
            ..add(value);
          return 'substr($column, 1, ?) <= ? AND $column $known '
              "$column NOT LIKE '?%'";
        }
        _args.add(value);
        return "$column <= ? AND $column $known $column NOT LIKE '?%'";
      case FilterRule.regex:
        return null;
    }
  }

  /// Whether the game whose stored moves are [movetext] passes [rule], which
  /// asks for a sequence of moves.
  bool _playsMoves(HeaderRule rule, Object? movetext) {
    final String text;
    try {
      text = utf8.decode(_zlib.convert(movetext! as List<int>));
    } on FormatException {
      return false;
    }
    // Most games play none of a typed sequence: one that lacks any of its
    // moves is settled without reading it move by move.
    final needed = _needed[rule] ??= (moves: _movesNeeded(rule));
    if (needed.moves case final moves? when !moves.every(text.contains)) {
      return rule.rule == FilterRule.excludes;
    }
    return rule.keeps(
      (_) => null,
      moves: [
        for (final token in text.split(' '))
          if (token.isNotEmpty && !token.endsWith('.')) normalSan(token),
      ],
    );
  }

  final _needed = <HeaderRule, ({List<String>? moves})>{};
  late final _zlib = ZLibDecoder(dictionary: _dictionary);

  /// The moves a game must hold, as text, for [rule]'s sequence to be in
  /// it; null when the rule is no sequence. A stored move is the SAN with
  /// at most a check mark after it, so it holds the bare SAN typed;
  /// castling, which files spell two ways, is left to the full reading.
  static List<String>? _movesNeeded(HeaderRule rule) => switch (rule.rule) {
    FilterRule.contains ||
    FilterRule.excludes ||
    FilterRule.equals ||
    FilterRule.startsWith => [
      for (final group in MoveSequence.parse(rule.value).groups)
        for (final move in group)
          if (!move.startsWith('O-O')) move,
    ],
    _ => null,
  };

  late final List<int>? _dictionary = () {
    final rows = _db.select(
      "SELECT value FROM meta WHERE key = 'movetext_dict'",
    );
    final value = rows.isEmpty ? null : rows.first['value'];
    return value is List<int> && value.isNotEmpty ? value : null;
  }();
}

/// The condition that a game's id has its bit in [bits]. SQLite reads a
/// byte of a bound blob in place, so each game gets one.
GameCondition hasBit(Uint8List bits) {
  final bytes = Uint8List(bits.length << 3);
  for (var id = 0; id < bytes.length; id++) {
    bytes[id] = (bits[id >> 3] >> (id & 7)) & 1;
  }
  return (sql: "substr(?, id + 1, 1) = x'01'", args: [bytes]);
}
