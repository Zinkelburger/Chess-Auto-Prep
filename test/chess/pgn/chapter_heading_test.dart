import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fixtures.dart';

void main() {
  test('reads the root moves and the draft mark off the heading', () {
    final heading = readHeading(
      '// King\'s Gambit\n// Color: White\n// Draft\n// Root: 1. e4 e5 2. f4\n\n'
      '[Event "x"]\n\n1. e4 *\n// Root: 1. d4\n',
    );
    expect(heading.rootMoves, ['e4', 'e5', 'f4']);
    expect(heading.draft, isTrue);
    expect(heading.rootText, '1.e4 e5 2.f4');
    expect(
      heading.rootFen,
      const Fen('rnbqkbnr/pppp1ppp/8/4p3/4PP2/8/PPPP2PP/RNBQKBNR b KQkq - 0 2'),
    );
  });

  test('the very first line of the text is read too', () {
    expect(readHeading('// Draft\n').draft, isTrue);
    expect(readHeading('// Root: 1. e4\n').rootMoves, ['e4']);
  });

  test('a heading with no root starts at the start and is not a draft', () {
    final heading = readHeading(emptyChapter);
    expect(heading.startsAtTheStart, isTrue);
    expect(heading.draft, isFalse);
    expect(heading.rootFen, Fen.initial);
    expect(heading, ChapterHeading.none);
  });

  test('a root that cannot be played from the start reads as no root', () {
    expect(readHeading('// Root: 1. e5 e4\n').rootMoves, isEmpty);
    expect(readHeading('// Root:\n').rootMoves, isEmpty);
  });

  test('a root holding a word that is no move reads as no root, without '
      'throwing', () {
    expect(readHeading('// Root: 1. e4 !?\n').rootMoves, isEmpty);
    expect(readHeading('// Root: 1. d4 - x\n').rootMoves, isEmpty);
    expect(readHeading('// Root: 1. d4 d5 2. c4 - QGD\n').rootMoves, isEmpty);
    expect(readHeading('// Root: 1. e4 N\n').rootFen, Fen.initial);
  });

  test('the fixture chapter’s root line reads back as its moves', () {
    expect(readHeading(whiteChapter).rootMoves, ['d4', 'd5', 'c4']);
  });

  test('a new chapter for a position writes the `// Root:` line existing '
      'chapters carry, and reads it back', () {
    final text = newChapterText(
      name: 'Gambit',
      side: Side.white,
      created: DateTime(2026, 9, 21, 10),
      rootMoves: const ['e4', 'e5', 'f4'],
    );
    expect(
      text,
      '// Gambit\n// Color: White\n// Root: 1. e4 e5 2. f4\n'
      '// Created on 2026-09-21 10:00:00\n\n',
    );
    expect(readHeading(text).rootMoves, ['e4', 'e5', 'f4']);
    expect(rootLine(const ['e4', 'c5']), '// Root: 1. e4 c5\n');
    expect(rootLine(const []), '');
  });

  test('an empty chapter with a root starts its board there', () {
    final chapter = parseChapter(
      name: 'Gambit',
      text: '// Gambit\n// Color: White\n// Root: 1. e4 e5 2. f4\n\n',
    );
    expect(chapter.tree.isEmpty, isTrue);
    expect(chapter.tree.rootFen, readHeading(chapter.preamble).rootFen);
  });

  test('a chapter with games starts where its games start', () {
    final chapter = parseChapter(name: 'W', text: whiteChapter);
    expect(chapter.tree.rootFen, Fen.initial);
  });

  group('moves as they are typed', () {
    test('are read with or without their numbers', () {
      for (final typed in [
        '1. e4 e5 2. Nf3',
        '1.e4 e5 2.Nf3',
        'e4 e5 Nf3',
        ' 1.e4  1...e5\n2.Nf3 ',
      ]) {
        expect(readMoves(typed).sans, ['e4', 'e5', 'Nf3']);
        expect(readMoves(typed).stuckAt, isNull);
      }
      expect(readMoves('').sans, isEmpty);
    });

    test('castle with noughts too', () {
      expect(readMoves('1.e4 e5 2.Nf3 Nc6 3.Bb5 Nf6 4.0-0').sans.last, 'O-O');
    });

    test('stop at the first that cannot be played', () {
      final read = readMoves('1. e4 e5 2. Nf6 Nc6');
      expect(read.sans, ['e4', 'e5']);
      expect(read.stuckAt, 'Nf6');
    });
  });

  group('the root line of a heading', () {
    const heading = '// Main\n// Color: Black\n// Created on today\n\n';

    test('goes under the side, is rewritten in place and taken out', () {
      final rooted = preambleWithRoot(heading, ['e4', 'e5']);
      expect(
        rooted,
        '// Main\n// Color: Black\n// Root: 1. e4 e5\n// Created on today\n\n',
      );
      expect(
        preambleWithRoot(rooted, ['d4']),
        rooted.replaceFirst('1. e4 e5', '1. d4'),
      );
      expect(preambleWithRoot(rooted, const []), heading);
    });

    test('keeps the line ends of the file', () {
      final windows = heading.replaceAll('\n', '\r\n');
      expect(
        preambleWithRoot(windows, ['e4']),
        contains('// Color: Black\r\n// Root: 1. e4\r\n// Created'),
      );
    });
  });

  test('the moves to where a chapter’s games start are those of its root line '
      'up to there', () {
    const heading = ChapterHeading(rootMoves: ['e4', 'e5', 'Nf3']);
    expect(movesToRoot(heading, Fen.initial), isEmpty);
    expect(movesToRoot(heading, heading.rootFen), ['e4', 'e5', 'Nf3']);
    expect(
      movesToRoot(heading, const ChapterHeading(rootMoves: ['e4']).rootFen),
      ['e4'],
    );
    expect(
      movesToRoot(heading, const ChapterHeading(rootMoves: ['d4']).rootFen),
      isNull,
    );
  });
}
