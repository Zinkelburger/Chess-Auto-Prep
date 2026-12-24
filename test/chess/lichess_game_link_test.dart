import 'package:chess_auto_prep/chess/lichess_game_link.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

void main() {
  (String, Side, int?)? read(String text) => switch (LichessGameLink.of(text)) {
    final link? => (link.id, link.side, link.ply),
    null => null,
  };

  test('a game is read from any address its page gives it', () {
    const seen = {
      'https://lichess.org/AbCd1234': ('AbCd1234', Side.white, null),
      ' lichess.org/AbCd1234/black#23\n': ('AbCd1234', Side.black, 23),
      'https://lichess.org/AbCd1234/white': ('AbCd1234', Side.white, null),
      'https://www.lichess.org/AbCd1234?x=1#0': ('AbCd1234', Side.white, 0),
      // A player's own link: the last four letters let one play as them.
      // Its first letters may spell a page's name.
      'https://lichess.org/practiceWXYZ': ('practice', Side.white, null),
      'https://lichess.org/AbCd1234WXYZ': ('AbCd1234', Side.white, null),
    };
    for (final MapEntry(key: text, value: link) in seen.entries) {
      expect(read(text), link, reason: text);
    }
  });

  test('anything else is not a game’s address', () {
    for (final text in [
      '',
      'AbCd1234',
      'https://lichess.org/training',
      'https://lichess.org/analysis',
      'https://lichess.org/timeline',
      'https://lichess.org/insights',
      'https://lichess.org/broadcast/some-event/round-1/AbCd1234',
      'https://lichess.org/study/AbCd1234/WXYZ5678',
      'https://lichess.org/@/someone',
      'https://example.org/AbCd1234',
      '[Site "https://lichess.org/AbCd1234"]\n\n1. e4 *',
      'see https://lichess.org/AbCd1234',
    ]) {
      expect(read(text), isNull, reason: text);
    }
  });
}
