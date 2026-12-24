/// A [GameFilter]'s rules as a condition on the `games` table of the master
/// games database: the same rules the PGN Viewer's Filter tab applies to an
/// open file, asked of two million games.
///
/// A rule SQLite can answer itself becomes SQL, so the common ones (a
/// player, a rating, a date, an ECO code, a result, a game length) use the
/// table's indexes and stop at the first page. Every other rule becomes a
/// function SQLite calls with the row, which asks [HeaderRule.keeps] exactly
/// as the viewer does: a regular expression, a move sequence (which reads
/// the stored moves), and the shape rules, which look the game up in the
/// bits `master_shapes.dart` worked out for all games at once.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../chess/game_filter.dart';
import '../chess/move_sequence.dart';
import 'master_index.dart';
import 'master_shapes.dart';

/// Which games pass each shape rule of a filter, kept between the pages of
/// one search: [key] names the rules and [shaped] how many games had a
/// shape when they were read.
typedef ShapeHits = ({String key, int shaped, List<Uint8List> hits});

/// The condition [filter] asks of a game, ready to put after `WHERE`.
final class GameQuery {
  /// Reads [filter] for [db], on which it registers the functions the
  /// condition calls. [known] is what an earlier page of the same search
  /// found for the shape rules.
  GameQuery(this._db, GameFilter filter, {ShapeHits? known}) {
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
    var shape = 0;
    final conditions = [
      for (final (index, rule) in rules.indexed)
        if (rule.readsShape)
          (
            _Cost.bits,
            rule.shapeTest == null
                ? '0'
                : hasBit(_db, 'rule$index', hits!.hits[shape++]),
          )
        else if (_sql(rule) case final sql?)
          (_Cost.sql, sql)
        else
          (
            rule.field == movesField ? _Cost.moves : _Cost.headers,
            _asked('rule$index', rule),
          ),
    ];
    // SQLite asks the conditions of a row in the order written and stops at
    // the first that settles it, so the cheap ones go first: a rating
    // beside a move sequence unpacks the moves of the rated games only.
    // Only SQL conditions carry [args], and they keep their order.
    final ordered = [
      for (final cost in _Cost.values)
        for (final (of, sql) in conditions)
          if (of == cost) sql,
    ];
    where = ordered.isEmpty
        ? '1'
        : ordered.map((c) => '($c)').join(filter.any ? ' OR ' : ' AND ');
  }

  final Database _db;

  /// The condition, with a `?` for each of [args].
  late final String where;
  final args = <Object?>[];

  /// What the shape rules found, to hand to the next page's query.
  ShapeHits? hits;

  /// Whether the filter keeps every game.
  bool get keepsAll => where == '1';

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

  /// [rule] as SQL, its values added to [args]; null when only
  /// [HeaderRule.keeps] can answer it.
  String? _sql(HeaderRule rule) {
    final value = rule.value.trim();
    final before = args.length;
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
    if (sql == null) args.length = before;
    return sql;
  }

  String? _length(HeaderRule rule, String value) {
    final moves = num.tryParse(value);
    if (moves == null) return null;
    args.add(moves);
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
    if (sql != null) args.add(number);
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
        args.add(value.toLowerCase());
        return 'instr(lower($column), ?) > 0';
      case FilterRule.excludes:
        args.add(value.toLowerCase());
        return 'instr(lower($column), ?) = 0';
      case FilterRule.equals:
        args.add(value);
        return '$column = ? COLLATE NOCASE';
      case FilterRule.startsWith:
        args.add(
          '${value.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%',
        );
        return "$column LIKE ? ESCAPE '\\'";
      case FilterRule.atLeast:
        // Two numbers compare as numbers in a file; a date never is one.
        if (!date && num.tryParse(value) != null) return null;
        args.add(value);
        return "$column >= ? AND $column $known $column NOT LIKE '?%'";
      case FilterRule.atMost:
        if (!date && num.tryParse(value) != null) return null;
        if (date) {
          // `≤ 2023` keeps all of 2023, as in a file.
          args
            ..add(value.length)
            ..add(value);
          return 'substr($column, 1, ?) <= ? AND $column $known '
              "$column NOT LIKE '?%'";
        }
        args.add(value);
        return "$column <= ? AND $column $known $column NOT LIKE '?%'";
      case FilterRule.regex:
        return null;
    }
  }

  /// A function that asks [rule] of the row itself: of its headers, or for
  /// a move sequence of its stored moves.
  String _asked(String name, HeaderRule rule) {
    if (rule.field == movesField) {
      final zlib = ZLibDecoder(dictionary: _dictionary);
      final needed = _movesNeeded(rule);
      _db.createFunction(
        functionName: name,
        argumentCount: const AllowedArgumentCount(1),
        deterministic: true,
        function: (row) {
          final String text;
          try {
            text = utf8.decode(zlib.convert(row[0]! as List<int>));
          } on FormatException {
            return 0;
          }
          // Most games play none of a typed sequence: one that lacks any of
          // its moves is settled without reading it move by move.
          if (needed != null && !needed.every(text.contains)) {
            return rule.rule == FilterRule.excludes ? 1 : 0;
          }
          final moves = [
            for (final token in text.split(' '))
              if (token.isNotEmpty && !token.endsWith('.')) normalSan(token),
          ];
          return rule.keeps((_) => null, moves: moves) ? 1 : 0;
        },
      );
      return '$name(movetext)';
    }
    final columns = _columns.values.toList();
    final at = {
      for (final (index, header) in _columns.keys.indexed) header: index,
    };
    _db.createFunction(
      functionName: name,
      argumentCount: AllowedArgumentCount(columns.length),
      deterministic: true,
      function: (row) {
        String? header(String name) {
          final index = at[name];
          final value = index == null ? null : row[index];
          return value == null ? null : '$value';
        }

        return rule.keeps(header) ? 1 : 0;
      },
    );
    return '$name(${columns.join(', ')})';
  }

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

/// The condition that a game's id has its bit in [bits], asked through a
/// function [name] registered on [db].
String hasBit(Database db, String name, Uint8List bits) {
  db.createFunction(
    functionName: name,
    argumentCount: const AllowedArgumentCount(1),
    deterministic: true,
    function: (row) {
      final id = row[0]! as int;
      final byte = id >> 3;
      return byte < bits.length && bits[byte] & (1 << (id & 7)) != 0 ? 1 : 0;
    },
  );
  return '$name(id)';
}

/// What a condition costs to ask of one row, cheapest first: SQL over the
/// row's own columns, a look in the shape bits, a function over its
/// headers, and one that unpacks its moves.
enum _Cost { sql, bits, headers, moves }
