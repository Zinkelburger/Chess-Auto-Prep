import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edits.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/pgn/line_id_pins.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/pgn/repertoire_import.dart';
import 'package:chess_auto_prep/chess/training/sitting.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/study_fixture.dart' show twoChapterStudy;

GameTree line(String moves) =>
    readGame('[Event "x"]\n[Result "*"]\n\n$moves *\n').tree!;

void main() {
  final created = DateTime(2026, 9, 22, 12);

  ImportedChapters imported(String text) =>
      readImport(text, created: created) as ImportedChapters;

  Chapter chapterOf(ImportedChapter chapter) =>
      parseChapter(name: chapter.title, text: chapter.text);

  String fixture(String name) =>
      File('test/fixtures/pgn/$name').readAsStringSync();

  test(
    'a game with variations becomes one line per leaf, in reading order',
    () {
      final read = imported('''
[Event "Italian"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 (3... Nf6 4. d3 (4. Ng5 d5)) 4. c3 *
''');
      expect(read.lines, 3);
      final chapter = chapterOf(read.chapters.single);
      expect(read.chapters.single.title, 'Main');
      expect(chapter.lines, hasLength(3));
      expect(chapter.lines[0].text, endsWith('3. Bc4 Bc5 4. c3 *'));
      expect(chapter.lines[1].text, endsWith('3. Bc4 Nf6 4. d3 *'));
      expect(chapter.lines[2].text, endsWith('3. Bc4 Nf6 4. Ng5 d5 *'));
      // The main line keeps the game's name; a sideline is named for the move
      // where it left it and records where it branched.
      expect(chapter.lines[0].text, contains('[Event "Italian"]'));
      expect(chapter.lines[1].text, contains('[Event "Italian — 3...Nf6"]'));
      expect(chapter.lines[1].text, contains('[BranchPlies "5"]'));
      expect(chapter.lines[2].text, contains('[Event "Italian — 4.Ng5"]'));
      expect(chapter.lines[2].text, contains('[BranchPlies "5 6"]'));
      // Each line is a game the reader takes whole.
      for (final line in chapter.lines) {
        expect(line.isWhole, isTrue, reason: line.text);
      }
    },
  );

  test(
    'a sideline drops the line id, so training rows stay with the main line',
    () {
      final read = imported('''
[Event "x"]
[LineID "line_abc"]
[Result "*"]

1. e4 e5 (1... c5) *
''');
      final chapter = chapterOf(read.chapters.single);
      expect(chapter.lines[0].lineId, 'line_abc');
      expect(chapter.lines[1].lineId, isNull);
    },
  );

  test('comments, glyphs and machine tokens ride along into the lines', () {
    final read = imported('''
[Event "x"]
[Result "*"]

{Intro} 1. e4 {[%eval 0.3] the move} e5 \$1 ({A note} 1... c5 {Sicilian [%clk 0:01:00]}) 2. Nf3 *
''');
    final chapter = chapterOf(read.chapters.single);
    expect(
      chapter.lines[0].text,
      contains('{Intro} 1. e4 {[%eval 0.3] the move} e5 \$1 2. Nf3 *'),
    );
    // The comment that introduced the variation lands on the move before it.
    expect(
      chapter.lines[1].text,
      contains(
        '{Intro} 1. e4 {[%eval 0.3] the move A note} c5 {Sicilian [%clk 0:01:00]} *',
      ),
    );
  });

  test('a game with no variations is kept byte for byte', () {
    const game = '[Event "x"]\n[Result "*"]\n\n1. e4   e5 2. Nf3 *';
    final read = imported('$game\n');
    expect(read.chapters.single.text, endsWith('\n\n$game\n'));
  });

  test('a finished game is annotation, not repertoire, and is kept whole', () {
    final read = imported('''
[Event "x"]
[Result "1-0"]

1. e4 e5 (1... c5) 2. Nf3 1-0
''');
    expect(read.lines, 1);
    expect(read.chapters.single.text, contains('(1... c5)'));
  });

  test('finished games with the same moves are each kept', () {
    String game(String white) =>
        '[Event "Club"]\n[White "$white"]\n[Black "Sam"]\n[Result "1-0"]\n\n'
        '1. e4 1-0';
    final read = imported(
      '${game('Alice')}\n\n${game('Bob')}\n\n${game('Bob')}',
    );
    expect(chapterOf(read.chapters.single).lines.map((l) => l.text), [
      game('Alice'),
      game('Bob'),
    ]);
  });

  test(
    'identical moves from different starting positions both survive import',
    () {
      const other = Fen('7k/8/8/8/8/8/4P3/K7 w - - 0 1');
      final read = imported(
        '[Event "Practice"]\n\n1. e4 *\n\n'
        '[Event "Practice"]\n[SetUp "1"]\n[FEN "${other.value}"]\n\n1. e4 *',
      );
      final chapter = chapterOf(read.chapters.single);
      expect(chapter.lines.map((line) => line.tree!.rootFen), [
        Fen.initial,
        other,
      ]);
      expect(chapter.lines.map((line) => line.tree!.children.single.san), [
        'e4',
        'e4',
      ]);
    },
  );

  test('drills differing only in the halfmove clock keep the first PGN', () {
    const position =
        'rnbqkb1r/ppp1pppp/5n2/3p4/3P4/5N2/PPP1PPPP/RNBQKB1R w KQkq -';
    String drill(int clock) =>
        '[Event "Practice"]\n[SetUp "1"]\n'
        '[FEN "$position $clock 3"]\n\n3. c4 *';

    final first = drill(2);
    final read = imported('$first\n\n${drill(0)}');
    expect(read.lines, 1);
    expect(chapterOf(read.chapters.single).lines.single.text, first);
  });

  test('a movetext result keeps an annotated game whole and out of Learn', () {
    final read = imported('[Event "Practice"]\n\n1. e4 (1. d4) e5 1-0');
    final chapter = chapterOf(read.chapters.single);
    expect(chapter.lines, hasLength(1));
    final game = chapter.lines.single;
    expect(game.terminator, '1-0');
    final moves = game.tree!.children;
    expect(moves.map((m) => m.san), ['e4', 'd4']);
    expect(moves.first.children.single.san, 'e5');
    final lines = trainingLines(chapter, source: 'Practice.pgn');
    expect(lines.single.modelGame, isTrue);
    expect(toLearn(lines, const {}, created), isEmpty);
  });

  test('movetext results keep player names out of chapter titles', () {
    final read = imported(
      [
        for (final (name, move) in [
          ('Alice', 'e4'),
          ('Alice', 'd4'),
          ('Bob', 'c4'),
          ('Bob', 'e4'),
        ])
          '[Event "Club"]\n[White "$name"]\n[Black "Sam"]\n\n1. $move 1-0',
      ].join('\n\n'),
    );
    expect(read.chapters.map((chapter) => chapter.title), ['Main']);
    expect(read.lines, 4);
  });

  test('a Lichess study export is one chapter per ChapterName', () {
    final read = imported(fixture('lichess_study.pgn'));
    expect(read.chapters.map((c) => c.title), ['6.Bg5 e6', '6.Bg5 Nbd7']);
    expect(read.chapters[0].lines, 2, reason: 'the poisoned pawn is a line');
    expect(read.chapters[1].lines, 1);
    expect(read.chapters[0].text, startsWith('// 6.Bg5 e6\n'));
    expect(read.chapters[0].text, isNot(contains('// Chapter:')));
    expect(
      read.chapters[0].text,
      contains('// Created on 2026-09-22 12:00:00\n\n[Event'),
    );
  });

  test('each imported study chapter trains from its declared side', () {
    // Three of the four main lines end on White's move.
    final read = imported('''
$twoChapterStudy
[Event "Endgames: Bishop endings"]
[StudyName "Endgames"]
[ChapterName "Bishop endings"]
[Orientation "white"]

1. e4 c5 2. Nf3 *

[Event "Endgames: Knight endings"]
[StudyName "Endgames"]
[ChapterName "Knight endings"]
[Orientation "black"]

1. d4 Nf6 2. c4 *
''');
    final file = parseChapter(
      name: 'Endgames',
      text: courseText(read, created: created),
    );
    for (final (title, side) in const [
      ('Rook endings', Side.white),
      ('Pawn endings', Side.black),
      ('Bishop endings', Side.white),
      ('Knight endings', Side.black),
    ]) {
      final chapter = sectionView(file, title).chapter;
      final line = trainingLines(chapter, source: 'Endgames.pgn').single;
      expect(line.side, side, reason: title);
    }
  });

  for (final (side, moves, tagged) in const [
    (Side.black, '1. e4 c5', 4),
    (Side.white, '1. e4 c5 2. Nf3', 4),
    (Side.white, '1. e4 c5 2. Nf3', 3),
  ]) {
    test('a ${side.name} study with $tagged tagged chapters keeps '
        'its builder side and trains new branches', () {
      final games = [
        for (var i = 0; i < 4; i++)
          '[Event "Openings: Chapter $i"]\n'
              '[ChapterName "Chapter $i"]\n'
              '${i < tagged ? '[Orientation "${side.name}"]\n' : ''}'
              '\n$moves *\n',
      ];
      final file = parseChapter(
        name: 'Openings',
        text: courseText(imported(games.join('\n')), created: created),
      );
      final view = sectionView(file, 'Chapter 0');
      expect(view.chapter.side, side);
      final added =
          addMove(view.chapter, at: const NodePath.root(), uci: 'd2d4')
              as MoveAdded;
      final saved = spliced(
        view,
        added.chapter,
        GamesArranged.of(added.written, before: view.places.length),
      )!;
      final reopened = parseChapter(
        name: file.name,
        text: writeChapter(saved.file),
      );
      final lines = trainingLines(reopened, source: 'Openings.pgn');
      expect(lines.map((line) => line.game), [0, 1, 2, 3, 4]);
      expect(lines.map((line) => line.side), everyElement(side));
    });
  }

  test('a Chessable course is one chapter per title in the player header', () {
    final read = imported('''
[Event "?"]
[White "1) Introduction"]
[Black "Overview"]
[Result "*"]

1. d4 *

[Event "?"]
[White "2) 3...c6"]
[Black "Main line"]
[Result "*"]

1. d4 d5 2. Nf3 Nf6 3. e3 c6 *

[Event "?"]
[White "2) 3...c6"]
[Black "Early ...Bf5"]
[Result "*"]

1. d4 d5 2. Nf3 Nf6 3. e3 c6 4. Bd3 Bf5 (4... Bg4 5. c4) *

[Event "?"]
[White "Model games"]
[Black "Colle - Someone"]
[Result "*"]

1. d4 d5 2. Nf3 Nf6 3. e3 e6 (3... c5) 4. Bd3 *
''');
    expect(read.chapters.map((c) => c.title), [
      '1) Introduction',
      '2) 3...c6',
      'Model games',
    ]);
    expect(read.chapters[1].lines, 3);
    expect(read.chapters[2].lines, 1, reason: 'model games stay whole');
    final sideline = chapterOf(read.chapters[1]).lines[2];
    expect(
      sideline.text,
      contains('[White "2) 3...c6"]'),
      reason: 'never the chapter',
    );
    expect(sideline.text, contains('[Black "Early ...Bf5 — 4...Bg4"]'));
  });

  test(
    'a line listed under every chapter title is written once per chapter',
    () {
      final read = imported('''
[Event "?"]
[White "A"]
[Black "Line"]
[Result "*"]

1. e4 *

[Event "?"]
[White "A"]
[Black "Line"]
[Result "*"]

1. e4 *

[Event "?"]
[White "B"]
[Black "Line"]
[Result "*"]

1. d4 *

[Event "?"]
[White "B"]
[Black "Other"]
[Result "*"]

1. c4 *
''');
      expect(read.chapters[0].lines, 1);
      expect(read.chapters[1].lines, 2);
    },
  );

  test('spaced Black tags still distinguish lines with the same moves', () {
    final read = imported(
      '[Event "?"]\n[ChapterName "Main"]\n[Black "Line A" ]\n\n1. e4 *\n\n'
      '[Event "?"]\n[ChapterName "Main"]\n[Black "Line B" ]\n\n1. e4 *\n\n'
      '[Event "?"]\n[ChapterName "Main"]\n[Black "Line A"]\n\n1. e4 *',
    );
    final lines = chapterOf(read.chapters.single).lines;
    expect(lines.map((line) => line.text), [
      contains('[Black "Line A" ]'),
      contains('[Black "Line B" ]'),
    ]);
  });

  test('a file the app wrote keeps the side it states', () {
    final read = imported('// Color: Black\n\n[Event "x"]\n\n1. e4 c5 *\n');
    expect(read.side, Side.black);
    expect(read.chapters.single.text, contains('// Color: Black\n'));
  });

  test(
    'the side is read off the shape of the tree when the file does not say',
    () {
      // Nine White lines: Black branches at every turn, White never does.
      final buffer = StringBuffer();
      for (final reply in [
        'e5',
        'c5',
        'e6',
        'c6',
        'd5',
        'd6',
        'Nf6',
        'g6',
        'b6',
      ]) {
        buffer.write('[Event "x"]\n[Result "*"]\n\n1. e4 $reply 2. Nf3 *\n\n');
      }
      expect(imported(buffer.toString()).side, Side.white);
      // Turned around, it is a Black repertoire.
      final black = StringBuffer();
      for (final first in [
        'e4',
        'd4',
        'c4',
        'Nf3',
        'g3',
        'b3',
        'f4',
        'Nc3',
        'e3',
      ]) {
        black.write('[Event "x"]\n[Result "*"]\n\n1. $first c5 *\n\n');
      }
      expect(imported(black.toString()).side, Side.black);
    },
  );

  test('one chapter naming a side does not outvote lines plainly played '
      'for the other', () {
    final buffer = StringBuffer(
      '[Event "x"]\n[Orientation "white"]\n[Result "*"]\n\n1. e4 e5 *\n\n',
    );
    for (final first in ['e4', 'd4', 'c4', 'Nf3', 'g3', 'b3', 'f4', 'Nc3']) {
      buffer.write('[Event "x"]\n[Result "*"]\n\n1. $first c5 *\n\n');
    }
    final read = imported(buffer.toString());
    expect(read.side, isNull);
    expect(read.chapters.single.text, isNot(contains('// Color:')));
  });

  test('a handful of lines is not enough to guess a side from', () {
    final read = imported(
      '[Event "x"]\n\n1. e4 e5 *\n\n[Event "y"]\n\n1. d4 d5 *\n',
    );
    expect(read.side, isNull);
    expect(read.chapters.single.text, isNot(contains('// Color:')));
  });

  test('a restored version keeps a line whose moves were deleted', () {
    const emptied =
        '[Event "Pawn ending"]\n[Result "*"]\n'
        '[FEN "8/8/8/4k3/8/8/4P3/4K3 w - - 0 1"]\n[SetUp "1"]\n'
        '[LineID "abc"]\n\n{Take the opposition.} *\n';
    const line =
        '[Event "Main"]\n[Result "*"]\n'
        '[FEN "8/8/8/4k3/8/8/4P3/4K3 w - - 0 1"]\n[SetUp "1"]\n\n1. Kd2 *\n';
    final own = imported(
      '// Endings\n// Color: White\n\n$emptied\n$line',
    ).chapters.single;
    expect(own.lines, 2);
    expect(own.text, contains(emptied));
    final foreign = imported('$emptied\n$line');
    expect(foreign.lines, 1, reason: 'a course has only lines to train');
  });

  test('text with no moves in it is nothing to import', () {
    expect(readImport('', created: created), isA<NothingToImport>());
    expect(readImport('hello', created: created), isA<NothingToImport>());
    expect(
      readImport('[Event "x"]\n[Result "*"]\n\n*\n', created: created),
      isA<NothingToImport>(),
    );
  });

  test('a game nothing can read is kept as its bytes beside the lines', () {
    final read = imported('''
[Event "x"]
[FEN "not a position"]

1. e4 *

[Event "y"]

1. d4 d5 *
''');
    final chapter = chapterOf(read.chapters.single);
    expect(chapter.lines, hasLength(2));
    expect(chapter.unreadableGames, 1);
    expect(chapter.lines[0].text, contains('[FEN "not a position"]'));
  });

  test('a game not read whole is kept as its bytes, variations and all', () {
    const hurt =
        '[Event "Hurt"]\n[Result "*"]\n\n'
        '1. e4 e5 (1... c5 2. Nf3) 2. Nf3 Qq9 Nc6 *';
    final read = imported('$hurt\n\n[Event "y"]\n\n1. d4 d5 *\n');
    final chapter = chapterOf(read.chapters.single);
    expect(chapter.lines, hasLength(2));
    expect(chapter.lines[0].text, hurt);
    expect(chapter.protectedGames, 1);
    expect(read.lines, 2);
  });

  test('a game none of whose moves could be played is kept too', () {
    const longhand = '[Event "Longhand"]\n[Result "*"]\n\n1. e2-e4 e7-e5 *';
    final read = imported('$longhand\n\n[Event "y"]\n\n1. d4 d5 *\n');
    final chapter = chapterOf(read.chapters.single);
    expect(chapter.lines.map((line) => line.text), [
      longhand,
      '[Event "y"]\n\n1. d4 d5 *',
    ]);
  });

  test('every written chapter reads back as itself', () {
    for (final name in [
      'chessable_course.pgn',
      'lichess_study.pgn',
      'dialects.pgn',
    ]) {
      final read = readImport(fixture(name), created: created);
      if (read is! ImportedChapters) continue;
      for (final chapter in read.chapters) {
        final parsed = chapterOf(chapter);
        expect(
          writeChapter(parsed),
          chapter.text,
          reason: '$name: ${chapter.title}',
        );
        expect(
          parsed.lines.length,
          chapter.lines,
          reason: '$name: ${chapter.title}',
        );
      }
    }
  });

  test('a course is one file: each line names its chapter and its id', () {
    for (final name in ['chessable_course.pgn', 'lichess_study.pgn']) {
      final read = imported(fixture(name));
      final text = courseText(read, created: created);
      final file = parseChapter(name: 'Course', text: text);
      expect(file.lines, hasLength(read.lines), reason: name);
      expect(
        chapterSections(file.lines),
        read.chapters.length == 1
            ? [null]
            : [for (final c in read.chapters) c.title.trim()],
        reason: name,
      );
      expect(sectionsInText(text), chapterSections(file.lines), reason: name);
      if (read.chapters.length > 1) {
        expect(file.lines.every((l) => l.lineId != null), isTrue);
        expect(file.side, read.side ?? Side.white);
      }
      // Each chapter of the file holds the lines its own file would have.
      for (final chapter in read.chapters) {
        final view = sectionView(
          file,
          read.chapters.length == 1 ? null : chapter.title.trim(),
        );
        expect(view.chapter.lines, hasLength(chapter.lines), reason: name);
      }
    }
  });

  test('a course pins distinct ids where two chapters share an id header', () {
    final read = imported('''
[Event "A"]
[ChapterName "A"]
[LineID "line_dup"]
[Result "*"]

1. e4 c5 2. Nf3 d6 *

[Event "B"]
[ChapterName "B"]
[LineID "line_dup"]
[Result "*"]

1. e4 c5 2. Nf3 Nc6 *
''');
    final text = courseText(read, created: created);
    final file = parseChapter(name: 'Course', text: text);
    final headers = [for (final line in file.lines) line.lineId];
    expect(headers.toSet(), hasLength(2));
    expect(trainedIdsOf(file), headers);
    // Taking chapter A out leaves B trained under the id it had.
    final without = withLines(file, [file.lines[1]]);
    expect(trainedIdsOf(without).single, headers[1]);
  });

  test('lines with the same moves and different names are all kept', () {
    // The name has a quote in it, or is in the header the course does not
    // title its lines in.
    for (final (white, black) in const [
      (r'?', r'The \"Fried\" Liver'),
      ('Second idea', '?'),
    ]) {
      final read = imported(
        '[Event "?"]\n[White "?"]\n[Black "?"]\n\n1. e4 *\n\n'
        '[Event "?"]\n[White "?"]\n[Black "The \\"Main\\" line"]\n\n1. e4 *\n\n'
        '[Event "?"]\n[White "$white"]\n[Black "$black"]\n\n1. e4 *\n',
      );
      expect(read.lines, 3, reason: '$white / $black');
    }
  });

  test('a line that differs only in the arrows on a line of their own is '
      'kept', () {
    final read = imported(
      '[Event "?"]\n\n1. e4 {\n[%cal Ge2e4]\n} *\n\n'
      '[Event "?"]\n\n1. e4 {\n[%cal Rd2d4]\n} *\n',
    );
    expect(read.lines, 2);
  });

  test('a chapter this app wrote comes back as that chapter', () {
    final text =
        newChapterText(
          name: 'Exchange',
          side: Side.black,
          created: created,
          rootMoves: const ['d4', 'd5'],
        ).replaceFirst('// Color', '// Draft\n// Color') +
        [
          for (final (name, moves) in const [
            ('Line', '1. d4 d5 2. c4 (2. Nf3) e6'),
            ('Line', '1. d4 d5 2. e3'),
            ('Other', '1. d4 d5 2. Bf4'),
          ])
            '[Event "$name"]\n[Result "*"]\n\n$moves *\n',
        ].join('\n');
    final read = imported(text);
    expect(read.chapters.map((c) => (c.title, c.lines)), [('Exchange', 4)]);
    final chapter = chapterOf(read.chapters.single);
    expect(chapter.side, Side.black);
    expect(readHeading(chapter.preamble), readHeading(text));
    expect(readHeading(text).draft, isTrue);
  });

  test('a line imported before and bracketed since names every branch', () {
    final read = imported(
      '[Event "x"]\n[BranchPlies "1"]\n\n1. e4 c5 2. Nf3 d6 (2... e6) *',
    );
    final lines = chapterOf(read.chapters.single).lines;
    expect(
      [
        for (final line in lines)
          [
            for (final tag in line.tags.whereType<PgnTag>())
              if (tag.key == branchPliesHeader) tag.value,
          ],
      ],
      [
        ['1'],
        ['1 3'],
      ],
    );
  });

  test('a result nobody filled in is not a finished game', () {
    final read = imported('[Event "x"]\n[Result "?"]\n\n1. e4 e5 (1... c5) *');
    expect(read.lines, 2);
  });

  group('games with no Event tag', () {
    List<String> movesOf(String text) => [
      for (final line in chapterOf(imported(text).chapters.single).lines)
        line.tree!.mainLine.map((node) => node.san).join(' '),
    ];

    test('moves pasted on their own are a line', () {
      expect(movesOf('1. e4 e5 (1... c5)'), ['e4 e5', 'e4 c5']);
    });

    test('each game under tags of its own is a game', () {
      expect(
        movesOf(
          '[White "A"]\n[Black "B"]\n\n1. e4 e5 *\n\n'
          '[Event "x"]\n[White "C"]\n\n1. c4 *\n\n'
          '[White "D"]\n\n[FEN "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"]\n\n1. e3 *\n',
        ),
        ['e4 e5', 'c4', 'e3'],
      );
    });

    test('words that mention moves are not', () {
      expect(
        readImport('I like e4 and then d5', created: created),
        isA<NothingToImport>(),
      );
    });
  });

  // inferredRepertoireSide
  test('the side that branches is the opponent', () {
    final whiteBook = [
      for (final reply in ['e5', 'c5', 'e6', 'c6', 'd5', 'd6', 'Nf6', 'g6'])
        line('1. e4 $reply 2. Nf3'),
    ];
    expect(inferredRepertoireSide(whiteBook), Side.white);
    final blackBook = [
      for (final first in ['e4', 'd4', 'c4', 'Nf3', 'g3', 'b3', 'f4', 'Nc3'])
        line('1. $first c5'),
    ];
    expect(inferredRepertoireSide(blackBook), Side.black);
  });

  group('the side read off the shape, at its edges', () {
    // Every line ends on Black's move, so the last-move rule says Black; a
    // result of White shows the branching rule decided.
    List<GameTree> lines(List<String> moves) => [
      for (final m in moves) line(m),
    ];

    test('eight lines are enough to read the branching', () {
      expect(
        inferredRepertoireSide(
          lines([
            '1. e4 c5 2. Nf3 d6',
            '1. e4 c5 2. Nf3 Nc6',
            '1. e4 e5 2. Nf3 Nc6',
            '1. e4 e5 2. Nf3 Nf6',
            '1. e4 e6 2. d4 d5',
            '1. e4 e6 2. d4 c5',
            '1. e4 c6 2. d4 d5',
            '1. e4 c6 2. d4 d5',
          ]),
        ),
        Side.white,
        reason: 'four places where Black branches, none where White does',
      );
    });

    test('three of the opponent\'s branchings to one of ours still read', () {
      expect(
        inferredRepertoireSide(
          lines([
            '1. e4 c5 2. Nf3 d6',
            '1. e4 c5 2. c3 d5',
            '1. e4 e5 2. Nf3 Nc6',
            '1. e4 e5 2. Nf3 Nf6',
            '1. e4 e6 2. d4 d5',
            '1. e4 e6 2. d4 c5',
            '1. e4 e6 2. d4 d5',
            '1. e4 e5 2. Nf3 Nc6',
          ]),
        ),
        Side.white,
      );
    });

    test('lines ending three in five on one side say nothing', () {
      expect(
        inferredRepertoireSide(
          lines(['1. e4 e5', '1. d4 d5', '1. c4 c5', '1. Nf3', '1. g3']),
        ),
        isNull,
      );
    });
  });

  test(
    'a sideline from a position with Black to move is named by its number',
    () {
      const afterE4 =
          'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1';
      final read = imported('''
[Event "Open"]
[SetUp "1"]
[FEN "$afterE4"]
[Result "*"]

1... e5 (1... c5 2. Nf3) 2. Nf3 *
''');
      final chapter = chapterOf(read.chapters.single);
      expect(chapter.lines[1].text, contains('[Event "Open — 1...c5"]'));
    },
  );

  test('too few lines to branch are read by the move they end on', () {
    final endsOnWhite = [
      for (final reply in ['e5', 'c5', 'e6', 'c6']) line('1. e4 $reply 2. Nf3'),
    ];
    expect(inferredRepertoireSide(endsOnWhite), Side.white);
  });

  test('a handful of lines, or a thin margin, says nothing', () {
    expect(
      inferredRepertoireSide([line('1. e4 e5'), line('1. d4 d5')]),
      isNull,
    );
    final mixed = [
      line('1. e4 e5'),
      line('1. e4 c5 2. Nf3'),
      line('1. d4 d5'),
      line('1. d4 Nf6 2. c4'),
    ];
    expect(inferredRepertoireSide(mixed), isNull);
  });
}
