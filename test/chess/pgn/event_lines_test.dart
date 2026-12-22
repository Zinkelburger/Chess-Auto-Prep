import 'package:chess_auto_prep/chess/pgn/event_lines.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/gen/pgn_gen.dart';
import '../../support/props.dart';

/// [spec] with a tag after every game's event, each on a line of its own, so
/// taking the event out leaves the game a header.
ChapterSpec _tagged(ChapterSpec spec) => spec.copyWith(
  games: [
    for (final game in spec.games)
      ChapterGame(
        headers: [
          HeaderSpec.tag('Event', 'x'),
          HeaderSpec.tag('Site', 'y'),
          ...game.headers.skip(1),
        ],
        tree: game.tree,
        terminator: game.terminator ?? '*',
        separator: '\n',
        illegalAt: game.illegalAt,
        escapeLine: game.escapeLine,
        style: game.style,
      ),
  ],
);

final Generator<ChapterSpec> _taggedChapters = Generator(
  (r) => _tagged(chapterSpecs().sample(r)),
  shrinker: chapterSpecs().shrink,
);

void main() {
  forAll(
    'a file with its events taken out holds the same games',
    _taggedChapters,
    (spec) {
      final text = renderChapter(spec).text;
      final bare = text.replaceAll(RegExp(r'\[Event "x"\]\r?\n'), '');
      expect(
        splitChapterText(
          withEventLines(bare),
        ).games.map((game) => game.text.replaceFirst('[Event "?"]\n', '')),
        splitChapterText(text).games.map(
          (game) => game.text.replaceFirst(RegExp(r'\[Event "x"\]\r?\n'), ''),
        ),
      );
    },
  );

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
