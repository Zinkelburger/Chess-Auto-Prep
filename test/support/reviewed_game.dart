import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/game_review.dart';

/// A game Black loses to a blunder on move 3, as a file without a review.
const blunderedGame = '''
[Event "Harbour Open"]
[White "Dimov, Hana"]
[Black "Vexler, Ada"]
[Date "2026.12.20"]
[Round "3"]
[Result "1-0"]

1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0
''';

/// [blunderedGame] with what the review writes into it: Black's third move
/// marked, and the better line beside it.
String reviewedGame() => writeChapter(reviewedChapter());

Chapter reviewedChapter() {
  final edit = annotateGame(
    parseChapter(name: 'open', text: blunderedGame),
    const [
      ReviewValue(20, '+0.20', []),
      ReviewValue(20, '+0.20', []),
      ReviewValue(20, '+0.20', []),
      ReviewValue(0, '0.00', []),
      ReviewValue(0, '0.00', []),
      ReviewValue(0, '0.00', ['g7g6', 'h5f3', 'g8f6']),
      ReviewValue(10000, '#1', ['h5f7']),
    ],
  );
  return (edit as ChapterEdited).chapter;
}
