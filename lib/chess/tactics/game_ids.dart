import 'game_headers.dart';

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
  final tags = headerValues(gameText);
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
bool onLichess(String? address) => _webAddress(address)?.$2 == 'lichess.org';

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
