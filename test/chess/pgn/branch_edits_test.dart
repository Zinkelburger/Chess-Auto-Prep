// The tree on screen is every game of the chapter merged in file order, so
// which branch is the main line is decided both inside the games and by the
// order of the games. These are the edits that change either.
import 'package:chess_auto_prep/chess/pgn/branch_edits.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:chess_auto_prep/chess/pgn/move_text.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fixtures.dart';
import '../../support/session_fixture.dart';

/// Three games from the initial position, the second of them branching off
/// the first at move 1 and the third at move 2.
const threeLines = '''
// Book
// Color: White

[Event "Queen's"]
[Result "*"]

1. d4 d5 2. c4 e6 *

[Event "Indian"]
[Result "*"]

1. d4 Nf6 *

[Event "Slav"]
[Result "*"]

1. d4 d5 2. c4 c6 *
''';

Chapter book() => parseChapter(name: 'Book', text: threeLines);

ChapterEdited edited(ChapterEdit edit) => edit as ChapterEdited;

String movesOf(Chapter chapter) => writeMoveText(chapter.tree, terminator: '*');

List<String> namesOf(Chapter chapter) => [
  for (final line in chapter.lines) tagValue(line.tags, 'Event')!,
];

/// Where [sans] is in the chapter's merged tree.
NodePath at(Chapter chapter, List<String> sans) =>
    pathOfSans(chapter.tree, sans)!;

