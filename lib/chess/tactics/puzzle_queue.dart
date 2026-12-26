import 'dart:math';

import '../fen.dart';
import 'puzzle.dart';

/// Which puzzles a session plays and in what order: the practice queue, kept
/// between launches. The defaults are blunders, mistakes and custom puzzles
/// of every date, one-star puzzles hidden.
final class PuzzleFilter {
  const PuzzleFilter({
    this.random = false,
    this.groupByGame = true,
    this.kinds = const {
      MistakeKind.blunder,
      MistakeKind.mistake,
      MistakeKind.custom,
    },
    this.hideOneStar = true,
    this.days,
  });

  /// Shuffled among the new, the failed and the solved, instead of the
  /// newest game first.
  final bool random;

  /// Puzzles from one game play one after another, in move order.
  final bool groupByGame;

  final Set<MistakeKind> kinds;
  final bool hideOneStar;

  /// Only games played in the last this many days, today being the first;
  /// null for every date, as a set starts: an old set opened for the first
  /// time must not look empty. Puzzles with no date always pass.
  final int? days;

  static const defaults = PuzzleFilter();

  PuzzleFilter copyWith({
    bool? random,
    bool? groupByGame,
    Set<MistakeKind>? kinds,
    bool? hideOneStar,
    int? Function()? days,
  }) => PuzzleFilter(
    random: random ?? this.random,
    groupByGame: groupByGame ?? this.groupByGame,
    kinds: kinds ?? this.kinds,
    hideOneStar: hideOneStar ?? this.hideOneStar,
    days: days == null ? this.days : days(),
  );

  /// Whether it is other than it starts.
  bool get narrowed =>
      random != defaults.random ||
      groupByGame != defaults.groupByGame ||
      hideOneStar != defaults.hideOneStar ||
      days != null ||
      kinds.length != defaults.kinds.length ||
      !kinds.containsAll(defaults.kinds);

  /// Whether [puzzle] is one a session plays, on [today].
  bool admits(Puzzle puzzle, DateTime today) {
    if (hideOneStar && puzzle.stats.stars == 1) return false;
    if (!kinds.contains(puzzle.kind)) return false;
    return _recent(puzzle, today);
  }

  bool _recent(Puzzle puzzle, DateTime today) {
    final window = days;
    final played = puzzle.playedOn;
    if (window == null || played == null || puzzle.kind == MistakeKind.custom) {
      return true;
    }
    final cutoff = DateTime(
      today.year,
      today.month,
      today.day - min<int>(window, _mostDays) + 1,
    );
    return !played.isBefore(cutoff);
  }

  Map<String, Object?> toJson() => {
    'order': random ? 'random' : 'newest',
    'groupByGame': groupByGame,
    'kinds': [
      for (final kind in MistakeKind.values)
        if (kinds.contains(kind)) kind.name,
    ],
    'hideOneStar': hideOneStar,
    'days': days,
  };

