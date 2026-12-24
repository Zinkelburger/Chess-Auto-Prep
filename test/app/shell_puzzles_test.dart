import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/my_games/my_games.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_list.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_pane.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/document/study_choice.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/my_games_parts.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_input.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart' show studiesRoot;
import '../support/tactics_fixture.dart';
import '../support/window_fixture.dart';

/// The rows of the column, below the search.
final _list = find
    .descendant(
      of: find.byType(PuzzleList),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

/// The puzzles of My games in the window: the list in the left column, the puzzle on the
/// shared board, the Puzzle tab on the reading card.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Future<void> toTactics(WidgetTester tester) async {
    await w.pumpShell(tester);
    await tester.tap(find.text('Repertoires').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('My games'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puzzles'));
    await tester.pumpAndSettle();
  }

  ScriptedEngine withEngine() {
    final engine = ScriptedEngine();
    w.dispose();
    w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async =>
          Started(engine),
    );
    return engine;
  }

  testWidgets('Play uses the searched puzzles and zero results disable it', (
    tester,
  ) async {
    await toTactics(tester);
    final search = find.descendant(
      of: find.byTooltip('Search'),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, 'no such opponent');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Play 0 puzzles'),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(search, 'Rival');
    await tester.pumpAndSettle();
    final expected = w.tactics.queue.map((p) => p.fen).toList();
    expect(expected, isNotEmpty);
    expect(expected, hasLength(1));
    await tester.tap(find.text('Play 1 puzzle'));
    await tester.pumpAndSettle();
    expect(w.parts.training.puzzles.run!.queue, expected);
  });

  testWidgets('the list shows what Play plays, and the filters change it', (
    tester,
  ) async {
    await toTactics(tester);
    expect(find.text('Play 4 puzzles'), findsOneWidget);
    expect(find.text('4 of 5'), findsOneWidget);
    expect(find.text('2 blunders, 1 mistake, 1 custom'), findsOneWidget);
    expect(find.text('1... f6?'), findsOneWidget);
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inaccuracies ?!'));
    await tester.pumpAndSettle();
    expect(find.text('Play 5 puzzles'), findsOneWidget);
    expect(w.settings.value.puzzles.kinds.length, 4);
  });

  testWidgets('play brings the Puzzle tab up over a hidden answer; Space '
      'shows it', (tester) async {
    await toTactics(tester);
    await tester.tap(find.text('Play 4 puzzles'));
    await tester.pumpAndSettle();
    expect(w.session.source, tacticsRef);
    expect(find.text('Black to play · 2 moves'), findsOneWidget);
    expect(find.text('Find a better move.'), findsOneWidget);
    expect(find.text('Puzzle 1 of 4'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('Solution: e5 Nf3 Nc6'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
  });

  testWidgets('a puzzle clicked in the list comes up at once', (tester) async {
    await toTactics(tester);
    await tester.tap(find.text('4. Qe2??'));
    await tester.pumpAndSettle();
    expect(w.session.game, 0);
    final rows = [for (final puzzle in w.tactics.queue) puzzle.index];
    expect(find.text('White to play'), findsOneWidget);
    // The board's move is judged, not written into the set.
    w.trainer.play('h5f7');
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(w.session.game, rows[rows.indexOf(0) + 1], reason: 'the next row');
  });

  testWidgets('leaving My games puts the puzzle down: the board is the '
      'document\'s, and a solved puzzle brings up no next one', (tester) async {
    await toTactics(tester);
    await tester.tap(find.text('4. Qe2??'));
    await tester.pumpAndSettle();
    w.trainer.play('h5f7');
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    w.requests.switchTo(Mode.repertoires);
    await tester.pumpAndSettle();
    expect(w.trainer.up, isNull);
    expect(w.trainer.run, isNotNull, reason: 'the sitting waits');
    expect(w.session.shownTo, isNull);
    expect(w.session.source, isNot(tacticsRef), reason: 'Repertoires’ board');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(
      w.session.source,
      isNot(tacticsRef),
      reason: 'the next puzzle was not opened',
    );
    expect(w.trainer.up, isNull);
    // Back in My games the solved puzzle is as it was left, and stays.
    w.requests.toPuzzles();
    await tester.pumpAndSettle();
    expect(w.session.source, tacticsRef);
    expect(w.session.game, 0);
    expect(find.text('Correct!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(w.trainer.up!.puzzle.index, 0);
  });

  testWidgets('a run with no puzzle up stays parked when the set is opened '
      'in another mode', (tester) async {
    await toTactics(tester);
    await tester.tap(find.text('Play 4 puzzles'));
    await tester.pumpAndSettle();
    final seen = [...w.trainer.run!.seen];
    // Another document while on the puzzles takes the puzzle off the board.
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    expect(w.trainer.up, isNull);
    w.requests.switchTo(Mode.pgnViewer);
    await tester.pumpAndSettle();
    await w.requests.open(tacticsRef, game: 0);
    await tester.pumpAndSettle();
    expect(w.session.source, tacticsRef);
    expect(w.trainer.up, isNull);
    expect(w.trainer.run!.seen, seen, reason: 'no puzzle was put up');
    expect(w.session.shownTo, isNull);
  });

  testWidgets('a sitting shows the puzzle and its game only; the engine and '
      'the arrows wait for the answer, and Analyze opens the game', (
    tester,
  ) async {
    await toTactics(tester);
    expect(find.text('Puzzle'), findsOneWidget);
    expect(find.text('Game'), findsOneWidget);
    for (final builder in ['Train', 'Replies', 'Explorer', 'Moves']) {
      expect(find.text(builder), findsNothing, reason: builder);
    }
    await tester.tap(find.text('Play 4 puzzles'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn engine off'), findsNothing);
    expect(find.byTooltip('Previous puzzle (↑)'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('Turn engine off'),
      findsNothing,
      reason: 'off stays collapsed after revealing the answer',
    );
    await tester.tap(
      find.descendant(
        of: find.byType(PuzzlePane),
        matching: find.text('Analyze'),
      ),
    );
    await tester.pumpAndSettle();
    expect(w.analysis.state, isA<EngineFailed>(), reason: 'it was asked');
    expect(find.text('Solution: e5 Nf3 Nc6'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(w.trainer.up?.puzzle.index, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(w.trainer.up?.puzzle.index, 1);
    expect(w.trainer.up?.finished, isFalse);
  });

  testWidgets('clicking an engine continuation preserves the stored puzzle '
      'solution', (tester) async {
    final engine = withEngine();
    await toTactics(tester);
    await tester.scrollUntilVisible(
      find.text('Black to play'),
      40,
      scrollable: _list,
    );
    // Whole, not only its first pixels, at the list's end.
    await tester.ensureVisible(find.text('Black to play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Black to play'));
    await tester.pumpAndSettle();
    final puzzle = w.trainer.up!.puzzle;
    expect(puzzle.answer, ['d5']);
    await tester.tap(find.text('Show solution'));
    await tester.pumpAndSettle();
    w.session.cursor.toStart();
    await tester.tap(
      find.descendant(
        of: find.byType(PuzzlePane),
        matching: find.text('Analyze'),
      ),
    );
    await tester.pumpAndSettle();
    engine.current
      ..emit(line(pv: ['d7d5', 'c2c4']))
      ..end();
    await tester.pumpAndSettle();
    await tester.tap(find.text('2. c4'));
    await w.saver.flush();
    expect(w.session.cursor.currentMove!.san, 'd5');

    final stored = (w.store.documents[tacticsRef]! as Opened).text;
    final chapter = parseChapter(
      name: 'Default',
      text: stored,
      game: puzzle.index,
    );
    expect(puzzleOf(chapter.lines[puzzle.index], puzzle.index)!.answer, ['d5']);
  });

  testWidgets('a reload keeps the answer hidden, and so are the engine\'s '
      'lines', (tester) async {
    final engine = withEngine();
    await toTactics(tester);
    await tester.tap(find.text('4. Qe2??'));
    await tester.pumpAndSettle();
    await w.session.reloadFromDisk();
    await tester.pumpAndSettle();
    expect(w.session.shownTo, const NodePath.root());
    expect(w.trainer.up!.finished, isFalse);

    await w.analysis.enable();
    engine.current
      ..emit(line(pv: ['h5f7']))
      ..end();
    await tester.pumpAndSettle();
    expect(find.text('4. Qxf7#'), findsNothing);
    await w.saver.flush();
    expect(w.session.cursor.value.isRoot, isTrue);
    expect(w.trainer.up!.finished, isFalse);
    expect(w.trainer.run!.outcomes, isEmpty);
    expect(w.store.requestedSaves, isEmpty);
  });

  testWidgets('an Explorer move beyond the solution leaves the puzzle '
      'intact', (tester) async {
    await toTactics(tester);
    await tester.scrollUntilVisible(
      find.text('Black to play'),
      40,
      scrollable: _list,
    );
    // Whole, not only its first pixels, at the list's end.
    await tester.ensureVisible(find.text('Black to play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Black to play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show solution'));
    await tester.pumpAndSettle();
    await choosePanel(tester, 'Show Explorer');
    expect(w.session.cursor.currentMove!.san, 'd5');
    await tester.tap(find.byKey(const ValueKey('e2e4')));
    await w.saver.flush();
    expect(w.session.cursor.currentMove!.san, 'd5');
    expect((w.store.documents[tacticsRef]! as Opened).text, tacticsSet);
  });

  testWidgets('the Explorer tab is empty while the answer is hidden', (
    tester,
  ) async {
    await toTactics(tester);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(SubmenuButton, 'View'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SubmenuButton, 'View'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show Explorer'));
    await tester.tap(find.text('Show Explorer'));
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsOneWidget);
    await tester.tap(find.text('Play 4 puzzles'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explorer'));
    await tester.pumpAndSettle();
    expect(
      find.byType(ExplorerPane),
      findsNothing,
      reason:
          'it would tick '
          'the answer',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsOneWidget);
  });

  testWidgets('with no username the column asks for one; saving it offers '
      'Get my games and downloads nothing', (tester) async {
    await toTactics(tester);
    expect(find.text('Get games'), findsNothing);
    await tester.tap(find.text('Add accounts…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Lichess username'),
      'Me',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(w.accounts.accounts[GameSite.lichess]?.username, 'Me');
    expect(find.text('Me'), findsOneWidget);
    expect(find.text('Get games'), findsOneWidget);
    expect(w.myGames.status, isA<MyGamesIdle>());
  });

  group('a puzzle\'s game', () {
    const moves = '1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6 4. Qe2 Nd4 5. Qd1';
    final withSource = tacticsSet.replaceFirst(
      '[FlawTags "opening hasty"]',
      '[FlawTags "opening hasty"]\n[SourceMovetext "$moves"]',
    );

    testWidgets('the Game tab shows it at the puzzle\'s move, and once '
        'solved opens it there, on a board when it is saved nowhere', (
      tester,
    ) async {
      w.store.documents[tacticsRef] = Opened(
        withSource,
        scriptedRevision(withSource),
      );
      await toTactics(tester);
      await tester.tap(find.text('4. Qe2??'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Game'));
      await tester.pumpAndSettle();
      expect(find.text('Me – Rival'), findsOneWidget);
      expect(find.text('4.Qe2??'), findsOneWidget);
      final puzzle = w.trainer.up!.puzzle;
      expect(find.text('Open the game'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open the game'));
      await tester.pumpAndSettle();
      expect(w.session.isScratch, isTrue);
      expect(w.session.cursor.fen.position, puzzle.fen.position);
    });

    testWidgets('the row menu and Actions add the puzzle\'s game, not the '
        'board, to a study, named by its players', (tester) async {
      final input = ScriptedInput()
        ..study = (into: const NewStudy('Puzzles'), name: 'Me – Rival');
      w.dispose();
      w = WindowFixture(input: input);
      w.store.documents[tacticsRef] = Opened(
        withSource,
        scriptedRevision(withSource),
      );
      await toTactics(tester);
      final puzzle = w.tactics.at(0)!;
      final row = find
          .ancestor(of: find.text(puzzle.label), matching: find.byType(InkWell))
          .first;
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Puzzle actions')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add game to study…'));
      await tester.pumpAndSettle();
      final study = ChapterRef.at('$studiesRoot/Puzzles.pgn');
      final added = (w.store.documents[study]! as Opened).text;
      expect(input.chaptersAsked, ['Me – Rival']);
      expect(added, contains('4. Qe2 Nd4 5. Qd1'));

      await tester.tap(find.text(puzzle.label));
      await tester.pumpAndSettle();
      expect(w.trainer.up?.puzzle.fen, puzzle.fen);
      input.study = (into: IntoStudy(study), name: 'Me – Rival');
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add game to study…'));
      await tester.pumpAndSettle();
      expect(input.chaptersAsked, ['Me – Rival', 'Me – Rival']);
      final twice = (w.store.documents[study]! as Opened).text;
      expect('4. Qe2 Nd4 5. Qd1'.allMatches(twice), hasLength(2));
      expect(twice, isNot(contains('4. Qxf7#')));
    });

    testWidgets('a puzzle row copies its position and can be deleted', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await toTactics(tester);
      await tester.tap(find.byTooltip('Puzzle actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy FEN'));
      await tester.pumpAndSettle();
      expect(copied.single, w.tactics.queue.first.fen.value);
      final doomed = w.tactics.queue.first;
      await tester.tap(find.byTooltip('Puzzle actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete puzzle…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Play 3 puzzles'), findsOneWidget);
      expect(
        (w.store.documents[tacticsRef]! as Opened).text,
        isNot(contains(doomed.fen.value)),
      );
    });
  });
}
