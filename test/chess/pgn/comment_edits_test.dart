import 'package:chess_auto_prep/chess/pgn/board_shapes.dart';
import 'package:chess_auto_prep/chess/pgn/branch_edits.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edits.dart';
import 'package:chess_auto_prep/chess/pgn/comment_edits.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/pgn/line_id_pins.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:chess_auto_prep/chess/pgn/move_text.dart';
import 'package:dartchess/dartchess.dart' show Square;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fixtures.dart';

String movesOf(Chapter chapter) => writeMoveText(chapter.tree, terminator: '*');

/// The chapter written out and read back, which is what the file holds and
/// the next session sees.
Chapter reread(Chapter chapter) =>
    parseChapter(name: chapter.name, text: writeChapter(chapter));

/// The chapter the move landed in; the cast fails the test when the move
/// was rejected.
Chapter added(Chapter chapter, NodePath at, String uci) =>
    (addMove(chapter, at: at, uci: uci) as MoveAdded).chapter;

/// The chapter the comment landed in; the cast fails the test when the
/// chapter refused the edit.
Chapter commented(
  Chapter chapter, {
  required NodePath at,
  required String? text,
}) => (setComment(chapter, at: at, text: text) as CommentWritten).chapter;

Chapter white() => parseChapter(name: 'Gambit', text: whiteChapter);

Chapter black() => parseChapter(name: 'Sicilian', text: blackChapter);

