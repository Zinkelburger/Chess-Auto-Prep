/// Which games of a collection a list shows: rules on their header values,
/// as the old PGN Viewer's `Filter` tab wrote them. Pure values; the owner
/// that applies one to the open file is `workspace/explorer/file_filter.dart`.
library;

import 'package:collection/collection.dart';

import 'fen.dart';
import 'game_shape.dart';
import 'move_sequence.dart';

/// How a rule compares a header with the value typed. `≥` and `≤` compare
/// numbers as numbers — a rating of 2400 is at least 500 — and anything
/// else, such as a `YYYY.MM.DD` date, as text, which orders dates.
enum FilterRule {
  contains('contains'),
  excludes('excludes'),
  equals('is'),
  startsWith('starts with'),
  regex('regex'),
  atLeast('≥'),
  atMost('≤');

  const FilterRule(this.label);

  /// What the rule is called where it is chosen and on its chip.
  final String label;
}

/// Not a header: a rule on this field matches a player of either colour,
/// and its value may name several players split by `;` (a comma is inside
/// `Carlsen, Magnus`).
const playerField = 'Player';

/// Not a header either: a rule on this field reads the game's main line.
/// Its value is a move sequence (`move_sequence.dart`) for `contains`,
/// `excludes`, `is` and `starts with`, a pattern over the moves written
/// out for `regex`, and a number of moves for `≥` and `≤`.
const movesField = 'Moves';

/// Not a header: a rule on this field asks it of both players' ratings,
/// so `≥ 2600` keeps games between two players of at least 2600.
const ratingField = 'Rating';

/// Not a header: where and how fast the game was played, one of
/// [gameTypes], told from the `Site` and `Event` headers.
const gameTypeField = 'GameType';

/// Not headers: rules on these read the game's shape (`game_shape.dart`).
/// [materialField] is the pieces on the whole board (`RP vs R`),
/// [imbalanceField] what each side has that the other has not (`R vs BN`),
/// [bishopsField] one bishop each on [bishopChoices], and [castlingField]
/// one of [castlingChoices]. `excludes` keeps the games without it; every
/// other rule keeps the games with it.
const materialField = 'Material';
const imbalanceField = 'Imbalance';
const bishopsField = 'Bishops';
const castlingField = 'Castling';
const shapeFields = {
  materialField,
  imbalanceField,
  bishopsField,
  castlingField,
};

/// The fields a rule is usually about, with what a person calls each; a
/// rule may name any other header as it is spelled in the file.
const filterFields = {
  playerField: 'Player',
  movesField: 'Moves',
  'White': 'White',
  'Black': 'Black',
  ratingField: 'Both ratings',
  'WhiteElo': 'White rating',
  'BlackElo': 'Black rating',
  'Date': 'Date',
  'Event': 'Event',
  'Site': 'Site',
  'Result': 'Result',
  'ECO': 'ECO',
  'Opening': 'Opening',
  gameTypeField: 'Game type',
  materialField: 'Material',
  imbalanceField: 'Imbalance',
  bishopsField: 'Bishops',
  castlingField: 'Castling',
};

/// What [gameTypeField] calls a game: over the board at a classical time
/// control, over the board faster, or on the internet.
const gameTypes = ['Classical', 'Rapid or blitz', 'Online'];

/// Which of [gameTypes] a game with these headers is. TWIC marks internet
/// games with a site ending in `INT`; a fast game says so in its event.
int gameTypeOf(String site, String event) {
  if (site.trimRight().toUpperCase().endsWith('INT')) return 2;
  return _fastEvent.hasMatch(event) ? 1 : 0;
}

final _fastEvent = RegExp(
  'blitz|rapid|bullet|armageddon|titled tue|esports',
  caseSensitive: false,
);

/// The rules that say something of [field]: a shape either is in a game or
/// is not; every other field takes them all.
List<FilterRule> rulesOf(String field) => shapeFields.contains(field)
    ? const [FilterRule.equals, FilterRule.excludes]
    : FilterRule.values;

/// The rule a row starts with once [field] is picked: a rating is compared,
/// a value from a short list is matched whole, anything else is searched.
FilterRule defaultRuleOf(String field) => switch (field) {
  ratingField || 'WhiteElo' || 'BlackElo' => FilterRule.atLeast,
  'Result' || gameTypeField => FilterRule.equals,
  _ when shapeFields.contains(field) => FilterRule.equals,
  _ => FilterRule.contains,
};

/// How to write [field]'s value, where that is a notation; said on hover.
String? valueHelpOf(String field) => switch (field) {
  materialField =>
    'All the pieces on the board, each side by letter: RP vs R. '
        'M is a bishop or a knight. Pawns count only when one is typed.',
  imbalanceField =>
    'What each side has that the other has not: R vs BN. '
        'M is a bishop or a knight. Pawns count only when one is typed.',
  bishopsField => 'One bishop each, on squares of these colours.',
  movesField =>
    'A move sequence: 1.e4 c5 2.Nf3. Write … between moves that may be '
        'any distance apart. With ≥ or ≤, a number of moves.',
  _ => null,
};

