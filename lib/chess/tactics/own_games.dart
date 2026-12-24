import '../pgn/chapter_line.dart';
import '../pgn/collection_player.dart';
import '../pgn/event_lines.dart';
import '../pgn/game_text.dart';
import '../pgn/pgn_reader.dart' show readHeaders;
import '../pgn/reading_place.dart' show readingGameKey;
import 'game_ids.dart';

/// The user's games in a PGN file of theirs, from over the board or from
/// anywhere else: whose they are is only written in the players' names.

/// Every player of the file [text] by the number of games they are in, most
/// first.
Map<String, int> playersIn(String text) =>
    playerCounts([for (final game in _split(text)) readHeaders(game.text)]);

/// The games of the file [text] played by the user, who goes by [names]
/// ([namesIn]), each under an id that stays with it however often the file
/// is read. Where the file gives the user a FIDE ID, a namesake with another
/// one is not them.
List<String> ownGamesIn(String text, String names) {
  final games = [
    for (final game in _split(text))
      (text: game.text, tags: readHeaders(game.text)),
  ];
  final known = [
    for (final name in namesIn(names))
      PlayerSides(name, [for (final game in games) game.tags]),
  ];
  return [
    for (final (:text, :tags) in games)
      if (sideOf(tags, names) case final side?)
        if (known.any((sides) => sides.of(tags) == side)) _filed(text),
  ];
}

List<GameSpan> _split(String text) =>
    splitChapterText(withEventLines(text)).games;

/// [text] with a `GameId` of its own under its first line, unless it is a
/// game of a site, whose id it already has.
String _filed(String text) {
  if (gameIdIn(text).isNotEmpty) return text;
  final id = readingGameKey(
    ChapterLine.unread(tags: readHeaders(text), text: text, trailer: ''),
  );
  final line = text.indexOf('\n') + 1;
  return '${text.substring(0, line)}${PgnTag('GameId', id).text}\n'
      '${text.substring(line)}';
}
