import 'dart:math';

import 'package:dartchess/dartchess.dart' show Side;

import '../pgn/game_text.dart';
import '../pgn/pgn_chars.dart' show unescapedTagValue;
import '../players/master_names.dart';

/// Where a game of the user's came from: a site they play on, or the PGN
/// files they added. The names are in the cache file names, and the sites'
/// in the game ids.
enum GameSite {
  lichess('Lichess'),
  chesscom('Chess.com'),
  pgn('PGN');

  const GameSite(this.label);

  /// The ones with accounts and downloads.
  static const online = [lichess, chesscom];

  /// How a person names the site.
  final String label;
}

/// The username in what was typed or pasted for one: `@name` and the address
/// of a profile on either site are the name, anything else is itself.
String usernameIn(String typed) {
  final text = typed.trim();
  final profile = _profile.firstMatch(text);
  return profile?[1] ?? (text.startsWith('@') ? text.substring(1) : text);
}

final _profile = RegExp(
  r'^(?:https?://)?(?:www\.)?(?:lichess\.org/@/|chess\.com/(?:[a-z]{2}/)?member/)'
  r'([A-Za-z0-9_-]+)(?:[/?#].*)?$',
  caseSensitive: false,
);

/// The id a downloaded game is filed under — `lichess_AbCd1234`,
/// `chesscom_173321420294` — read off its header lines, or an empty string
/// when it has none, in which case nothing can say it was reviewed.
///
/// In this order, which existing records' ids follow: a `GameId` that already
/// has a site's prefix, then the game's address in `Link` or `Site`, then a
/// bare `GameId`, which only Lichess writes.
String gameIdIn(String gameText) {
  final tags = _headerValues(gameText);
  final own = tags['GameId'];
  if (own != null && siteOfId(own) != null) return own;
  final address = _siteGameId(tags['Link']) ?? _siteGameId(tags['Site']);
  if (address != null) return address;
  return own == null || own.isEmpty ? '' : '${GameSite.lichess.name}_$own';
}

/// Which of the user's games one with the id [id] is among; null for an id
/// this app did not give.
GameSite? siteOfId(String id) => id.startsWith('pgn-v2:')
    ? GameSite.pgn
    : GameSite.online
          .where((site) => id.startsWith('${site.name}_'))
          .firstOrNull;

/// When the game was played, as text that sorts: `2026.08.21 15:17:30`.
/// What a game does not say of its date, `??`, is zeros, so `2026.09.??` sorts
/// before the days of that month and a game with no date before every other.
String playedAt(String gameText) {
  final tags = _headerValues(gameText);
  final day = (tags['UTCDate'] ?? tags['Date'] ?? '').replaceAll('?', '0');
  return '$day ${tags['UTCTime'] ?? ''}'.trim();
}

/// The day the game was played, or null when it does not say.
DateTime? playedOn(String gameText) {
  final day = playedAt(gameText).split(' ').first;
  return day.endsWith('.00') || day.contains('.00.')
      ? null
      : DateTime.tryParse(day.replaceAll('.', '-'));
}

/// A game's time control, with [unknown] for a `TimeControl` header that
/// is missing or says nothing this can read.
///
/// Every speed filter in the app classifies with [timeClassOfTags] and
/// decides for itself what [unknown] does:
/// - My games ([keepsSpeed]) and a player download
///   (`PlayerDownloadRange.keeps`) let it through: none of their choices
///   names it, so leaving it out would hide the game with no way back;
/// - Players offers it as its own choice, Other.
enum TimeClass {
  bullet('Bullet'),
  blitz('Blitz'),
  rapid('Rapid'),
  classical('Classical'),
  correspondence('Correspondence'),
  unknown('Other');

  const TimeClass(this.label);

  final String label;
}

/// The class of a `TimeControl` header value, by base seconds plus forty
/// times the increment, sorted the way the game's site sorts it:
/// - a [lichess] game as Lichess does: under 3 minutes
///   bullet, UltraBullet included, under 8 blitz, under 25 rapid, else
///   classical — `300+5` is 500 seconds, rapid;
/// - any other game under 3 minutes bullet, under 10 blitz, under 30
///   rapid, else classical — `180+2` is 260 seconds, blitz. Chess.com's
///   `1800` is classical here, though that site calls it rapid.
///
/// A day-based control (Chess.com's `1/259200`) or none at all (Lichess's
/// `-`) is correspondence.
TimeClass timeClassOf(String? control, {bool lichess = false}) {
  final value = control?.trim() ?? '';
  if (value == '-' || value.contains('/')) return TimeClass.correspondence;
  final parts = value.split('+');
  final base = int.tryParse(parts.first);
  final increment = parts.length == 2 ? int.tryParse(parts[1]) : 0;
  if (parts.length > 2 || base == null || increment == null) {
    return TimeClass.unknown;
  }
  final seconds = base + 40 * increment;
  final (blitz, rapid) = lichess ? (480, 1500) : (600, 1800);
  return seconds <= 0
      ? TimeClass.unknown
      : seconds < 180
      ? TimeClass.bullet
      : seconds < blitz
      ? TimeClass.blitz
      : seconds < rapid
      ? TimeClass.rapid
      : TimeClass.classical;
}

