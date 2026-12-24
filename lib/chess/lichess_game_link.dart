import 'package:dartchess/dartchess.dart' show Side;

/// A game's address on Lichess, as its page or its `Share` gives it:
/// `https://lichess.org/AbCd1234/black#23`.
final class LichessGameLink {
  const LichessGameLink(this.id, {this.side = Side.white, this.ply});

  final String id;

  /// The side the page shows it from.
  final Side side;

  /// How many moves in the page is; null when the link does not say.
  final int? ply;

  /// The game [text] is the address of, when it is one address and nothing
  /// else; null for everything else, Lichess's other pages included.
  static LichessGameLink? of(String text) {
    final match = _address.firstMatch(text.trim());
    if (match == null || _pages.contains(match[1])) return null;
    return LichessGameLink(
      match[1]!,
      side: match[2] == 'black' ? Side.black : Side.white,
      ply: int.tryParse(match[3] ?? ''),
    );
  }
}

/// A game's id is eight letters and digits; a player's own link to it has
/// four more, which are theirs and are not sent on.
final _address = RegExp(
  r'^(?:https?://)?(?:www\.)?lichess\.org/([A-Za-z0-9]{8})(?:[A-Za-z0-9]{4})?'
  r'(?:/(white|black))?/?(?:\?[^#\s]*)?(?:#(\d{1,4}))?$',
);

/// The site's own pages whose names are as long as a game's.
const _pages = {
  'analysis',
  'features',
  'insights',
  'practice',
  'streamer',
  'training',
};
