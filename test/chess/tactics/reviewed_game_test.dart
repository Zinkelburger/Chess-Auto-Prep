import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_line.dart';
import 'package:chess_auto_prep/chess/pgn/game_review.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/chess/tactics/reviewed_game.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/reviewed_game.dart';

void main() {
  test(
    'a marked move is a puzzle whose answer is the line the review wrote, read '
    'back from the file',
    () {
      final saved = parseChapter(name: 'open', text: reviewedGame());
      final mistakes = mistakesOf(saved.lines.single, Side.black)!;
      final puzzle = mistakes.puzzles.single;
      expect(puzzle.played, 'Nf6');
      expect(puzzle.kind, MistakeKind.blunder);
      expect(puzzle.answer, ['g6']);
      expect(puzzle.engineLine, ['g6', 'Qf3', 'Nf6']);
      expect(puzzle.fen.whiteToMove, isFalse);
      expect(puzzle.note, 'Nf6 +0.0 → #-1, g6 +0.0');
      expect(puzzle.game.black, 'Vexler, Ada');
      expect(mistakes.counts.blunders, 1);
      expect(mistakes.id, isNotEmpty);
    },
  );

  test('the other side made no mistake', () {
    final line = reviewedChapter().lines.single;
    final mistakes = mistakesOf(line, Side.white)!;
    expect(mistakes.puzzles, isEmpty);
    expect(mistakes.counts.worst, 'clean');
  });

  test('a game no review has marked says nothing', () {
    final chapter = parseChapter(name: 'open', text: blunderedGame);
    expect(mistakesOf(chapter.lines.single, Side.black), isNull);
  });

  /// [moves] from [fen], reviewed with [values], and read back from the file.
  ChapterLine reviewed(String moves, List<ReviewValue> values, {String? fen}) {
    final edit = annotateGame(
      parseChapter(
        name: 'game',
        text:
            '[Event "Harbour Open"]\n[Result "*"]\n'
            '${fen == null ? '' : '[FEN "$fen"]\n[SetUp "1"]\n'}\n$moves *\n',
      ),
      values,
    );
    final written = writeChapter((edit as ChapterEdited).chapter);
    return parseChapter(name: 'game', text: written).lines.single;
  }

  test('a missed mate the review marks is a puzzle, however much is left', () {
    final line = reviewed('1. Kf1 h6', const [
      ReviewValue(10000, '#1', ['d1d8']),
      ReviewValue(900, '+9.00', ['h7h6']),
      ReviewValue(900, '+9.00', ['a1a7']),
    ], fen: '6k1/5ppp/8/8/8/8/5PPP/Q2R2K1 w - - 0 1');
    expect(writtenReviewMark(line.tree!.children.first), ReviewMark.mistake);
    final mistakes = mistakesOf(line, Side.white)!;
    expect(mistakes.counts.worst, '1 mistake');
    expect(mistakes.puzzles.single.kind, MistakeKind.mistake);
    expect(mistakes.puzzles.single.answer, ['Rd8#']);
  });

  test('a move the review left alone as the engine\'s own is not counted', () {
    final line = reviewed('1. e4 e5', const [
      ReviewValue(30, '+0.30', ['e2e4', 'e7e5']),
      ReviewValue(-40, '-0.40', ['e7e5']),
      ReviewValue(-40, '-0.40', ['g1f3']),
    ]);
    expect(mistakesOf(line, Side.white)!.counts.worst, 'clean');
  });

  test('a mistake under the user\'s own glyph is still one', () {
    final line = reviewed('1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 \$1 4. Qxf7#', const [
      ReviewValue(20, '+0.20', []),
      ReviewValue(20, '+0.20', []),
      ReviewValue(20, '+0.20', []),
      ReviewValue(0, '0.00', []),
      ReviewValue(0, '0.00', []),
      ReviewValue(0, '0.00', ['g7g6', 'h5f3', 'g8f6']),
      ReviewValue(10000, '#1', ['h5f7']),
    ]);
    final mistakes = mistakesOf(line, Side.black)!;
    expect(mistakes.counts.worst, '1 blunder');
    expect(mistakes.puzzles.single.answer, ['g6']);
  });
}
