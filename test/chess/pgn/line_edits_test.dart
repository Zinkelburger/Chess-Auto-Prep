// A line is one game of the chapter file, so renaming or removing one is an
// edit to whole games. What matters is that nothing else in the file moves.
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edits.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/line_edits.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fixtures.dart';

Chapter white() => parseChapter(name: 'Gambit', text: whiteChapter);

ChapterEdited edited(ChapterEdit edit) => edit as ChapterEdited;

void main() {
  const three =
      '[Event "A"]\n\n1. e4 *\n\n[Event "B"]\n\n1. d4 *\n\n'
      '[Event "C"]\n\n1. c4 *\n';

  /// The game on the board after deleting game [took] of three while
  /// [showing] is shown.
  int? showingAfter(int showing, int took) => edited(
    linesTakenOut(
      parseChapter(name: 'Study', text: three, game: showing),
      games: {took},
    ),
  ).chapter.game;

  test('a line outside the file is neither renamed nor deleted', () {
    final chapter = white();
    for (final game in [-1, chapter.lines.length]) {
      expect(
        renamedLine(chapter, game: game, name: 'X'),
        isA<ChapterUnchanged>(),
      );
      expect(linesTakenOut(chapter, games: {game}), isA<ChapterUnchanged>());
    }
  });

  test('a study keeps at least one chapter; a file of games need not', () {
    const one = '[Event "A"]\n\n1. e4 *\n';
    expect(
      linesTakenOut(
        parseChapter(name: 'S', text: one, game: 0),
        games: {0},
      ),
      isA<ChapterEditRefused>(),
    );
    expect(
      linesTakenOut(
        parseChapter(name: 'F', text: one),
        games: {0},
      ),
      isA<ChapterEdited>(),
    );
    expect(
      linesTakenOut(
        parseChapter(name: 'S', text: three, game: 0),
        games: {1},
      ),
      isA<ChapterEdited>(),
    );
    const two = '[Event "A"]\n\n1. e4 *\n\n[Event "B"]\n\n1. d4 *\n';
    expect(
      linesTakenOut(
        parseChapter(name: 'S', text: two, game: 0),
        games: {1},
      ),
      isA<ChapterEdited>(),
      reason: 'a study of two keeps one',
    );
  });

  test('deleting another game keeps the one shown on the board', () {
    expect(showingAfter(0, 2), 0);
    expect(showingAfter(2, 0), 1);
  });

  test(
    'deleting the game shown shows its neighbour, the last one before it',
    () {
      expect(showingAfter(0, 0), 0);
      expect(showingAfter(1, 1), 1);
      expect(showingAfter(2, 2), 1);
    },
  );

  test('renaming a line writes its Event tag and nothing else', () {
    final before = white();

    final after = edited(renamedLine(before, game: 1, name: 'The Slav'));

    expect(tagValue(after.chapter.lines[1].tags, 'Event'), 'The Slav');
    expect(after.chapter.lines[1].text, contains('[Event "The Slav"]'));
    expect(after.chapter.lines[1].text, contains('[CumProb "0.31"]'));
    expect(after.chapter.lines[1].text, endsWith('3. Nf3 *'));
    expect(after.games.rewritten, {1});
    expect(after.games.order, [0, 1, 2]);
  });

  test('renaming leaves every other game byte for byte', () {
    final before = white();

    final after = edited(renamedLine(before, game: 1, name: 'The Slav'));

    expect(after.chapter.lines[0].text, before.lines[0].text);
    expect(after.chapter.lines[2].text, before.lines[2].text);
  });

  test('renaming a line to the name it has writes nothing', () {
    final before = white();
    final name = tagValue(before.lines[0].tags, 'Event')!;

    expect(renamedLine(before, game: 0, name: name), isA<ChapterUnchanged>());
  });

  test('deleting a line takes its game out and moves no other', () {
    final before = white();

    final after = edited(linesTakenOut(before, games: {1}));

    expect(after.chapter.lines, hasLength(2));
    expect(after.chapter.lines[0].text, before.lines[0].text);
    expect(after.chapter.lines[1].text, before.lines[2].text);
    expect(after.games.order, [0, 2]);
    expect(after.games.rewritten, isEmpty);
    expect(writeChapter(after.chapter), isNot(contains('The Slav')));
  });

  test('the file a deletion produces reads back as the chapter it made', () {
    final after = edited(linesTakenOut(white(), games: {0}));

    final reread = parseChapter(
      name: 'Gambit',
      text: writeChapter(after.chapter),
    );

    expect(reread.lines.map((line) => line.text), [
      for (final line in after.chapter.lines) line.text,
    ]);
  });

  test('changing the side rewrites the Color line where it stands', () {
    final before = white();

    final after = edited(sideSet(before, Side.black));

    expect(after.chapter.side, Side.black);
    expect(
      writeChapter(after.chapter),
      startsWith(
        "// Queen's Gambit\n"
        '// Color: Black\n'
        '// Chapter: 1) Exchange\n',
      ),
    );
    expect(after.games.heading, isTrue);
    expect(after.games.rewritten, isEmpty);
  });

  test('changing the side leaves every game where it was', () {
    final before = white();

    final after = edited(sideSet(before, Side.black));

    expect(
      after.chapter.lines.map((line) => line.text),
      before.lines.map((line) => line.text),
    );
    expect(after.games.order, [0, 1, 2]);
  });

  test('a chapter with no Color line gains one above what it says', () {
    final before = parseChapter(
      name: 'Imported',
      text: '// Imported\n\n[Event "One"]\n[Result "*"]\n\n1. e4 *\n',
    );

    final after = edited(sideSet(before, Side.black));

    expect(after.chapter.side, Side.black);
    expect(after.chapter.preamble, '// Color: Black\n// Imported\n\n');
  });

  test('a file that starts with a byte-order mark keeps it first', () {
    for (final text in [
      '\uFEFF[Event "One"]\n\n1. e4 *\n',
      '\uFEFF// Color: White\n\n[Event "One"]\n\n1. e4 *\n',
    ]) {
      final before = parseChapter(name: 'Marked', text: text);

      final after = edited(sideSet(before, Side.black));

      final written = writeChapter(after.chapter);
      expect(written, startsWith('\uFEFF// Color: Black\n'), reason: text);
      expect(written.lastIndexOf('\uFEFF'), 0, reason: 'one mark, first');
      expect(parseChapter(name: 'Marked', text: written).side, Side.black);
    }
  });

  test('setting the side it already has writes nothing', () {
    expect(sideSet(white(), Side.white), isA<ChapterUnchanged>());
  });

  group('where a chapter starts', () {
    Chapter read(String text) => parseChapter(name: 'New', text: text);
    Chapter started(Chapter chapter, List<String> moves) {
      final after = edited(startSet(chapter, moves)).chapter;
      final again = read(writeChapter(after));
      expect(again.tree.rootFen, after.tree.rootFen);
      return again;
    }

    const introduced =
        '// Color: Black\n\n[Event "Repertoire Line"]\n[White "Training"]\n'
        '[Black "Me"]\n[Result "*"]\n\n{Why the Sicilian} *\n';

    test('with only an introduction, its board starts there too', () {
      final chapter = started(read(introduced), ['e4', 'c5']);
      expect(chapter.tree.rootFen, chapterRoot(['e4', 'c5']));
      expect(chapter.tree.rootComment, 'Why the Sicilian');
      expect(startMoves(chapter), ['e4', 'c5']);
      expect(holdsOnlyIntroduction(chapter), isTrue);
    });

    test('with only an introduction, it can be moved again and back', () {
      final sicilian = started(read(introduced), ['e4', 'c5']);
      final queens = started(sicilian, ['d4']);
      expect(queens.tree.rootFen, chapterRoot(['d4']));
      expect(startMoves(queens), ['d4']);
      expect(writeChapter(started(queens, const [])), introduced);
    });

    test('says what it wrote', () {
      final games = edited(startSet(read(introduced), ['d4'])).games;
      expect(games.rewritten, {0});
      expect(games.heading, isTrue);
    });

    test('leaves games with moves as they are, and the side unsaid', () {
      final chapter = read('[Event "A"]\n\n1. e4 c5 2. Nf3 *\n');
      final after = edited(startSet(chapter, ['e4']));
      expect(after.games.rewritten, isEmpty);
      expect(after.chapter.lines.single.text, chapter.lines.single.text);
      expect(after.chapter.sideStated, isFalse);
      expect(startSet(chapter, ['d4']), isA<ChapterEditRefused>());
    });
  });
}

Fen chapterRoot(List<String> moves) => ChapterHeading(rootMoves: moves).rootFen;
