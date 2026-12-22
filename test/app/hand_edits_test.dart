import 'package:chess_auto_prep/app/exit_guard.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart'
    show IoFailure, Opened;
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:chess_auto_prep/workspace/reading/move_tree_view.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/book_fixture.dart' show myGame;
import '../support/fixtures.dart';
import '../support/scripted_store.dart';
import '../support/tactics_fixture.dart';
import '../support/window_fixture.dart';

/// What an edit made by hand does in each mode with a board: written on
/// Edit, held on Read, and nothing at all where a mode only follows its file.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  String text(DocumentRef ref) => switch (w.store.documents[ref]) {
    Opened(:final text) => text,
    _ => '',
  };

  /// A knight's arrow drawn with the right button, from b8 to c6 with Black
  /// at the bottom.
  Future<void> drawArrow(WidgetTester tester) async {
    final board = tester.getRect(find.byType(BoardView));
    final square = board.width / 8;
    Offset at(int file, int rank) =>
        board.topLeft + Offset((file + 0.5) * square, (7.5 - rank) * square);
    final gesture = await tester.startGesture(
      at(6, 0),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.moveTo(at(5, 2));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> inTheTrainer(WidgetTester tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    w.requests.switchTo(Mode.trainer);
    await tester.pumpAndSettle();
    expect(w.session.source, kidMain);
    expect(w.lineTrainer.board.value, isNull, reason: 'no lesson');
  }

  group('the trainer changes nothing in the repertoire', () {
    testWidgets('an arrow drawn on its board stays on the board', (
      tester,
    ) async {
      await inTheTrainer(tester);
      final shown = w.session.chapter;
      await drawArrow(tester);
      await w.saver.flush();
      expect(w.session.chapter, same(shown));
      expect(text(kidMain), blackChapter);
    });

    testWidgets('nor do the moves\' menu, the notes or the side', (
      tester,
    ) async {
      await inTheTrainer(tester);
      final view = tester.widget<WorkspaceView>(find.byType(WorkspaceView));
      view.tabs.show(WorkspaceTab.moves);
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(MoveTreeView),
              matching: find.textContaining('c5', findRichText: true),
            )
            .first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Copy FEN'), findsOneWidget);
      await tester.tap(find.text('Delete from here'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(text(kidMain), blackChapter);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      for (final label in ['Edit', 'Play as White']) {
        final entry = find.widgetWithText(MenuItemButton, label);
        expect(entry, findsOneWidget, reason: label);
        expect(
          tester.widget<MenuItemButton>(entry).onPressed,
          isNull,
          reason: label,
        );
      }
      final move = NodePath.of(const [0]);
      w.session.setComment(move, 'Written while training');
      w.session.setGlyph(move, 1);
      deleteFrom(w.session, move);
      promoteVariation(w.session, move);
      makeMainLine(w.session, move);
      removeShapes(w.session, move);
      await w.saver.flush();
      expect(text(kidMain), blackChapter);
    });

    testWidgets('nor does undo take back what was done in the builder', (
      tester,
    ) async {
      await w.pumpShell(tester);
      await w.requests.open(kidMain);
      await tester.pumpAndSettle();
      w.session.setComment(NodePath.of(const [0]), 'From the builder');
      await tester.pumpAndSettle();
      final written = text(kidMain);
      expect(written, contains('From the builder'));
      w.requests.switchTo(Mode.trainer);
      await tester.pumpAndSettle();
      expect(w.session.canUndo, isFalse);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(text(kidMain), written);
      expect(find.textContaining('Training does not change'), findsOneWidget);

      w.requests.switchTo(Mode.repertoires);
      await tester.pumpAndSettle();
      expect(find.textContaining('Training does not change'), findsNothing);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(text(kidMain), blackChapter);
    });

    testWidgets('and its analysis boards take every edit', (tester) async {
      await inTheTrainer(tester);
      await w.requests.analysis.newAnalysisBoard();
      await tester.pumpAndSettle();
      await drawArrow(tester);
      expect(w.session.commentAt(w.session.cursor.value), contains('Gb8c6'));
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(
        w.session.commentAt(w.session.cursor.value) ?? '',
        isNot(contains('Gb8c6')),
      );
      expect(text(kidMain), blackChapter);
    });
  });

  /// The words in the note field on screen.
  Finder noteField() => find.descendant(
    of: find.byType(CommentField),
    matching: find.byType(TextField),
  );

  String typed(WidgetTester tester) =>
      tester.widget<TextField>(noteField()).controller!.text;

  group('a step the disk refused is tried again from the trainer', () {
    for (final undo in [true, false]) {
      testWidgets(undo ? 'an undo' : 'a redo', (tester) async {
        await w.pumpShell(tester);
        await w.requests.open(kidMain);
        await tester.pumpAndSettle();
        w.session.setComment(NodePath.of(const [0]), 'From the builder');
        await tester.pumpAndSettle();
        final written = text(kidMain);
        if (!undo) {
          await ctrl(tester, LogicalKeyboardKey.keyZ);
          expect(text(kidMain), blackChapter);
        }
        w.store.saves.add(const IoFailure('The disk is full'));
        await ctrl(
          tester,
          undo ? LogicalKeyboardKey.keyZ : LogicalKeyboardKey.keyY,
        );
        expect(w.saver.state, isA<SaveFailed>());
        w.requests.switchTo(Mode.trainer);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Retry save'));
        await tester.pumpAndSettle();
        expect(w.saver.state, isA<Saved>());
        expect(text(kidMain), undo ? blackChapter : written);
        expect(find.textContaining('Could not save'), findsNothing);
        expect(find.textContaining('Training does not change'), findsNothing);
        final note = w.session.commentAt(NodePath.of(const [0]));
        expect(note, undo ? contains('Sicilian') : contains('the builder'));
      });
    }
  });

  group('a note the file will not take waits for its move', () {
    final c5 = NodePath.of(const [0]);

    Future<void> typeRefused(WidgetTester tester) async {
      await w.pumpShell(tester);
      await w.requests.open(kidMain);
      w.session.cursor.goTo(c5);
      await tester.pumpAndSettle();
      await tester.enterText(noteField(), 'a } b');
    }

    testWidgets('while another mode is up, which says why', (tester) async {
      await typeRefused(tester);
      w.requests.switchTo(Mode.trainer);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(noteField(), findsNothing);
      expect(find.textContaining('The note was not saved'), findsOneWidget);
      expect(find.textContaining('Training does not change'), findsNothing);
      expect(text(kidMain), blackChapter);

      w.requests.switchTo(Mode.repertoires);
      await tester.pumpAndSettle();
      expect(typed(tester), 'a } b');
      expect(find.textContaining('The note was not saved'), findsOneWidget);
      await tester.enterText(noteField(), 'a b');
      w.session.cursor.toStart();
      await tester.pumpAndSettle();
      expect(text(kidMain), contains('{a b [%eval 0.30]}'));
      expect(find.textContaining('The note was not saved'), findsNothing);
    });

    testWidgets('while its move is left, or the notes are read', (
      tester,
    ) async {
      await typeRefused(tester);
      w.session.cursor.forward();
      await tester.pumpAndSettle();
      expect(typed(tester), isNot('a } b'));
      w.session.cursor.goTo(c5);
      await tester.pumpAndSettle();
      expect(typed(tester), 'a } b');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(noteField(), findsNothing);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(typed(tester), 'a } b');
    });

    testWidgets('and the window asks before it closes on one', (tester) async {
      await typeRefused(tester);
      FocusManager.instance.primaryFocus?.unfocus();
      w.question.answer = DraftChoice.keepWaiting;
      expect(await w.parts.exit.mayClose(), isFalse);
      expect(w.question.asked.single, contains('a } b'));
      w.requests.switchTo(Mode.trainer);
      await tester.pumpAndSettle();
      w.question.answer = DraftChoice.closeAnyway;
      expect(await w.parts.exit.mayClose(), isTrue);
      expect(w.question.asked, hasLength(2));
    });

    testWidgets('while another document is up in another mode', (tester) async {
      await typeRefused(tester);
      w.requests.switchTo(Mode.trainer);
      await tester.pumpAndSettle();
      await w.requests.open(benkoMain);
      await tester.pumpAndSettle();
      expect(w.session.source, benkoMain);
      w.session.cursor.goTo(c5);
      await tester.pumpAndSettle();
      expect(find.textContaining('The note was not saved'), findsNothing);
      w.requests.switchTo(Mode.repertoires);
      await w.requests.open(kidMain);
      w.session.cursor.goTo(c5);
      await tester.pumpAndSettle();
      expect(typed(tester), 'a } b');
    });
  });

  testWidgets('a note still being typed is written as the mode it was typed '
      'in writes', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    w.session.cursor.goTo(NodePath.of(const [0]));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(CommentField),
        matching: find.byType(TextField),
      ),
      'Typed in the builder',
    );
    w.requests.switchTo(Mode.trainer);
    await tester.pumpAndSettle();
    await w.saver.flush();
    expect(text(kidMain), contains('Typed in the builder'));
  });

  testWidgets('a note being typed on Read is held when the mode changes', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    w.session.cursor.goTo(NodePath.of(const [0]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    tester
        .widget<WorkspaceView>(find.byType(WorkspaceView))
        .tabs
        .show(WorkspaceTab.notes);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(CommentField),
        matching: find.byType(TextField),
      ),
      'Typed on Read',
    );
    w.requests.switchTo(Mode.trainer);
    await tester.pumpAndSettle();
    await w.saver.flush();
    expect(text(kidMain), blackChapter);
    expect(w.session.hasHeldEdits, isTrue);
    expect(w.session.commentAt(NodePath.of(const [0])), contains('on Read'));
  });

  testWidgets('a drawing is written on Edit alone', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    await drawArrow(tester);
    expect(w.session.hasHeldEdits, isFalse);
    expect(text(kidMain), blackChapter);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await drawArrow(tester);
    expect(text(kidMain), contains('Gb8c6'));
  });

  testWidgets('in My games a move is written into the saved game and a '
      'drawing is not', (tester) async {
    w.accounts.accounts[GameSite.lichess] = const Account('Me');
    final ref = w.gamesCache.refFor(GameSite.lichess, 'Me');
    final games =
        '${myGame('game0001', '2026.09.20', '1. e4 c5 2. Nf3', white: false)}\n';
    w.store.documents[ref] = Opened(games, scriptedRevision(games));
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.myGames);
    await tester.pumpAndSettle();
    await w.requests.open(ChapterRef.at(ref.path), game: 0);
    await tester.pumpAndSettle();
    await drawArrow(tester);
    await w.saver.flush();
    expect(text(ref), games);
    w.session.cursor.toStart();
    w.session.playMove('d2d4');
    await w.saver.flush();
    expect(text(ref), contains('d4'));
  });

  testWidgets('in Tactics nothing done on the board goes into the set', (
    tester,
  ) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.tactics);
    await tester.pumpAndSettle();
    await w.requests.open(tacticsRef, game: 0);
    await tester.pumpAndSettle();
    expect(w.trainer.up, isNull);
    await drawArrow(tester);
    final uci = w.session.tree!.children.single.uci;
    for (final move in ['a2a3', 'a7a6', 'h2h3', 'h7h6', 'g1f3', 'g8f6']) {
      if (move != uci) w.trainer.play(move);
    }
    deleteFrom(w.session, NodePath.of(const [0]));
    await w.saver.flush();
    expect(text(tacticsRef), tacticsSet);
  });
}
