import '../pgn/chapter_line.dart';
import '../pgn/collection_player.dart';
import '../pgn/event_lines.dart';
import '../pgn/game_text.dart';
import '../pgn/pgn_reader.dart' show readGame, readHeaders;
import '../pgn/reading_place.dart' show readingGameKey;
import '../players/master_names.dart';
import 'game_ids.dart';
import 'own_side.dart';

/// The user's games in a PGN file of theirs, from over the board or from
/// anywhere else: whose they are is only written in the players' names.

/// Every player of the file [text] by the number of games they are in, most
/// first, and how many games there are.
({Map<String, int> players, int games}) playersIn(String text) {
  final games = [for (final game in _split(text)) readHeaders(game.text)];
  return (players: playerCounts(games), games: games.length);
}

/// Who of [players] must be the user in a file of [games] games of theirs:
/// the one in most of them, where nobody else is in more than half. Null when
/// two are as likely, as in a single game.
String? likelyOwner(Map<String, int> players, int games) {
  final most = players.entries.take(2).toList();
  if (most.isEmpty || most.first.value * 2 <= games) return null;
  return most.length > 1 && most.last.value * 2 > games ? null : most.first.key;
}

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
String _filed(String text) =>
    gameIdIn(text).isNotEmpty ? text : _under(_keyOf(text), text);

String _under(String id, String text) {
  final line = text.indexOf('\n') + 1;
  return '${text.substring(0, line)}${PgnTag('GameId', id).text}\n'
      '${text.substring(line)}';
}

/// The id the game [text] would be given now, whatever `GameId` it has.
String _keyOf(String text) => readingGameKey(
  ChapterLine.unread(
    tags: readHeaders(_without(text)),
    text: _without(text),
    trailer: '',
  ),
);

String _without(String text) => text.replaceFirst(_gameId, '');

final _gameId = RegExp(r'^\[GameId "[^"\n]*"\][^\S\n]*\n', multiLine: true);

/// A game of a file that somebody corrected: it stays the game [id] it was,
/// with its puzzles and history. [text] is what it reads now, or null where
/// it is saved as it is. [replayed] when its moves are not what they were.
typedef CorrectedGame = ({String id, String? text, bool replayed});

/// Which of the games [lost] from a file, as they are saved, are games
/// [found] in it that are not saved, by the id each was [found] under: a name
/// put right, the last moves added.
Map<String, CorrectedGame> correctedGames(
  List<String> lost,
  List<String> found,
) {
  final byKey = {for (final game in lost) _keyOf(game): game};
  final corrected = <String, CorrectedGame>{};
  final open = <_Facts>[];
  for (final game in found) {
    final id = gameIdIn(game);
    if (byKey.remove(id) case final same?) {
      corrected[id] = (id: gameIdIn(same), text: null, replayed: false);
    } else {
      open.add(_Facts(game));
    }
  }
  final left = [for (final game in byKey.values) _Facts(game)];
  final pairs = [
    for (final was in left)
      for (final now in open)
        if (was.likenessTo(now) case final likeness when likeness > 0)
          (was: was, now: now, likeness: likeness),
  ]..sort((a, b) => b.likeness - a.likeness);
  final taken = <_Facts>{};
  for (final (:was, :now, likeness: _) in pairs) {
    if (taken.contains(was) || taken.contains(now)) continue;
    taken.addAll([was, now]);
    final id = gameIdIn(was.text);
    final replayed = was.moves != now.moves;
    // The moves as they are saved may have a review in them.
    final text = replayed
        ? now.text
        : _headersOf(now.text) + _endingAs(now.text, _movesOf(was.text));
    corrected[gameIdIn(now.text)] = (
      id: id,
      text: _under(id, _without(text)),
      replayed: replayed,
    );
  }
  return corrected;
}

/// What tells whether two texts are one game.
final class _Facts {
  _Facts(this.text) : tags = readHeaders(text), moves = _mainline(text);

  final String text;
  final List<PgnHeader> tags;
  final String moves;

  static String _mainline(String text) {
    final sans = StringBuffer();
    for (
      var move = readGame(text).tree?.children.firstOrNull;
      move != null;
      move = move.children.firstOrNull
    ) {
      sans.write('${move.san} ');
    }
    return '$sans';
  }

  late final _players = (_known('White'), _known('Black'));
  late final _date = _known('Date');
  late final _round = _known('Round');

  String? _known(String key) {
    final value = tagValue(tags, key)?.trim() ?? '';
    return value.isEmpty || value.startsWith('?') ? null : value;
  }

  static bool _isPlayer(String? mine, String? theirs) =>
      mine != null &&
      theirs != null &&
      (mine == theirs || matchName(mine, theirs) != NameMatch.none);

  /// 0 for two games; else more the surer it is one. The same moves need two
  /// of the players, the date and the round to agree with them, moves that
  /// only go on three, and other moves all four.
  ///
  /// Every game lost is held against every game found, thousands of each
  /// where a whole file was put right, so names, the slowest to compare, are
  /// looked at only where they can still settle it.
  int likenessTo(_Facts other) {
    final when = [
      if (_date != null && _date == other._date) _date,
      if (_round != null && _round == other._round) _round,
    ].length;
    final same = moves == other.moves && moves.isNotEmpty;
    final goesOn =
        moves.startsWith(other.moves) || other.moves.startsWith(moves);
    final (needed, sure) = same
        ? (2, 20)
        : goesOn
        ? (3, 10)
        : (4, 0);
    if (when + 2 < needed) return 0;
    final ((white, black), (theirWhite, theirBlack)) = (
      _players,
      other._players,
    );
    final agree =
        [
          if (_isPlayer(white, theirWhite)) white,
          if (_isPlayer(black, theirBlack)) black,
        ].length +
        when;
    return agree >= needed ? sure + agree : 0;
  }
}

final _movesStart = RegExp(r'^(?!\[)\S', multiLine: true);

String _headersOf(String text) => text.substring(0, _movesAt(text));
String _movesOf(String text) => text.substring(_movesAt(text));

int _movesAt(String text) => _movesStart.firstMatch(text)?.start ?? text.length;

/// [moves] with the result the game [text] ends in.
String _endingAs(String text, String moves) =>
    switch (_result.firstMatch(text)?[0]) {
      final result? => moves.replaceFirst(_result, result),
      null => moves,
    };

final _result = RegExp(r'(?:1-0|0-1|1/2-1/2|\*)\s*$');
