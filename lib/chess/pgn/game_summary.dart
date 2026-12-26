import 'chapter_line.dart';
import 'game_order.dart' show ecoCode;
import 'game_text.dart';
import 'shown_names.dart';
import 'study.dart' show ownEvent;

/// What a game is, in the words a list or a heading has room for: who
/// played it, how it ended and where.
///
/// Read from the seven-tag roster. A file in the wild leaves tags out or
/// writes `?` where it knows nothing, and neither is a name, so a game with
/// no players is named after its event and, failing that, its place in the
/// file.
final class GameSummary {
  const GameSummary({
    required this.title,
    required this.result,
    this.players,
    String? shortTitle,
    String? fullTitle,
    this.event = '',
    this.year = '',
    this.round = '',
    this.eco = '',
  }) : shortTitle = shortTitle ?? title,
       fullTitle = fullTitle ?? title;

  /// `White – Black`, else the event, else `Game N`.
  final String title;

  /// Who played it, when the file says so.
  final String? players;

  /// [title] as a row has it: `Karpov – Kasparov` ([PlayerNames]).
  final String shortTitle;

  /// [title] as a heading and the hover have it: `Anatoly Karpov – Garry
  /// Kasparov`.
  final String fullTitle;

  /// `1-0`, `0-1` or `½-½`; empty for a game with no result or an unfinished
  /// one, because `*` in a list is noise.
  final String result;

  /// Where and when it was played; each empty when the file does not say.
  /// A game named after its event does not repeat it here.
  final String event;
  final String year;
  final String round;

  /// The opening's code, `B44`, or empty.
  final String eco;

  /// The event and the year, or whichever of them the file gave, or empty.
  String get setting => _joined([event, year]);

  /// What tells the game apart from others between the same players: the
  /// year first, since a long event is cut at its end.
  String get detail => _joined([place, roundName]);

  /// The two halves of [detail]: a row cuts the first, so the round, which
  /// may be all that parts two games of a match, stays in sight.
  String get place => _joined([year, event]);
  String get roundName => round.isEmpty ? '' : 'round $round';

  /// The event and the year as a heading has them: without a broadcast's
  /// boards, and the year only once.
  String get shownSetting => shownPlace(event: event, year: year);

  /// The same game called [title], and [short] in a row.
  GameSummary called(String title, {String? short}) => GameSummary(
    title: title,
    shortTitle: short,
    fullTitle: title == this.title ? fullTitle : null,
    players: players,
    result: result,
    event: event,
    year: year,
    round: round,
    eco: eco,
  );

  /// The words a search over the games looks through, lowercased: all a row
  /// shows, and the names as the file has them. A draw is found by the `1/2-1/2` a file writes as well as the
  /// `½-½` shown.
  String get searchText {
    final words = [
      title,
      if (fullTitle != title) fullTitle,
      if (shortTitle != title) shortTitle,
      result,
      setting,
      roundName,
      eco,
    ].where((word) => word.isNotEmpty).join(' ').toLowerCase();
    return result == '½-½' ? '$words 1/2-1/2' : words;
  }
}

/// [event] and [year] on one line, the year left out where the event says it.
String shownPlace({required String event, required String year}) {
  final name = shownEvent(event);
  return _joined([name, if (!name.contains(year)) year]);
}

/// The summary of the game at [index] of a file, counting from zero.
/// [names] are the file's players, for a row to tell two of one surname
/// apart; a course's line is [titled], its player headers no names at all.
GameSummary summarizeGame(
  ChapterLine line, {
  required int index,
  PlayerNames? names,
  bool titled = false,
}) => summarizeTags(
  line.tags,
  index: index,
  result: line.result,
  names: names,
  titled: titled,
);

/// The summary of a game whose headers are [tags], at [index] of its file.
/// [result] is how it ended when known from more than its headers.
GameSummary summarizeTags(
  List<PgnHeader> tags, {
  required int index,
  String? result,
  PlayerNames? names,
  bool titled = false,
}) {
  final white = _known(tagValue(tags, 'White'));
  final black = _known(tagValue(tags, 'Black'));
  final event = _known(tagValue(tags, 'Event'));
  final study = _known(tagValue(tags, 'StudyName'));
  // A study chapter's `Study: Chapter` names it, but it is not where the
  // game was played.
  final played = study == null || event == null || ownEvent(event, study: study)
      ? event
      : null;
  final both = white != null && black != null ? [white, black] : null;
  final players = both?.join(' – ') ?? white ?? black;
  // `Sicilian, Najdorf` is no player called Najdorf.
  final named = titled ? null : both;
  final called = named == null ? null : names ?? PlayerNames(named);
  final short = called?.pairing(named!.first, named.last);
  return GameSummary(
    title: players ?? event ?? 'Game ${index + 1}',
    players: players,
    shortTitle: short == null ? null : '${short.$1} – ${short.$2}',
    fullTitle: named?.map(called!.spoken).join(' – '),
    result: shownResult(result ?? tagValue(tags, 'Result')),
    event: players == null ? '' : played ?? '',
    year: _year(tagValue(tags, 'Date')) ?? '',
    round: switch (_known(tagValue(tags, 'Round'))) {
      null || '-' => '',
      final round => round,
    },
    eco: ecoCode(tags) ?? '',
  );
}

String _joined(List<String> parts) =>
    parts.where((part) => part.isNotEmpty).join(' · ');

/// [value] trimmed, or null when the file wrote nothing or only `?` there.
String? _known(String? value) {
  final trimmed = value?.trim() ?? '';
  return trimmed.replaceAll('?', '').isEmpty ? null : trimmed;
}

/// How a finished game's result reads in a list: `1-0`, `0-1` or `½-½`; empty
/// for an unfinished one, because `*` in a list is noise.
String shownResult(String? value) => switch (value?.trim()) {
  '1-0' => '1-0',
  '0-1' => '0-1',
  '1/2-1/2' => '½-½',
  _ => '',
};

/// The year of a `YYYY.MM.DD` date, or null when the file wrote `????`.
String? _year(String? date) {
  final year = _known(date)?.split('.').first;
  return year == null || year.length != 4 || int.tryParse(year) == null
      ? null
      : year;
}
