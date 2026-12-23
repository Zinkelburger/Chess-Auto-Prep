import 'package:chess_auto_prep/chess/pgn/chapter.dart';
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
    expect(mistakes.counts.glyphs, 'clean');
  });

  test('a game no review has marked says nothing', () {
    final chapter = parseChapter(name: 'open', text: blunderedGame);
    expect(mistakesOf(chapter.lines.single, Side.black), isNull);
  });
}