  /// Reads what [toJson] wrote; anything missing or wrong keeps its default.
  factory PuzzleFilter.fromJson(Object? json) {
    if (json is! Map<String, Object?>) return defaults;
    final kinds = json['kinds'];
    return PuzzleFilter(
      random: json['order'] == 'random',
      groupByGame: _bool(json['groupByGame'], defaults.groupByGame),
      kinds: kinds is List
          ? {for (final name in kinds) ?MistakeKind.values.asNameMap()[name]}
          : defaults.kinds,
      hideOneStar: _bool(json['hideOneStar'], defaults.hideOneStar),
      // A null that was written means every date; one that was not is a
      // file from before the window was kept, which gets the default.
      days: switch (json['days']) {
        final int days when days > 0 => days,
        null when json.containsKey('days') => null,
        _ => defaults.days,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PuzzleFilter &&
      other.random == random &&
      other.groupByGame == groupByGame &&
      other.kinds.length == kinds.length &&
      other.kinds.containsAll(kinds) &&
      other.hideOneStar == hideOneStar &&
      other.days == days;

  @override
  int get hashCode => Object.hash(
    random,
    groupByGame,
    Object.hashAllUnordered(kinds),
    hideOneStar,
    days,
  );
}

/// A century, which is every game: a typed number may be longer than a date
/// can count back.
const _mostDays = 36500;

bool _bool(Object? value, bool fallback) => value is bool ? value : fallback;

/// The puzzles [filter] admits on [today], in the order a session plays
/// them: the ones never tried, the ones failed the last time, then the ones
/// solved, so practice goes on where it is needed and not from the top again.
/// [held] is where puzzles stood earlier, for a list that stays put while a
/// sitting goes through it.
///
/// Within each of the three the newest game comes first. That compares the
/// games' PGN dates as text, which for `YYYY.MM.DD` is the same as comparing
/// days, and keeps file order among one day's games. A part of the date the
/// game does not know, `??`, counts as the lowest: `2026.09.??` comes after
/// every known day of that month and `????.??.??` after every date.
///
/// Random instead ranks each puzzle by a hash of [seed] and its position, so
/// one seed keeps one order however often the puzzles' headers are written;
/// another seed is another shuffle.
///
/// Grouping by game then ranks each game by where its first puzzle came and
/// plays that game's puzzles together, earliest move first — so a game's
/// three mistakes are three puzzles in a row, in the order they were made.
List<Puzzle> queueOf(
  List<Puzzle> puzzles,
  PuzzleFilter filter, {
  required DateTime today,
  int seed = 0,
  Map<Fen, PuzzleStanding> held = const {},
}) {
  final byStanding = {
    for (final standing in PuzzleStanding.values) standing: <Puzzle>[],
  };
  for (final puzzle in puzzles) {
    if (!filter.admits(puzzle, today)) continue;
    byStanding[held[puzzle.fen] ?? puzzle.stats.standing]!.add(puzzle);
  }
  return [
    for (final chosen in byStanding.values) ..._ordered(chosen, filter, seed),
  ];
}

List<Puzzle> _ordered(List<Puzzle> chosen, PuzzleFilter filter, int seed) {
  int rank(Puzzle puzzle) => Object.hash(seed, puzzle.fen);
  _stableSort(
    chosen,
    (a, b) =>
        filter.random ? rank(a).compareTo(rank(b)) : _day(b).compareTo(_day(a)),
  );
  return filter.groupByGame ? _grouped(chosen) : chosen;
}

/// A puzzle's date as text that sorts, an unknown part as zeros.
String _day(Puzzle puzzle) => puzzle.date.replaceAll('?', '0');

List<Puzzle> _grouped(List<Puzzle> ordered) {
  final rank = <String, int>{};
  for (final puzzle in ordered) {
    rank.putIfAbsent(_gameOf(puzzle), () => rank.length);
  }
  final grouped = [...ordered];
  _stableSort(grouped, (a, b) {
    final byGame = rank[_gameOf(a)]!.compareTo(rank[_gameOf(b)]!);
    return byGame != 0 ? byGame : a.moveNumber.compareTo(b.moveNumber);
  });
  return grouped;
}

/// Which game a puzzle came from. A puzzle with no game of its own is a
/// group of one.
String _gameOf(Puzzle puzzle) => puzzle.played == null
    ? '#${puzzle.index}'
    : '${puzzle.white}|${puzzle.black}|${puzzle.date}|${puzzle.gameId}';

/// [List.sort] is not stable; ties keep the order they came in here.
void _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  final indexed = [for (final (i, item) in list.indexed) (i, item)];
  indexed.sort((a, b) {
    final order = compare(a.$2, b.$2);
    return order != 0 ? order : a.$1.compareTo(b.$1);
  });
  for (final (at, (_, item)) in indexed.indexed) {
    list[at] = item;
  }
}