void main() {
  test('position and move glyphs coexist in conventional display order', () {
    final before = white();
    final at = NodePath.of([0]);
    final quality =
        (setGlyph(before, at: at, nag: 1) as CommentWritten).chapter;
    final position =
        (setGlyph(quality, at: at, nag: 16, position: true) as CommentWritten)
            .chapter;
    expect(position.tree.nodeAt(at)!.nags, [1, 16]);
    final changed =
        (setGlyph(position, at: at, nag: 2) as CommentWritten).chapter;
    expect(changed.tree.nodeAt(at)!.nags, [2, 16]);
    final cleared =
        (setGlyph(changed, at: at, position: true) as CommentWritten).chapter;
    expect(cleared.tree.nodeAt(at)!.nags, [2]);
  });

  test('a glyph reaches every game showing the same glyphs, whatever '
      'order its file wrote them in', () {
    final before = parseChapter(
      name: 'Shared',
      text:
          '[Event "A"]\n[Result "*"]\n\n1. d4 d5 \$14 \$16 2. c4 *\n\n'
          '[Event "B"]\n[Result "*"]\n\n1. d4 d5 \$16 \$14 2. Nf3 *\n',
    );
    final after =
        (setGlyph(before, at: NodePath.of([0, 0]), nag: 1) as CommentWritten)
            .chapter;
    expect(after.lines[0].text, contains(r'$1 '));
    expect(after.lines[1].text, contains(r'$1 '));
  });

  test('a drawish position is a position glyph', () {
    expect(isPositionGlyph(10), isTrue);
    expect(isPositionGlyph(1), isFalse);
    expect(
      [for (var nag = 0; nag <= 7; nag++) isGlyph(nag)],
      [false, true, true, true, true, true, true, false],
    );
  });

  test('a marker goes into the games that already have a note on the move', () {
    final before = parseChapter(
      name: 'Shared',
      text:
          '[Event "A"]\n[Result "*"]\n\n1. d4 d5 {first} 2. c4 *\n\n'
          '[Event "B"]\n[Result "*"]\n\n1. d4 d5 2. Nf3 *\n',
    );
    final after =
        (setMarker(before, at: NodePath.of([0, 0]), marker: '[%quiz]', on: true)
                as CommentWritten)
            .chapter;
    expect(after.lines[0].text, contains('[%quiz]'));
    expect(after.lines[1].text, before.lines[1].text);
  });

  test('a chapter showing a game past the end of its file writes nothing', () {
    final file = white();
    final past = Chapter(
      name: file.name,
      side: file.side,
      preamble: file.preamble,
      lines: file.lines,
      tree: file.tree,
      game: file.lines.length,
    );
    final result =
        setComment(past, at: NodePath.of([0]), text: 'note') as CommentWritten;
    expect(result.written, GamesWritten.nothing);
  });

  test('a comment on a shared move with no comment yet goes in one game', () {
    final before = white();
    // 1. d4 d5, played by the first two games but not the third, and
    // commented in neither.
    final after = commented(
      before,
      at: NodePath.of([0, 0]),
      text: 'Symmetrical',
    );
    expect(after.lines[0].text, contains('d5 {Symmetrical}'));
    expect(after.lines[1].text, before.lines[1].text);
    expect(after.lines[2].text, before.lines[2].text);
    final d5 = reread(after).tree.children.single.children.first;
    expect(d5.comment, 'Symmetrical');
  });

  group('a move two games play with notes of their own', () {
    const shared =
        '[Event "A"]\n[Result "*"]\n\n1. d4 d5 {first} 2. c4 *\n\n'
        '[Event "B"]\n[Result "*"]\n\n1. d4 d5 {second} 2. Nf3 *\n\n'
        '[Event "C"]\n[Result "*"]\n\n1. d4 d5 2. Bf4 *\n';
    final d5 = NodePath.of([0, 0]);

    test('changing the shown glyph preserves a different glyph in game B', () {
      final before = parseChapter(
        name: 'Shared',
        text: shared
            .replaceFirst('{first}', r'$1')
            .replaceFirst('{second}', r'$2'),
      );
      expect(before.tree.nodeAt(d5)!.nags, [1]);

      final edit = setGlyph(before, at: d5, nag: 3) as CommentWritten;
      expect(edit.chapter.lines[0].text, contains(r'd5 $3'));
      expect(edit.chapter.lines[1].text, before.lines[1].text);
      expect(edit.written.rewritten, {0});
    });

    test('adding a move glyph keeps the visible position glyph beside it', () {
      final before = parseChapter(
        name: 'Shared',
        text:
            '[Event "A"]\n\n1. d4 d5 *\n\n'
            '[Event "B"]\n\n1. d4 d5 \$14 *\n\n'
            '[Event "C"]\n\n1. d4 d5? *\n',
      );
      expect(before.tree.nodeAt(d5)!.nags, [14]);

      final edit = setGlyph(before, at: d5, nag: 1) as CommentWritten;
      expect(edit.written.rewritten, {1});
      expect(edit.chapter.lines[0].text, before.lines[0].text);
      expect(edit.chapter.lines[1].text, contains(r'd5 $1 $14'));
      expect(edit.chapter.lines[2].text, before.lines[2].text);
      expect(reread(edit.chapter).tree.nodeAt(d5)!.nags, [1, 14]);
    });

    test('only games with the same whole move-glyph group are edited', () {
      final before = parseChapter(
        name: 'Shared',
        text:
            '[Event "A"]\n\n1. d4 d5! *\n\n'
            '[Event "B"]\n\n1. d4 d5 \$1 \$2 *\n\n'
            '[Event "C"]\n\n1. d4 d5! \$16 *\n',
      );
      final edit = setGlyph(before, at: d5, nag: 3) as CommentWritten;
      expect(edit.written.rewritten, {0, 2});
      expect(edit.chapter.lines[0].text, contains(r'd5 $3'));
      expect(edit.chapter.lines[1].text, before.lines[1].text);
      expect(edit.chapter.lines[2].text, contains(r'd5 $3 $16'));
    });

    test('the first glyph on a shared move goes into the first game', () {
      final before = parseChapter(name: 'Shared', text: shared);
      final edit = setGlyph(before, at: d5, nag: 1) as CommentWritten;
      expect(edit.written.rewritten, {0});
      expect(edit.chapter.lines[0].text, contains(r'd5 $1 {first}'));
      expect(edit.chapter.lines[1].text, before.lines[1].text);
      expect(edit.chapter.lines[2].text, before.lines[2].text);
    });

    test('an edit rewrites the note shown and keeps the one never shown', () {
      final before = parseChapter(name: 'Shared', text: shared);
      final after = commented(before, at: d5, text: 'Ours');
      expect(after.lines[0].text, contains('d5 {Ours}'));
      expect(after.lines[1].text, before.lines[1].text);
      expect(after.lines[2].text, before.lines[2].text);
    });

    test('games holding the same note are all rewritten', () {
      final before = parseChapter(
        name: 'Shared',
        text: shared.replaceFirst('{second}', '{first}'),
      );
      final after = commented(before, at: d5, text: 'Ours');
      expect(after.lines[0].text, contains('d5 {Ours}'));
      expect(after.lines[1].text, contains('d5 {Ours}'));
      expect(after.lines[2].text, before.lines[2].text);
    });

    test('clearing removes the note shown, and the other one shows next', () {
      final before = parseChapter(name: 'Shared', text: shared);
      final after = commented(before, at: d5, text: '');
      expect(after.lines[0].text, isNot(contains('first')));
      expect(after.lines[1].text, before.lines[1].text);
      final shown = reread(after).tree.children.single.children.first;
      expect(shown.comment, 'second');
    });

    test('a clock with no words does not reach the words it hides', () {
      final before = parseChapter(
        name: 'Shared',
        text: shared.replaceFirst('{first}', '{[%clk 0:10:00]}'),
      );
      final after = commented(before, at: d5, text: 'Ours');
      expect(after.lines[0].text, contains('d5 {Ours [%clk 0:10:00]}'));
      expect(after.lines[1].text, before.lines[1].text);
    });

    test('arrows are drawn only where the arrows shown were', () {
      final before = parseChapter(
        name: 'Shared',
        text: shared
            .replaceFirst('{first}', '{[%cal Ge2e4]}')
            .replaceFirst('{second}', '{[%cal Rd1d4]}'),
      );
      final edit = setShapes(
        before,
        at: d5,
        shapes: const [BoardShape(Square.c2, Square.c4, ShapeColour.blue)],
      );
      final after = (edit as ChapterEdited).chapter;
      expect(after.lines[0].text, contains('d5 {[%cal Bc2c4]}'));
      expect(after.lines[1].text, before.lines[1].text);
      expect(after.lines[2].text, before.lines[2].text);
    });

    test('the same arrows written in another order are redrawn too', () {
      final before = parseChapter(
        name: 'Shared',
        text: shared
            .replaceFirst('{first}', '{[%cal Ge2e4,Rd1d4]}')
            .replaceFirst('{second}', '{[%cal Rd1d4,Ge2e4]}'),
      );
      final edit = setShapes(
        before,
        at: d5,
        shapes: const [BoardShape(Square.c2, Square.c4, ShapeColour.blue)],
      );
      final after = (edit as ChapterEdited).chapter;
      expect(after.lines[0].text, contains('d5 {[%cal Bc2c4]}'));
      expect(after.lines[1].text, contains('d5 {[%cal Bc2c4]}'));
      expect(after.lines[2].text, before.lines[2].text);
    });
  });

  test('a comment at the root path is the chapter introduction', () {
    final before = white();
    final after = commented(
      before,
      at: const NodePath.root(),
      text: 'Play the Exchange.',
    );
    expect(after.tree.rootComment, 'Play the Exchange.');
    expect(after.lines[0].text, contains('{Play the Exchange.} 1. d4'));
    expect(after.lines[1].text, before.lines[1].text);
    expect(reread(after).tree.rootComment, 'Play the Exchange.');
  });

  test('a new chapter keeps its introduction before the first move', () {
    final before = parseChapter(name: 'Sidelines', text: emptyChapter);
    final after = commented(
      before,
      at: const NodePath.root(),
      text: 'Play for d5',
    );
    expect(reread(after).tree.rootComment, 'Play for d5');
    final played = reread(added(reread(after), const NodePath.root(), 'e2e4'));
    expect(played.lines, hasLength(1));
    expect(played.tree.rootComment, 'Play for d5');
    expect(played.tree.children.single.san, 'e4');
  });

  test('an arrow drawn at the start of an empty chapter is kept', () {
    const arrow = BoardShape(Square.e2, Square.e4, ShapeColour.green);
    final before = parseChapter(name: 'Sidelines', text: emptyChapter);
    final edit = setShapes(
      before,
      at: const NodePath.root(),
      shapes: const [arrow],
    );
    final after = reread((edit as ChapterEdited).chapter);
    expect(shapesIn(after.tree.rootComment), [arrow]);
    final played = reread(added(after, const NodePath.root(), 'e2e4'));
    expect(played.lines, hasLength(1));
    expect(shapesIn(played.tree.rootComment), [arrow]);
  });

  test('clearing a root arrow lets an empty chapter accept an endgame', () {
    const arrow = BoardShape(Square.e2, Square.e4, ShapeColour.green);
    var chapter = parseChapter(name: 'Sidelines', text: emptyChapter);
    for (final shapes in const <List<BoardShape>>[
      [arrow],
      [],
    ]) {
      final edit = setShapes(
        chapter,
        at: const NodePath.root(),
        shapes: shapes,
      );
      chapter = switch (edit) {
        ChapterEdited(:final chapter) => reread(chapter),
        ChapterUnchanged() => chapter,
        ChapterEditRefused(:final reason) => fail(reason),
      };
    }
    expect(chapter.lines, isEmpty);
    final endgame = parseChapter(
      name: 'Pawn ending',
      text:
          '[Event "Ending"]\n[SetUp "1"]\n'
          '[FEN "4k3/8/8/8/3P4/8/8/4K3 w - - 0 1"]\n\n1. Kd2 *\n',
    );
    final moved = linesAddedTo(chapter, lines: endgame.lines) as ChapterEdited;
    expect(reread(moved.chapter).tree.rootFen, endgame.tree.rootFen);
  });

  group('erasing an arrow keeps a line whose moves were deleted', () {
    const arrow = BoardShape(Square.e2, Square.e4, ShapeColour.green);

    /// [text] with its first move deleted, then an arrow drawn at the start
    /// and erased.
    String drawnAndErased(String text) {
      var chapter = parseChapter(name: 'Lines', text: text);
      for (final edit in [
        (Chapter c) => movesDeleted(c, at: NodePath.of([0])),
        for (final shapes in const <List<BoardShape>>[
          [arrow],
          [],
        ])
          (Chapter c) =>
              setShapes(c, at: const NodePath.root(), shapes: shapes),
      ]) {
        chapter = switch (edit(chapter)) {
          final ChapterEdited done => reread(
            withIdsPinned(chapter, done.chapter, done.games).chapter,
          ),
          _ => fail('the edit was refused'),
        };
      }
      return writeChapter(chapter);
    }

    const line =
        '// Endings\n// Color: White\n\n[Event "Repertoire Line"]\n'
        '[White "Me"]\n[Black "Training"]\n[Result "*"]\n';

    test('with the position it starts from', () {
      const root = '8/8/8/4k3/8/8/4P3/4K3 w - - 0 1';
      final text = drawnAndErased(
        '$line[FEN "$root"]\n[SetUp "1"]\n\n1. Kd2 Kd4 *\n',
      );
      expect(parseChapter(name: 'Lines', text: text).tree.rootFen.value, root);
    });

    test('with the id its training is kept under', () {
      final text = drawnAndErased('$line[LineID "abc"]\n\n1. e4 e5 *\n');
      expect(text, contains('[LineID "abc"]'));
    });

    test('with an id it never named', () {
      final text = drawnAndErased('$line\n1. e4 e5 *\n');
      expect(text, contains('[LineID "line_'));
    });
  });

  test('an edit to the prose keeps the engine and clock tokens', () {
    // 1. d4 d5 2. c4 e6, whose comment is nothing but tokens.
    final after = commented(
      white(),
      at: NodePath.of([0, 0, 0, 0]),
      text: 'Main line',
    );
    expect(
      after.lines[0].text,
      contains('e6 {Main line [%eval 0.21] [%clk 0:29:41]}'),
    );
  });

  test('removing a comment removes the prose and keeps the tokens', () {
    // 1. d4 d5 2. c4 c6 {The Slav [%eval 0.18]}
    final after = commented(white(), at: NodePath.of([0, 0, 0, 1]), text: '');
    expect(after.lines[1].text, contains('c6 {[%eval 0.18]}'));
    expect(after.lines[1].text, isNot(contains('The Slav')));
  });

  test('a comment on a move one game plays leaves the others alone', () {
    final before = white();
    final after = commented(
      before,
      at: NodePath.of([0, 1]),
      text: 'A different defence',
    );
    expect(after.lines[2].text, contains('Nf6 {A different defence}'));
    expect(after.lines[0].text, before.lines[0].text);
    expect(after.lines[1].text, before.lines[1].text);
  });

  test('a comment inside a variation stays inside that variation', () {
    final before = black();
    final after = commented(
      before,
      at: NodePath.of([0, 0, 1]),
      text: 'Open Sicilian',
    );
    expect(after.lines[0].text, contains('(2... Nc6 {Open Sicilian} 3. d4)'));
    expect(writeChapter(reread(after)), writeChapter(after));
  });

  test('commenting a game whose tags hold an escaped quote keeps them all', () {
    const file =
        '[Event "He said \\"go\\""]\n'
        '[Result "*"]\n'
        '[LineID "line_abc"]\n'
        '\n'
        '1. d4 *\n';
    final after = commented(
      parseChapter(name: 'Quoted', text: file),
      at: NodePath.of([0]),
      text: 'Main line',
    );
    final line = after.lines.single;
    expect(line.tags.whereType<PgnTag>().map((t) => t.key), [
      'Event',
      'Result',
      'LineID',
    ]);
    expect(line.lineId, 'line_abc');
    expect(line.text, contains(r'[Event "He said \"go\""]'));
    expect(line.text, contains('1. d4 {Main line} *'));
  });

  group('a game reading could not finish', () {
    final chapter = parseChapter(name: 'Partial', text: partlyReadChapter);

    test('is read only as far as it could be read', () {
      expect(chapter.lines[2].isWhole, isFalse);
      expect(chapter.gameCount, 3);
      expect(chapter.issues.single.game, 2);
    });

    test('refuses a comment on a move it plays, and changes nothing', () {
      expect(
        setComment(chapter, at: NodePath.of([0]), text: 'mine'),
        isA<GameNotWhole>(),
      );
      expect(writeChapter(chapter), partlyReadChapter);
    });

    test('keeps its bytes when a comment goes into another game', () {
      final after = commented(
        chapter,
        at: NodePath.of([0, 0]),
        text: 'Symmetrical',
      );
      expect(after.lines[0].text, contains('d5 {Symmetrical}'));
      expect(after.lines[2].text, chapter.lines[2].text);
      expect(writeChapter(after), contains('1. d4 e6 -- 2. c4 {also vital} *'));
    });
  });

  group('a game reading could not finish, in other places', () {
    final chapter = parseChapter(name: 'Partial', text: partlyReadChapter);

    test('refuses the chapter introduction when it is the first game', () {
      final first = parseChapter(name: 'First', text: partialFirstChapter);
      expect(
        setComment(first, at: const NodePath.root(), text: 'Mine'),
        isA<GameNotWhole>(),
      );
      expect(writeChapter(first), partialFirstChapter);
    });

    test('is not extended; the move becomes a game of its own', () {
      // 1. d4 e6 is the end of the third game, but that game keeps its bytes.
      final after = added(chapter, NodePath.of([0, 2]), 'c2c4');
      expect(after.lines[2].text, chapter.lines[2].text);
      expect(after.lines, hasLength(4));
      expect(after.lines.last.text, endsWith('1. d4 e6 2. c4 *'));
    });

    test('an illegal move protects the moves written after it', () {
      final illegal = parseChapter(name: 'Illegal', text: illegalMoveChapter);
      expect(illegal.lines[1].isWhole, isFalse);
      expect(
        setComment(illegal, at: NodePath.of([0, 0]), text: 'mine'),
        isA<GameNotWhole>(),
      );
      expect(writeChapter(illegal), illegalMoveChapter);
    });
  });
}

/// Three games from 1. d4. In the third, `--` is White's ply, so `2. c4`
/// after it is White moving twice; reading stops there and the moves after
/// it are in the file and not in the tree.
const partlyReadChapter = '''
// Color: White

[Event "A"]
[Result "*"]

1. d4 d5 *

[Event "B"]
[Result "*"]

1. d4 Nf6 *

[Event "C"]
[Result "*"]

1. d4 e6 -- 2. c4 {also vital} *
''';

/// A chapter whose first game — the one the introduction belongs to — is the
/// one reading could not finish, for the same reason.
const partialFirstChapter = '''
// Color: White

[Event "C"]
[Result "*"]

1. d4 e6 -- 2. c4 *

[Event "A"]
[Result "*"]

1. d4 d5 *
''';

/// Two games, the second of which plays a move that is not legal; reading
/// stops there and the moves after it stay in the file only.
const illegalMoveChapter = '''
// Color: White

[Event "A"]
[Result "*"]

1. e4 e5 *

[Event "B"]
[Result "*"]

1. e4 e5 2. Ke3 Nf6 {kept} *
''';
