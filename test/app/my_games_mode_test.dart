// My games is one mode: the games, the openings and the puzzles made of the
// mistakes, under one switch. A sitting waits as it is while something else is
// looked at, a game leads to its puzzles and a puzzle to its game, and the
// answer of a puzzle not solved yet shows nowhere.
import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_run.dart';
import 'package:chess_auto_prep/features/books/books_panel.dart';
import 'package:chess_auto_prep/features/my_games/games_list.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_list.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_state.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_trainer.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/workspace/review/game_review_pane.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/tactics_fixture.dart';
import '../support/two_games_fixture.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  setUp(() {
    w = WindowFixture();
    saveTwoGames(w);
    // Each test says when the next puzzle comes.
    w.trainer.setAutoAdvance(false);
  });
  tearDown(() => w.dispose());

  late ChapterRef library;

  Future<void> toMyGames(WidgetTester tester) async {
    library = ChapterRef.at(w.gamesCache.refFor(GameSite.lichess, 'Me').path);
    await w.pumpShell(tester);
    await w.myGames.load();
    w.requests.switchTo(Mode.myGames);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(underTabs(label).hitTestable().first);
    await tester.pumpAndSettle();
  }

  Future<void> tapTip(WidgetTester tester, String tip) async {
    await tester.tap(find.byTooltip(tip));
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  WorkspaceTab shown(WidgetTester tester) =>
      tester.widget<WorkspaceView>(find.byType(WorkspaceView)).tabs.selected;

  String setText() => (w.store.documents[tacticsRef]! as Opened).text;
  MyGamesPart part() => w.requests.myGames.part;
  PuzzleTrainer trainer() => w.trainer;

  Finder filled() => find.byWidgetPredicate((w) => w is FilledButton);

  /// The sitting that plays the custom puzzle first, half way: the first
  /// move found and the reply made.
  Future<void> halfWay(WidgetTester tester) async {
    await trainer().start(
      first: w.tactics.puzzles.singleWhere((p) => p.gameId.isEmpty),
    );
    await tester.pumpAndSettle();
    trainer().play('d7d5');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(w.session.cursor.currentMove?.san, 'c4');
  }

  testWidgets('it opens on what the games say, with one thing to do: play the '
      'puzzles that are ready', (tester) async {
    await toMyGames(tester);
    expect(find.byType(GamesList), findsOneWidget);
    expect(find.text('2 games, newest first'), findsOneWidget);
    // One of the three was solved before.
    expect(find.byTooltip('Play 2 puzzles'), findsOneWidget);
    expect(filled(), findsNothing);
    final getGames = find.byTooltip(RegExp('^Get games'));
    final block = tester.getTopLeft(getGames);
    final play = tester.getTopLeft(find.byTooltip('Play 2 puzzles'));
    for (final (label, list) in [
      ('Openings', GamesList),
      ('Puzzles', PuzzleList),
      ('Games', GamesList),
    ]) {
      await tap(tester, label);
      expect(find.byType(list), findsOneWidget, reason: label);
      expect(tester.getTopLeft(getGames), block);
      expect(tester.getTopLeft(find.byTooltip('Play 2 puzzles')), play);
      expect(filled(), findsNothing);
    }
  });

  testWidgets('the opening book the games are read against is changed from '
      'the menu of the column, or edited', (tester) async {
    await toMyGames(tester);
    await tapTip(tester, 'More actions');
    await tap(tester, 'Opening book: Test book…');
    await tap(tester, 'All repertoires');
    expect(w.parts.books.active.all, isTrue);
    await tapTip(tester, 'More actions');
    expect(find.text('Opening book: All repertoires…'), findsOneWidget);
    await tap(tester, 'Edit opening books');
    expect(find.byType(BooksPanel), findsOneWidget);
  });

  testWidgets('a sitting left for the games waits as it is, and the switch '
      'back goes on with it', (tester) async {
    await toMyGames(tester);
    final start = setText();
    await tap(tester, 'Puzzles');
    await halfWay(tester);
    final up = trainer().up!;
    final cursor = w.session.cursor.value;

    await tap(tester, 'Games');
    expect(trainer().up, isNull);
    expect(w.session.source, isNot(tacticsRef), reason: 'not beside the games');
    expect(find.byTooltip('Resume puzzles'), findsOneWidget);
    expect(shown(tester), WorkspaceTab.moves);
    await tap(tester, 'Openings');
    expect(trainer().up, isNull);

    await tap(tester, 'Puzzles');
    expect(trainer().up!.puzzle.fen, up.puzzle.fen);
    expect(trainer().up!.found, 2);
    expect(trainer().up!.feedback, isA<Correct>());
    expect(w.session.cursor.value, cursor);
    expect(w.session.shownTo, cursor);
    expect(shown(tester), WorkspaceTab.puzzle);
    trainer().play('e7e6');
    await tester.pumpAndSettle();
    expect(trainer().up!.feedback, isA<Solved>());
    expect(trainer().run!.outcomes.values, [Outcome.solved]);
    await w.saver.flush();
    expect(setText(), isNot(start));
  });

  testWidgets('so does one left for another mode', (tester) async {
    await toMyGames(tester);
    await tap(tester, 'Puzzles');
    await halfWay(tester);
    for (final mode in [Mode.repertoires, Mode.databases, Mode.players]) {
      w.requests.switchTo(mode);
      await tester.pumpAndSettle();
      expect(trainer().up, isNull, reason: mode.label);
      w.requests.switchTo(Mode.myGames);
      await tester.pumpAndSettle();
      expect(part(), MyGamesPart.puzzles);
      expect(trainer().up?.found, 2, reason: mode.label);
      expect(w.session.shownTo, isNotNull);
    }
  });

  testWidgets("a game's mistakes play the puzzles made of them, and a sitting "
      'under way waits until they are done', (tester) async {
    await toMyGames(tester);
    await tap(tester, 'Puzzles');
    await halfWay(tester);
    await tap(tester, 'Games');
    await tap(tester, '1 blunder');
    expect(part(), MyGamesPart.puzzles);
    expect(trainer().run!.queue, hasLength(2));
    expect(trainer().up!.puzzle.index, 0, reason: 'as they were played');
    for (final move in ['b8c6', 'h8g8']) {
      trainer().play(move);
      await tester.pump();
      expect(trainer().up!.finished, isTrue, reason: move);
      await trainer().next();
      await tester.pumpAndSettle();
    }
    expect(trainer().recap?.solved, 2);
    expect(find.text('Session complete'), findsOneWidget);
    expect(
      find.widgetWithText(OutlinedButton, 'Resume'),
      findsOneWidget,
      reason: 'the recap is what is next',
    );
    await tap(tester, 'Done');
    await tapTip(tester, 'Resume puzzles');
    expect(trainer().up!.puzzle.index, 2);
    expect(trainer().up!.found, 2, reason: 'where it was left');
  });

  testWidgets('a puzzle not solved yet keeps its game shut; solved, the game '
      'opens among the games at the move, and Back returns to the sitting', (
    tester,
  ) async {
    await toMyGames(tester);
    await tap(tester, '1 blunder');
    expect(trainer().up!.puzzle.index, 0);
    await tap(tester, 'Game');
    expect(find.text('g6?', findRichText: true), findsOneWidget);
    expect(find.text('3. Qxe5+', findRichText: true), findsNothing);
    expect(find.text('Open the game'), findsNothing);
    for (final (tab, view) in [
      ('Book', 'Hidden while the puzzle is up.'),
      ('Review', 'Hidden while the puzzle is up.'),
    ]) {
      await tap(tester, tab);
      expect(find.text(view), findsOneWidget, reason: tab);
    }
    expect(find.byType(GameReviewPane), findsNothing);

    await tap(tester, 'Puzzle');
    trainer().play('b8c6');
    await tester.pumpAndSettle();
    await tap(tester, 'Book');
    await tap(tester, 'Open the game');
    expect(w.requests.mode, Mode.myGames);
    expect(part(), MyGamesPart.games);
    expect(find.byType(GamesList), findsOneWidget);
    expect((w.session.source, w.session.game), (library, 1));
    expect(w.session.cursor.value.indexes, hasLength(3), reason: 'before g6');
    expect(w.session.orientation, Side.black);
    await tap(tester, 'Review');
    expect(find.byType(GameReviewPane), findsOneWidget);
    await tap(tester, 'Book');
    expect(find.textContaining('Hidden'), findsNothing);
    expect(find.text('Another opening'), findsWidgets);

    expect(w.requests.backTo?.label, 'My games · Puzzles');
    await w.requests.back();
    await tester.pumpAndSettle();
    expect(part(), MyGamesPart.puzzles);
    expect(trainer().up!.puzzle.index, 0);
    expect(trainer().up!.feedback, isA<Solved>());
    expect(trainer().run!.outcomes, hasLength(1));
    await w.requests.forward();
    await tester.pumpAndSettle();
    expect(part(), MyGamesPart.games);
    expect((w.session.source, w.session.game), (library, 1));
  });

  testWidgets("a puzzle's row opens its game, except the one being solved", (
    tester,
  ) async {
    await toMyGames(tester);
    await tap(tester, '1 blunder');
    Future<MenuItemButton> open(int puzzle) async {
      final row = find.text(w.tactics.at(puzzle)!.label);
      await tester.scrollUntilVisible(
        row,
        40,
        scrollable: find
            .descendant(
              of: find.byType(PuzzleList),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first,
      );
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.ancestor(of: row, matching: find.byType(ListRow)),
          matching: find.byTooltip('Puzzle actions'),
        ),
      );
      await tester.pumpAndSettle();
      return tester.widget<MenuItemButton>(
        find.widgetWithText(MenuItemButton, 'Open the game'),
      );
    }

    expect((await open(0)).onPressed, isNull);
    await key(tester, LogicalKeyboardKey.escape);
    expect(trainer().up, isNotNull, reason: 'Esc closed the menu only');
    expect((await open(1)).onPressed, isNotNull);
    await tap(tester, 'Open the game');
    expect((w.session.source, w.session.game), (library, 1));
    expect(w.session.cursor.value.indexes, hasLength(7));
    expect(trainer().run, isNotNull);
    await tapTip(tester, 'Resume puzzles');
    expect(trainer().up!.puzzle.index, 0);
  });

  testWidgets('with no puzzle up its answers stay hidden, and the keys and '
      'the board leave the set alone', (tester) async {
    await toMyGames(tester);
    final start = setText();
    await tap(tester, 'Puzzles');
    await w.requests.open(tacticsRef, game: 1);
    await tester.pumpAndSettle();
    expect(w.session.shownTo, isNotNull);
    for (final pressed in [
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.space,
    ]) {
      await key(tester, pressed);
    }
    trainer().play('h8g8');
    trainer().play('a7a6');
    await w.saver.flush();
    expect(w.session.game, 1);
    expect(w.session.cursor.value.isRoot, isTrue);
    await tap(tester, 'Game');
    expect(find.textContaining('Rg8', findRichText: true), findsNothing);
    expect(setText(), start);
    // Read as a file in the viewer it is a file like any other.
    unawaited(w.requests.openFile(tacticsRef, game: 1));
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.pgnViewer);
    expect(w.session.shownTo, isNull);
  });

  testWidgets('a tab picked turns the column to the part it belongs to', (
    tester,
  ) async {
    await toMyGames(tester);
    await tester.tap(find.textContaining('vs Rival').first);
    await tester.pumpAndSettle();
    expect(w.session.source, library);
    await tapTip(tester, 'Play 2 puzzles');
    final fen = trainer().up!.puzzle.fen;
    final puzzles = find.byTooltip('My games · Puzzles');
    expect(puzzles, findsOneWidget);
    await w.requests.documents.select(library);
    await tester.pumpAndSettle();
    expect(part(), MyGamesPart.games);
    expect(trainer().up, isNull);
    await tester.tap(puzzles);
    await tester.pumpAndSettle();
    expect(part(), MyGamesPart.puzzles);
    expect(trainer().up?.puzzle.fen, fen);
    expect(trainer().run!.outcomes, isEmpty);
    // Closing it leaves the sitting to be gone on with.
    await w.requests.documents.close(tacticsRef);
    await tester.pumpAndSettle();
    expect(trainer().run, isNotNull);
    await tapTip(
      tester,
      trainer().up == null ? 'Resume puzzles' : 'Show puzzle',
    );
    expect(trainer().up?.puzzle.fen, fen);
  });

  testWidgets('switching back and forth at once ends where the last switch '
      'said', (tester) async {
    await toMyGames(tester);
    await tester.tap(find.textContaining('vs Rival').first);
    await tester.pumpAndSettle();
    await tapTip(tester, 'Play 2 puzzles');
    w.store.hold = true;
    w.requests.myGames.turnTo(MyGamesPart.games);
    await tester.pump();
    w.requests.myGames.turnTo(MyGamesPart.puzzles);
    await tester.pump();
    w.store
      ..hold = false
      ..releaseAll();
    await tester.pumpAndSettle();
    expect(w.session.source, tacticsRef);
    expect(trainer().up, isNotNull);
    w.store.hold = true;
    w.requests.myGames.turnTo(MyGamesPart.games);
    await tester.pump();
    w.requests.myGames.turnTo(MyGamesPart.puzzles);
    w.requests.myGames.turnTo(MyGamesPart.games);
    await tester.pump();
    w.store
      ..hold = false
      ..releaseAll();
    await tester.pumpAndSettle();
    expect(w.session.source, library);
    expect(trainer().up, isNull);
    expect(trainer().run, isNotNull);
  });
}
