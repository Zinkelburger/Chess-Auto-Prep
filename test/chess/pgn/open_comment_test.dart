/// A file whose last game ends inside a comment nobody closed: a game written
/// after it would be read as more of the comment, so no edit writes one there.
library;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/branch_edits.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edit.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_edits.dart';
import 'package:chess_auto_prep/chess/pgn/chapter_sections.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/games_written.dart';
import 'package:chess_auto_prep/chess/pgn/line_moves.dart';
import 'package:chess_auto_prep/chess/pgn/repertoire_import.dart';
import 'package:chess_auto_prep/chess/pgn/study.dart';
import 'package:chess_auto_prep/chess/pgn/study_edits.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

const _open =
    '[Event "A"]\n\n1. e4 e5 *\n\n[Event "B"]\n\n1. d4 d5 {left open *\n';

Chapter _file(String text, {int? game}) =>
    parseChapter(name: 'File', text: text, game: game);

void main() {
  test('a move that would be a new line is refused, one that goes into a '
      'line is not', () {
    final chapter = _file(_open);
    expect(
      addMove(chapter, at: const NodePath.root(), uci: 'c2c4'),
      isA<MoveRefused>().having((r) => r.reason, 'reason', openCommentReason),
    );
    final after = addMove(
      chapter,
      at: const NodePath.root().mainChild.mainChild,
      uci: 'g1f3',
    );
    expect(after, isA<MoveAdded>());
  });

  test('lines dropped on it are refused, and so is a move that would put '
      'its game first', () {
    final chapter = _file(_open);
    final line = _file('[Event "C"]\n\n1. c4 *\n').lines.single;
    expect(linesAddedTo(chapter, lines: [line]), isA<ChapterEditRefused>());
    expect(
      variationPromoted(chapter, at: const NodePath.root().child(1)),
      isA<ChapterEditRefused>(),
    );
  });

  test('a course chapter above it takes no new line', () {
    final file = _file(
      '[Event "A"]\n[ChapterName "One"]\n\n1. e4 *\n\n'
      '[Event "B"]\n[ChapterName "Two"]\n\n1. d4 {left open\n',
    );
    final view = sectionView(file, 'One');
    final added = addMove(view.chapter, at: const NodePath.root(), uci: 'c2c4');
    added as MoveAdded;
    expect(
      spliced(
        view,
        added.chapter,
        GamesArranged.of(added.written, before: view.chapter.lines.length),
      ),
      isNull,
    );
  });

  test('a study takes no chapter after it and keeps it last', () {
    final study = _file(_open, game: 0);
    expect(
      addChapters(
        study,
        study: 'S',
        drafts: const [
          ChapterDraft(
            name: 'C',
            orientation: Side.white,
            moves: GameTree(rootFen: Fen.initial),
          ),
        ],
      ),
      isA<ChapterEditRefused>(),
    );
    expect(moveChapter(study, index: 1, by: -1), isA<ChapterEditRefused>());
    expect(deleteChapter(study, index: 0), isA<ChapterEdited>());
  });

  test('an import closes it, so the chapters after it are not lost', () {
    final read =
        readImport(
              '[Event "x"]\n[ChapterName "One"]\n\n1. e4 *\n\n'
              '[Event "x"]\n[ChapterName "Two"]\n\n1. d4 *\n\n'
              '[Event "x"]\n[ChapterName "One"]\n\n1. c4 {left open\n',
              created: DateTime(2026),
            )
            as ImportedChapters;
    final file = _file(courseText(read, created: DateTime(2026)));
    expect(file.lines.map(sectionOf), ['One', 'One', 'Two']);
    expect(file.lines[1].tree!.mainLine.single.comment, 'left open');
  });
}
