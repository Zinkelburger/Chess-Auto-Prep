import 'package:chess_auto_prep/chess/generation/draft_chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final created = DateTime(2026, 9, 28, 12, 30);

  test('every draft heading says it is a draft, whose side and where it '
      'starts', () {
    final heading = draftHeading(
      name: 'Main (draft)',
      side: Side.black,
      rootMoves: const ['e4', 'e5'],
      created: created,
    );
    expect(heading, startsWith('// Main (draft)\n// Draft\n// Color: Black\n'));
    final read = readHeading(heading);
    expect(read.draft, isTrue);
    expect(read.rootMoves, ['e4', 'e5']);
  });

  test('the family two or more lines and over half of the named share is '
      'taken off their names', () {
    expect(sharedFamily(['A: x', 'A: y', null]), 'A');
    expect(sharedFamily(['A: x', 'B: y']), isNull, reason: 'one each');
    expect(
      sharedFamily(['A: x', 'A: y', 'B: z', 'B: w']),
      isNull,
      reason: 'half is not more than half',
    );
    expect(sharedFamily(['A: x', 'A: y', 'B: z']), 'A');
    expect(
      sharedFamily([': x', ': y']),
      isNull,
      reason: 'a name that starts with its colon has no family',
    );
  });

  group('a line added as one edit', () {
    Future<Chapter> chapterOf(String moves) => readChapter(
      name: 'Main (draft)',
      text:
          '${draftHeading(name: 'Main (draft)', side: Side.white, rootMoves: const [], created: created)}'
          '${moves.isEmpty ? '' : '[Event "Line"]\n[Result "*"]\n\n$moves *\n'}',
    );

    test('goes into an empty draft whole', () async {
      final empty = await chapterOf('');
      final edit = lineAdded(empty, ['e4', 'f6', 'd4']) as ChapterEdited;
      expect(pathOfSans(edit.chapter.tree, ['e4', 'f6', 'd4']), isNotNull);
      expect(edit.chapter.lines, hasLength(1));
      expect(readHeading(edit.chapter.preamble).draft, isTrue);
    });

    test('follows what the chapter holds and writes only the rest', () async {
      final holding = await chapterOf('1. e4 e5');
      final edit = lineAdded(holding, ['e4', 'f6', 'd4']) as ChapterEdited;
      expect(pathOfSans(edit.chapter.tree, ['e4', 'e5']), isNotNull);
      expect(pathOfSans(edit.chapter.tree, ['e4', 'f6', 'd4']), isNotNull);
      expect(
        lineAdded(edit.chapter, ['e4', 'f6', 'd4']),
        isA<ChapterUnchanged>(),
      );
    });

    test('a move that is not legal changes nothing', () async {
      final empty = await chapterOf('');
      expect(lineAdded(empty, ['e4', 'Ke3']), isA<ChapterEditRefused>());
    });

    test('several are one edit; what is held already is not counted and what '
        'cannot be played is left out', () async {
      final holding = await chapterOf('1. e4 e5');
      final (:edit, :added) = linesAdded(holding, const [
        ['e4', 'e5'],
        ['e4', 'f6', 'd4'],
        ['e4', 'Ke3'],
        ['d4', 'd5'],
      ], seed: 'one');
      final tree = (edit as ChapterEdited).chapter.tree;
      expect(added, 2);
      for (final line in const [
        ['e4', 'e5'],
        ['e4', 'f6', 'd4'],
        ['d4', 'd5'],
      ]) {
        expect(pathOfSans(tree, line), isNotNull, reason: '$line');
      }
      expect(
        linesAdded(holding, const [
          ['e4', 'Ke3'],
        ], seed: 'two').edit,
        isA<ChapterEditRefused>(),
      );
      expect(
        linesAdded(holding, const [
          ['e4', 'e5'],
        ], seed: 'three').edit,
        isA<ChapterUnchanged>(),
      );
    });
  });
}