void main() {
  test('the merged tree follows the order of the games', () {
    expect(movesOf(book()), '1. d4 d5 (1... Nf6) 2. c4 e6 (2... c6) *');
  });

  test('making a branch the main line reorders the games, writing none', () {
    final before = book();

    final after = edited(madeMainLine(before, at: at(before, ['d4', 'Nf6'])));

    expect(namesOf(after.chapter), ['Indian', "Queen's", 'Slav']);
    expect(movesOf(after.chapter), '1. d4 Nf6 (1... d5 2. c4 e6 (2... c6)) *');
    expect(after.games.order, [1, 0, 2]);
    expect(after.games.rewritten, isEmpty);
    expect(after.games.before, 3);
  });

  test('a game the reorder moved keeps its own bytes', () {
    final before = book();

    final after = edited(madeMainLine(before, at: at(before, ['d4', 'Nf6'])));

    expect(after.chapter.lines[0].text, before.lines[1].text);
    expect(after.chapter.lines[1].text, before.lines[0].text);
  });

  test('making a later game first promotes the ancestors it needs', () {
    final before = parseChapter(
      name: 'Book',
      text:
          '[Event "Open"]\n\n1. e4 e5 2. Nf3 *\n\n'
          '[Event "Sicilian"]\n\n1. e4 c5 (1... e5 2. Bc4) *\n',
    );
    expect(
      madeMainLine(before, at: at(before, ['e4', 'e5', 'Nf3'])),
      isA<ChapterUnchanged>(),
    );

    final after = edited(
      madeMainLine(before, at: at(before, ['e4', 'e5', 'Bc4'])),
    );

    expect(after.games.order, [1, 0]);
    expect(after.games.rewritten, {1});
    expect(mainlineSans(after.chapter.tree), ['e4', 'e5', 'Bc4']);
    expect(after.chapter.lines[1].text, before.lines[0].text);
  });

  test('promoting a branch inside one game rewrites that game', () {
    final before = parseChapter(name: 'One', text: oneGameWithVariation);

    final after = edited(
      variationPromoted(before, at: at(before, ['e4', 'c5'])),
    );

    expect(movesOf(after.chapter), '1. e4 c5 (1... e5 2. Nf3) *');
    expect(after.games.rewritten, {0});
    expect(after.games.order, [0]);
  });

  test('promoting a move reached through a variation of its game never '
      'changes the main line above it', () {
    const underVariation = '''
[Event "A"]
[Result "*"]

1. d4 d5 *

[Event "B"]
[Result "*"]

1. e4 (1. d4 Nf6) *
''';
    const mirror = '''
[Event "A"]
[Result "*"]

1. e4 (1. d4 d5) *

[Event "B"]
[Result "*"]

1. d4 Nf6 *
''';
    for (final (text, mainMove) in [(underVariation, 'd4'), (mirror, 'e4')]) {
      final before = parseChapter(name: 'Mixed', text: text);
      expect(before.tree.children.first.san, mainMove);

      final edit = variationPromoted(before, at: at(before, ['d4', 'Nf6']));

      if (edit case ChapterEdited(:final chapter)) {
        expect(chapter.tree.children.first.san, mainMove);
      } else {
        expect(edit, isA<ChapterEditRefused>());
      }
    }
  });

  test('promoting a move that is already first changes nothing', () {
    final before = book();

    expect(
      variationPromoted(before, at: at(before, ['d4', 'd5'])),
      isA<ChapterUnchanged>(),
    );
  });

  test('only the game supplying the promoted reply is rewritten', () {
    for (final (prefix, order) in [
      ('', [0, 1]),
      ('[Event "First"]\n\n1. e4 d5 *\n\n', [1, 0, 2]),
    ]) {
      final before = parseChapter(
        name: 'Book',
        text:
            '$prefix[Event "Open"]\n\n1. e4 e5 (1... c5) *\n\n'
            '[Event "French"]\n\n1. e4 e6 (1... c5) *\n',
      );
      for (final edit in [variationPromoted, madeMainLine]) {
        final after = edited(edit(before, at: at(before, ['e4', 'c5'])));

        expect(mainlineSans(after.chapter.tree), ['e4', 'c5']);
        expect(after.games.order, order);
        expect(after.games.rewritten, {order.first});
        expect(after.chapter.lines.last.text, before.lines.last.text);
      }
    }
  });

  test(
    'promoting the first merged reply preserves the second game’s training line',
    () async {
      final fixture = await openSession(
        '$oneGameWithVariation\n'
        '[Event "Sicilian"]\n[Result "*"]\n\n1. e4 c5 (1... e5) *\n',
      );
      addTearDown(fixture.dispose);
      final session = fixture.session;
      final reply = at(session.chapter!, ['e4', 'e5']);
      expect(reply.indexes.last, 0);

      expect(promoteVariation(session, reply), isNull);
      await fixture.saver.flush();

      final saved = parseChapter(name: fixture.ref.name, text: fixture.onDisk);
      final lines = trainingLines(saved, source: fixture.ref.path);
      expect(lines[1].moves.map((move) => move.san), ['e4', 'c5']);
      expect(fixture.store.requestedSaves, isEmpty);
    },
  );

  test('deleting from a move cuts every game that plays it', () {
    final before = book();

    final after = edited(
      movesDeleted(before, at: at(before, ['d4', 'd5', 'c4'])),
    );

    expect(movesOf(after.chapter), '1. d4 d5 (1... Nf6) *');
    expect(after.games.order, [0, 1, 2]);
    expect(after.games.rewritten, {0, 2});
  });

  test('deleting a variation inside a game takes that variation, not the '
      'main line beside it', () {
    final before = parseChapter(
      name: 'Book',
      text:
          '// Book\n// Color: White\n\n'
          '[Event "A"]\n[Result "*"]\n\n1. d4 d5 2. c4 (2. Nf3 Nf6) e6 *\n\n'
          '[Event "B"]\n[Result "*"]\n\n1. e4 *\n',
    );

    final after = edited(
      movesDeleted(before, at: at(before, ['d4', 'd5', 'Nf3'])),
    );

    expect(after.chapter.lines.first.text, contains('1. d4 d5 2. c4 e6 *'));
    expect(after.chapter.lines.first.text, isNot(contains('Nf3')));
  });

  test('a chapter showing a game past the end of its file changes nothing', () {
    final merged = book();
    final past = Chapter(
      name: merged.name,
      side: merged.side,
      preamble: merged.preamble,
      lines: merged.lines,
      tree: merged.tree,
      game: merged.lines.length,
    );

    expect(movesDeleted(past, at: at(merged, ['d4'])), isA<ChapterUnchanged>());
  });

  test('a game that still has a move is cut short rather than removed', () {
    final before = book();

    final after = edited(movesDeleted(before, at: at(before, ['d4', 'Nf6'])));

    expect(namesOf(after.chapter), ["Queen's", 'Indian', 'Slav']);
    expect(after.chapter.lines[1].text, endsWith('1. d4 *'));
    expect(after.games.order, [0, 1, 2]);
    expect(after.games.rewritten, {1});
    expect(movesOf(after.chapter), '1. d4 d5 2. c4 e6 (2... c6) *');
  });

  test('a game left with no moves keeps its name and its place', () {
    final before = book();

    final after = edited(movesDeleted(before, at: at(before, ['d4'])));

    expect(namesOf(after.chapter), ["Queen's", 'Indian', 'Slav']);
    expect(after.games.order, [0, 1, 2]);
    expect(after.games.rewritten, {0, 1, 2});
    expect(after.chapter.tree.isEmpty, isTrue);
  });

  test('a game left with no moves keeps the chapter introduction', () {
    const one = '''
// One
// Color: White

[Event "Only"]
[Result "*"]
[LineID "line_one"]

{The chapter introduction} 1. d4 *
''';
    final before = parseChapter(name: 'One', text: one);

    final after = edited(movesDeleted(before, at: at(before, ['d4'])));

    final written = writeChapter(after.chapter);
    expect(written, contains('{The chapter introduction}'));
    expect(written, contains('[LineID "line_one"]'));
    expect(parseChapter(name: 'One', text: written).lines, hasLength(1));
  });

  test('the file a deletion produces reads back as the tree it made', () {
    final before = book();

    final after = edited(
      movesDeleted(before, at: at(before, ['d4', 'd5', 'c4'])),
    );

    final reread = parseChapter(
      name: 'Book',
      text: writeChapter(after.chapter),
    );
    expect(movesOf(reread), movesOf(after.chapter));
  });

  group('a game that plays a move twice', () {
    // `1... e5` on the main line and again as a variation beside it: the
    // merged tree shows one e5, with both copies' moves under it.
    Chapter twice() => parseChapter(
      name: 'Twice',
      text:
          '[Event "A"]\n[Result "*"]\n\n'
          '1. e4 e5 (1... e5 {alt} 2. Bc4) 2. Nf3 *\n',
    );

    test('deleting a move under the second copy deletes it', () {
      final chapter = twice();
      final cut = edited(
        movesDeleted(chapter, at: at(chapter, ['e4', 'e5', 'Bc4'])),
      );
      expect(
        writeChapter(cut.chapter),
        contains('1. e4 e5 (1... e5 {alt}) 2. Nf3'),
      );
    });

    test('deleting the move takes both copies', () {
      final chapter = twice();
      final cut = edited(movesDeleted(chapter, at: at(chapter, ['e4', 'e5'])));
      expect(movesOf(cut.chapter), '1. e4 *');
    });

    test('promoting under the repeated moves is refused, not guessed at', () {
      final chapter = twice();
      for (final edit in [variationPromoted, madeMainLine]) {
        expect(
          edit(chapter, at: at(chapter, ['e4', 'e5', 'Bc4'])),
          isA<ChapterEditRefused>(),
        );
      }
    });
  });

  test('a line that could not be read in full refuses the edit', () {
    final before = parseChapter(name: 'Hurt', text: brokenSecondGame);

    final refused = movesDeleted(before, at: at(before, ['e4', 'e5']));

    expect(
      (refused as ChapterEditRefused).reason,
      'a line in the way could not be read in full',
    );
  });

  test('the root is not a move, so nothing is deleted from it', () {
    expect(
      movesDeleted(book(), at: const NodePath.root()),
      isA<ChapterUnchanged>(),
    );
  });

  test('the chapter fixtures survive a promotion and read back', () {
    final before = parseChapter(name: 'Gambit', text: whiteChapter);

    final after = edited(
      madeMainLine(before, at: at(before, ['d4', 'd5', 'c4', 'c6'])),
    );

    final reread = parseChapter(
      name: 'Gambit',
      text: writeChapter(after.chapter),
    );
    expect(movesOf(reread), movesOf(after.chapter));
    expect(reread.tree.children.first.children.first.san, 'd5');
  });

  group('the whitespace between games', () {
    const heading = '// Book\n// Color: White\n\n';
    const first = '[Event "Queen\'s"]\n[Result "*"]\n\n1. d4 d5 2. c4 e6 *';
    const second = '[Event "Indian"]\n[Result "*"]\n\n1. d4 Nf6 *';
    const third = '[Event "Slav"]\n[Result "*"]\n\n1. d4 d5 2. c4 c6 *';

    test('stays where it was when a file ends without a newline', () {
      const file = '$heading$first\n\n$second\n\n$third';
      final before = parseChapter(name: 'Book', text: file);

      final after = edited(
        madeMainLine(before, at: at(before, ['d4', 'd5', 'c4', 'c6'])),
      );

      final written = writeChapter(after.chapter);
      expect(written, '$heading$third\n\n$first\n\n$second');
      expect(splitChapterText(written).games, hasLength(3));
    });

    test('stays where it was in a file written with CRLF', () {
      const file =
          '// Book\r\n// Color: White\r\n\r\n'
          '$first\r\n\r\n$second\r\n\r\n$third';
      final before = parseChapter(name: 'Book', text: file);

      final after = edited(madeMainLine(before, at: at(before, ['d4', 'Nf6'])));

      expect(
        writeChapter(after.chapter),
        '// Book\r\n// Color: White\r\n\r\n'
        '$second\r\n\r\n$first\r\n\r\n$third',
      );
    });

    test('stays where it was when a line is taken out', () {
      const file = '$heading$first\n\n$second\n\n$third';
      final before = parseChapter(name: 'Book', text: file);

      final after = edited(linesTakenOut(before, games: {0}));

      expect(writeChapter(after.chapter), '$heading$second\n\n$third');
    });
  });
}

const oneGameWithVariation = '''
// One
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 (1... c5) 2. Nf3 *
''';

/// Two games, the second of which holds a word no reader can take, so it
/// keeps its own bytes and every edit that would write it is refused.
const brokenSecondGame = '''
// Hurt
// Color: White

[Event "Fine"]
[Result "*"]

1. e4 e5 2. Nf3 *

[Event "Broken"]
[Result "*"]

1. e4 e5 2. Qq9 *
''';
