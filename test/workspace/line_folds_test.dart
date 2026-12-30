import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/features/study/study_chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/reading/line_folds.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/session_fixture.dart';

/// A file may write one move twice as two variations.
const _twins = '1. e4 (1. d4 d5) (1. d4 Nf6) (1. c4 e5 (1... c5 2. Nc3)) e5 *';

void main() {
  Object document = 'one';
  var tree = readGame(_twins).tree!;
  var cursor = const NodePath.root();
  LineFolds folds() {
    document = 'one';
    tree = readGame(_twins).tree!;
    cursor = const NodePath.root();
    final folds = LineFolds(
      () => (file: document, game: null, games: const [], arrangement: 0),
      () => tree,
      () => cursor,
    );
    addTearDown(folds.dispose);
    return folds;
  }

  test('each line folds alone, a move written twice too', () {
    final lines = folds()..turn(NodePath.of([2]));
    expect(
      [
        for (final line in [1, 2, 3]) lines.isFolded(NodePath.of([line])),
      ],
      [false, true, false],
    );
    lines.turn(NodePath.of([2]));
    expect(lines.isFolded(NodePath.of([2])), isFalse);
  });

  test('the way to a move opens, and no other line', () {
    final lines = folds()..turnAll(folded: true);
    expect(lines.allFolded, isTrue);
    lines.openTo(NodePath.of([3, 1, 0]));
    expect(lines.isFolded(NodePath.of([3])), isFalse);
    expect(lines.isFolded(NodePath.of([3, 1])), isFalse);
    expect(lines.isFolded(NodePath.of([1])), isTrue);
    expect(lines.allFolded, isFalse);

    var told = 0;
    lines
      ..addListener(() => told++)
      ..openTo(NodePath.of([3, 1]));
    expect(told, 0, reason: 'nothing was folded');
  });

  test('what is folded in one document is kept for it', () {
    final lines = folds()..turn(NodePath.of([1]));
    document = 'two';
    expect(lines.isFolded(NodePath.of([1])), isFalse);
    document = 'one';
    expect(lines.isFolded(NodePath.of([1])), isTrue);
  });

  test('a document too long to read through starts folded, open to where '
      'the cursor is; an annotated game starts open', () {
    String game(int words) {
      final note = List.filled(words, 'words').join(' ');
      return '1. e4 (1. d4 {$note} d5 (1... Nf6)) (1. c4) e5 *';
    }

    expect(longSideLines(readGame(game(1000)).tree!), isFalse);
    expect(longSideLines(readGame(game(4000)).tree!), isTrue);
    expect(
      longSideLines(readGame('1. e4 {${'word ' * 9000}} (1. d4) e5 *').tree!),
      isFalse,
      reason: "the main line's own notes bury nothing",
    );

    final lines = folds();
    tree = readGame(game(4000)).tree!;
    cursor = NodePath.of([1, 1]);
    expect(lines.isFolded(NodePath.of([1])), isFalse);
    expect(lines.isFolded(NodePath.of([1, 1])), isFalse);
    expect(lines.isFolded(NodePath.of([2])), isTrue);
  });

  test('lines start open three deep, and one opened shows all under it', () {
    final lines = folds();
    tree = readGame(
      '1. e4 (1. d4 d5 (1... Nf6 2. c4 (2. Nf3 g6 (2... e6 3. c4 (3. g3)))))'
      ' e5 *',
    ).tree!;
    final third = NodePath.of([1, 1, 1]);
    final fourth = NodePath.of([1, 1, 1, 1]);
    expect(tree.nodeAt(fourth)!.san, 'e6');
    expect(lines.isFolded(third), isFalse);
    expect(lines.isFolded(fourth), isTrue);
    lines.turn(fourth);
    expect(lines.isFolded(fourth), isFalse);
    expect(lines.isFolded(NodePath.of([1, 1, 1, 1, 1])), isFalse);
    lines
      ..turnAll(folded: true)
      ..turnAll(folded: false);
    expect(lines.isFolded(fourth), isFalse, reason: 'every line is open');
  });

  group('the chapters of a study', () {
    String chapter(String name) =>
        '[Event "Study: $name"]\n[ChapterName "$name"]\n[Result "*"]\n\n'
        '1. e4 (1. d4 d5) e5 *\n';
    final line = NodePath.of([1]);

    /// The study on its second chapter, `B`, with its side line folded.
    Future<SessionFixture> open() async {
      final fixture = await openSession(
        [for (final name in 'ABC'.split('')) chapter(name)].join('\n'),
      );
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 1);
      fixture.session.cursor.folds.turn(line);
      return fixture;
    }

    /// Which chapters, by the place each is at now, have the line folded.
    List<int> foldedIn(SessionFixture fixture) {
      final session = fixture.session;
      return [
        for (var at = 0; at < session.chapter!.lines.length; at++)
          if ((session..showGame(at)).cursor.folds.isFolded(line)) at,
      ];
    }

    test('keep their folds as they are moved, and moved back', () async {
      final fixture = await open();
      expect(moveStudyChapter(fixture.session, index: 1, by: -1), isNull);
      expect(foldedIn(fixture), [0]);
      await fixture.saver.flush();
      expect(await fixture.session.undo(), isA<Restored>());
      expect(fixture.session.chapter!.lines[1].text, contains('"B"'));
      expect(foldedIn(fixture), [1]);
      expect(moveStudyChapter(fixture.session, index: 2, by: -2), isNull);
      expect(foldedIn(fixture), [2]);
    });

    test('keep them as one before them is deleted; the folds of a deleted '
        'one go to no other', () async {
      final fixture = await open();
      deleteStudyChapter(fixture.session, index: 0);
      expect(foldedIn(fixture), [0]);
      fixture.session.showGame(0);
      deleteStudyChapter(fixture.session, index: 0);
      expect(foldedIn(fixture), isEmpty);
    });

    test(
      'keep them through a new name, an edit, and a new file name',
      () async {
        final fixture = await open();
        final session = fixture.session;
        expect(renameStudyChapter(session, index: 1, name: 'New'), isNull);
        expect(session.setComment(NodePath.of([0]), 'Best by test'), isTrue);
        expect(moveStudyChapter(session, index: 1, by: 1), isNull);
        expect(session.chapter!.lines[2].text, contains('"New"'));
        session.relocated(chapterRef('KID', 'Other'));
        expect(foldedIn(fixture), [2]);
      },
    );
  });

  test('a course pasted into an empty analysis tab starts folded, however '
      'long the tab was up', () async {
    final fixture = await openSession('1. e4 *');
    addTearDown(fixture.dispose);
    final session = fixture.session;
    await session.showAnalysisBoard();
    expect(session.cursor.folds.allFolded, isFalse);
    final page = session.analysisPage;
    final course = pastedBoard(
      '1. e4 (1. d4 {${'words ' * 4000}} d5) (1. c4) e5 *',
      side: Side.white,
    );
    await session.showAnalysisBoard((course as PastedBoard).chapter);
    expect(session.analysisPage, page);
    expect(session.cursor.folds.isFolded(NodePath.of([1])), isTrue);
  });
}
