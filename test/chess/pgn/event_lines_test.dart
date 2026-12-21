import 'package:chess_auto_prep/chess/pgn/event_lines.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/gen/pgn_gen.dart';
import '../../support/props.dart';

void main() {
  forAll(
    'a file whose games all have an event is left as it is',
    chapterSpecs(),
    (spec) {
      final text = renderChapter(spec).text;
      expect(withEventLines(text), text);
    },
  );

  test('a header quoted in a comment is not a game', () {
    const text = '[White "A"]\n\n1. e4 {see\n[White "B"]\n} e5 *\n';
    expect(withEventLines(text), '[Event "?"]\n$text');
  });

  test('a tag above the event is the same game\'s', () {
    const text = '[Site "x"]\n[Event "A"]\n\n1. e4 *\n';
    expect(withEventLines(text), text);
  });

  test('a byte-order mark stays first', () {
    expect(
      withEventLines('\uFEFF[White "A"]\r\n\r\n1. e4 *\r\n'),
      '\uFEFF[Event "?"]\n[White "A"]\r\n\r\n1. e4 *\r\n',
    );
    final games = splitChapterText(withEventLines('\uFEFF1. e4 e5')).games;
    expect(games.single.text, '[Event "?"]\n\n1. e4 e5');
  });
}