/// What a value box suggests for [field] whatever the games hold; null for
/// a field whose values come from the games.
List<String>? fixedValuesOf(String field) => switch (field) {
  'Result' => const ['1-0', '1/2-1/2', '0-1'],
  gameTypeField => gameTypes,
  materialField => materialExamples,
  imbalanceField => imbalanceExamples,
  bishopsField => bishopChoices,
  castlingField => castlingChoices,
  _ => null,
};

/// What a person calls [field]: its name in [filterFields], else the header
/// as the file spells it.
String fieldLabel(String field) => filterFields[field] ?? field;

/// One condition: [field] compared with [value] by [rule]. A rule with no
/// value keeps every game, so a row being filled in hides nothing.
final class HeaderRule {
  const HeaderRule({
    this.field = playerField,
    this.rule = FilterRule.contains,
    this.value = '',
  });

  /// A header name, or [playerField].
  final String field;
  final FilterRule rule;
  final String value;

  bool get isBlank => value.trim().isEmpty;

  /// Whether the rule reads the game's shape rather than its headers.
  bool get readsShape => shapeFields.contains(field);

  /// The headers [keeps] may ask a game for.
  List<String> get headersRead => switch (field) {
    _ when isBlank || field == movesField || readsShape => const [],
    ratingField => const ['WhiteElo', 'BlackElo'],
    gameTypeField => const ['Site', 'Event'],
    playerField => const ['White', 'Black'],
    _ => [field],
  };

  /// What the rule asks of a shape; null when it is not a shape rule or
  /// its value names nothing, which keeps no game.
  ShapeTest? get shapeTest {
    if (_shapeTests.length > 32) _shapeTests.clear();
    return _shapeTests.putIfAbsent(
      (field, value),
      () => switch (field) {
        materialField => materialTest(value),
        imbalanceField => imbalanceTest(value),
        bishopsField => bishopsTest(value),
        castlingField => castlingTest(value),
        _ => null,
      },
    );
  }

  HeaderRule copyWith({String? field, FilterRule? rule, String? value}) =>
      HeaderRule(
        field: field ?? this.field,
        rule: rule ?? this.rule,
        value: value ?? this.value,
      );

  /// Whether a game whose header values are [headers] and whose main line
  /// is [moves] (normalised SANs, see [normalSan]) passes. A rule on
  /// [movesField] keeps nothing when it is not given the moves, and a shape
  /// rule nothing when it is not given the [shape].
  ///
  /// On [playerField] a game passes when any name typed matches either
  /// player — except for `excludes`, where every name must be missing from
  /// both, which is what "player excludes X" means.
  bool keeps(
    String? Function(String header) headers, {
    List<String>? moves,
    GameShape? shape,
  }) {
    if (isBlank) return true;
    if (field == movesField) return moves != null && _playsMoves(moves);
    if (readsShape) return shape != null && keepsShape(shape);
    if (field == ratingField) {
      return _matches(headers('WhiteElo') ?? '', value) &&
          _matches(headers('BlackElo') ?? '', value);
    }
    if (field == gameTypeField) {
      return keepsText(
        gameTypes[gameTypeOf(headers('Site') ?? '', headers('Event') ?? '')],
      );
    }
    if (field != playerField) return _matches(headers(field) ?? '', value);
    final names = [
      for (final name in value.split(';'))
        if (name.trim().isNotEmpty) name.trim(),
    ];
    final white = headers('White') ?? '';
    final black = headers('Black') ?? '';
    bool either(String name) => _matches(white, name) || _matches(black, name);
    bool both(String name) => _matches(white, name) && _matches(black, name);
    return rule == FilterRule.excludes ? names.every(both) : names.any(either);
  }

  /// Whether a game of this [shape] passes a shape rule.
  bool keepsShape(GameShape shape) {
    final test = shapeTest;
    if (test == null) return false;
    return test.passes(shape) != (rule == FilterRule.excludes);
  }

  /// Whether [text], standing for a header's value, passes the rule.
  bool keepsText(String text) => _matches(text, value);

  bool _playsMoves(List<String> line) {
    final sequence = MoveSequence.parse(value);
    return switch (rule) {
      FilterRule.contains => sequence.endIn(line) != null,
      FilterRule.excludes => sequence.endIn(line) == null,
      FilterRule.equals =>
        sequence.endIn(line, fromStart: true, toEnd: true) != null,
      FilterRule.startsWith => sequence.endIn(line, fromStart: true) != null,
      FilterRule.regex =>
        _pattern(value.trim())?.hasMatch(line.join(' ')) ?? false,
      FilterRule.atLeast => _ordered('${(line.length + 1) ~/ 2}', value) >= 0,
      FilterRule.atMost => _ordered('${(line.length + 1) ~/ 2}', value) <= 0,
    };
  }