/// The class of the game whose header values are [tags] ([timeClassOf]),
/// as Lichess sorts it when its `Site` or `Link` is a Lichess address.
TimeClass timeClassOfTags(Map<String, String> tags) => timeClassOf(
  tags['TimeControl'],
  lichess: _onLichess(tags['Site']) || _onLichess(tags['Link']),
);

/// The class of the game [gameText] ([timeClassOfTags]), read off its
/// header lines without replaying its moves.
TimeClass timeClassIn(String gameText) =>
    timeClassOfTags(_headerValues(gameText));

/// The time controls the user's games are sorted by, as the review offers them.
/// Nothing slower is its own choice: a daily or correspondence game counts as
/// classical.
enum GameSpeed {
  bullet('Bullet'),
  blitz('Blitz'),
  rapid('Rapid'),
  classical('Classical');

  const GameSpeed(this.label);

  final String label;
}

/// The speed of the game [gameText] by its headers ([timeClassIn]), or
/// null when it does not say.
GameSpeed? speedIn(String gameText) => switch (timeClassIn(gameText)) {
  TimeClass.bullet => GameSpeed.bullet,
  TimeClass.blitz => GameSpeed.blitz,
  TimeClass.rapid => GameSpeed.rapid,
  TimeClass.classical || TimeClass.correspondence => GameSpeed.classical,
  TimeClass.unknown => null,
};

/// Whether a filter of [speeds] lets the game [gameText] through. A game
/// that does not say its time control is let through ([TimeClass.unknown]).
bool keepsSpeed(Set<GameSpeed> speeds, String gameText) {
  final speed = speedIn(gameText);
  return speed == null || speeds.contains(speed);
}

/// The names in [typed], apart by `;` since a name in a PGN has a comma.
List<String> namesIn(String typed) => [
  for (final name in typed.split(';'))
    if (name.trim() case final name when name.isNotEmpty) name,
];

/// The side [username] played in the game whose headers are [tags], or
/// null when neither player is them.
///
/// A username is exact, ignoring case: a substring would take user "tal" for
/// their opponent "talinda". Names from PGN files ([namesIn]) are people's,
/// which are written in more than one way ([matchName]): `Polgar,J` is
/// `Polgar, Judit` unless the other player is her for certain.
Side? sideOf(List<PgnHeader> tags, String username) {
  final names = namesIn(username);
  int claim(String colour) {
    final written = tagValue(tags, colour)?.trim() ?? '';
    if (written.isEmpty || written == '?') return 0;
    return names.fold(0, (most, name) {
      if (written.toLowerCase() == name.toLowerCase()) return 3;
      if (!name.contains(_betweenNames)) return most;
      return max(most, matchName(name, written).index);
    });
  }

  final (white, black) = (claim('White'), claim('Black'));
  if (white == black && white < 3) return null;
  return white >= black ? Side.white : Side.black;
}

final _betweenNames = RegExp('[ ,]');

/// Whether the game is played by the ordinary rules, from the usual start
/// or a set-up position; Chess960 and the other variants are not reviewed.
bool isStandardChess(List<PgnHeader> tags) {
  final variant = tagValue(tags, 'Variant')?.trim().toLowerCase() ?? '';
  return const {'', 'standard', 'from position'}.contains(variant);
}

final _header = RegExp(
  // Blanks but no line ends, so a run of empty lines is gone through once.
  r'^[^\S\n]*\[(\w+)\s+"((?:[^"\\]|\\.)*)"\s*\]',
  multiLine: true,
);

/// The header values of [gameText], the first of each name winning, read
/// as the PGN reader reads them: `\"` a quote and `\\` a backslash.
Map<String, String> _headerValues(String gameText) {
  final values = <String, String>{};
  for (final match in _header.allMatches(gameText)) {
    values.putIfAbsent(match[1]!, () => unescapedTagValue(match[2]!).trim());
  }
  return values;
}

// Lichess game pages moved from /<id> to /game/<id>; both name the game.
final _lichessPath = RegExp(
  r'^(?:/game)?/([a-zA-Z0-9]{8})([a-zA-Z0-9]{4})?(/(white|black))?$',
);
final _chesscomPath = RegExp(r'^/game/(live|daily)/([0-9]+)/?$');

/// The web address [address], when it is one, and its host without `www.`.
(Uri, String)? _webAddress(String? address) {
  final uri = Uri.tryParse(address ?? '');
  if (uri == null || !const ['https', 'http'].contains(uri.scheme)) {
    return null;
  }
  return (uri, uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), ''));
}

/// Whether [address] is on Lichess.
bool _onLichess(String? address) => _webAddress(address)?.$2 == 'lichess.org';

/// The id of the game at [address] when it is a Lichess or Chess.com game;
/// a tournament's address is shared by many games and names none.
String? _siteGameId(String? address) {
  final web = _webAddress(address);
  if (web == null) return null;
  final (uri, host) = web;
  if (host == 'lichess.org') {
    final id = _lichessPath.firstMatch(uri.path)?[1];
    return id == null ? null : '${GameSite.lichess.name}_$id';
  }
  if (host == 'chess.com') {
    final id = _chesscomPath.firstMatch(uri.path)?[2];
    return id == null ? null : '${GameSite.chesscom.name}_$id';
  }
  return null;
}