  /// How many plies of [line] this rule's sequence covers, where a game that
  /// passes it first plays it; null when the rule is not a sequence or the
  /// line does not play it.
  int? reachIn(List<String> line) {
    if (field != movesField || isBlank) return null;
    final sequence = MoveSequence.parse(value);
    return switch (rule) {
      FilterRule.contains => sequence.endIn(line),
      FilterRule.startsWith => sequence.endIn(line, fromStart: true),
      _ => null,
    };
  }

  bool _matches(String header, String query) {
    final have = header.trim();
    final want = query.trim();
    return switch (rule) {
      FilterRule.contains => have.toLowerCase().contains(want.toLowerCase()),
      FilterRule.excludes => !have.toLowerCase().contains(want.toLowerCase()),
      FilterRule.equals => have.toLowerCase() == want.toLowerCase(),
      FilterRule.startsWith => have.toLowerCase().startsWith(
        want.toLowerCase(),
      ),
      FilterRule.regex => _pattern(want)?.hasMatch(have) ?? false,
      FilterRule.atLeast => !_unknown(have) && _ordered(have, want) >= 0,
      FilterRule.atMost =>
        !_unknown(have) && _ordered(_upTo(have, want), want) <= 0,
    };
  }

  /// A date no longer than the one typed, so `Date ≤ 2023` keeps the whole
  /// of 2023 rather than stopping before `2023.01.01`.
  String _upTo(String have, String want) =>
      dateFields.contains(field) && have.length > want.length
      ? have.substring(0, want.length)
      : have;

  @override
  bool operator ==(Object other) =>
      other is HeaderRule &&
      other.field == field &&
      other.rule == rule &&
      other.value == value;

  @override
  int get hashCode => Object.hash(field, rule, value);
}

/// A pattern that does not compile matches nothing, rather than every game.
/// Each is compiled once, not once a game: a filter runs over every game of
/// the file on each change.
RegExp? _pattern(String source) {
  if (_patterns.length > 32) _patterns.clear();
  return _patterns.putIfAbsent(source, () {
    try {
      return RegExp(source, caseSensitive: false);
    } on FormatException {
      return null;
    }
  });
}

final _patterns = <String, RegExp?>{};

/// Each shape rule's value is read once, not once a game.
final _shapeTests = <(String, String), ShapeTest?>{};

/// The headers that hold a `YYYY.MM.DD` date.
const dateFields = {'Date', 'EventDate', 'UTCDate'};

/// Whether a header says nothing: empty, or `?` / `????.??.??` as PGN
/// writes an unknown rating or date. Such a game fails both `≥` and `≤`:
/// an unrated game is neither at least 2200 nor at most 1500.
bool _unknown(String header) => header.isEmpty || header.startsWith('?');

/// [a] against [b]: as numbers when both are, else as text, which orders
/// `YYYY.MM.DD` dates.
int _ordered(String a, String b) {
  final x = num.tryParse(a);
  final y = num.tryParse(b);
  if (x != null && y != null) return x.compareTo(y);
  return a.compareTo(b);
}

/// Every rule of a list at once, or any one of them.
final class GameFilter {
  const GameFilter({this.rules = const [], this.any = false, this.position});

  static const none = GameFilter();

  final List<HeaderRule> rules;

  /// A captured mainline position, intersected with the header rules.
  /// Counters do not matter; side, castling and en passant do.
  final Fen? position;

  /// A game passes when one rule keeps it, rather than all of them.
  final bool any;

  /// The rules that say something.
  List<HeaderRule> get active => [
    for (final rule in rules)
      if (!rule.isBlank) rule,
  ];

  /// Whether the filter keeps every game.
  bool get isEmpty => active.isEmpty && position == null;

  GameFilter copyWith({
    List<HeaderRule>? rules,
    bool? any,
    Fen? position,
    bool clearPosition = false,
  }) => GameFilter(
    rules: rules ?? this.rules,
    any: any ?? this.any,
    position: clearPosition ? null : position ?? this.position,
  );

  /// Whether some rule reads the games' main lines, which then have to be
  /// given to [keeps].
  bool get readsMoves => active.any((rule) => rule.field == movesField);

  /// Whether some rule reads the games' shapes, which then have to be
  /// given to [keeps].
  bool get readsShape => active.any((rule) => rule.readsShape);

  /// The headers [keeps] may ask a game for, each once.
  Set<String> get headersRead => {
    for (final rule in rules) ...rule.headersRead,
  };

  bool keeps(
    String? Function(String header) headers, {
    List<String>? moves,
    GameShape? shape,
  }) {
    final rules = active;
    if (rules.isEmpty) return true;
    bool keeps(HeaderRule rule) =>
        rule.keeps(headers, moves: moves, shape: shape);
    return any ? rules.any(keeps) : rules.every(keeps);
  }

  /// Where a game whose main line is [line] should open: after the first
  /// move sequence a rule found in it, or null.
  int? reachIn(List<String> line) {
    for (final rule in active) {
      if (rule.reachIn(line) case final end?) return end;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is GameFilter &&
      other.any == any &&
      other.position == position &&
      const ListEquality<HeaderRule>().equals(other.rules, rules);

  @override
  int get hashCode => Object.hash(any, Object.hashAll(rules));
}
