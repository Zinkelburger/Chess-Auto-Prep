import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:chess_auto_prep/ui/app_icons.dart';
import 'package:chess_auto_prep/workspace/board/board_claim.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/nav_row.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:chess_auto_prep/workspace/reading/edit_strip.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/my_games_parts.dart';
import '../support/repertoire_sides.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/tactics_fixture.dart';
import '../support/window_fixture.dart';

const _two = '''
// Color: White

[Event "King's pawn"]

1. e4 e5 2. Nf3 Nc6 *

[Event "Queen's pawn"]

1. d4 {The other one} d5 2. c4 *
''';

const _study = '''
[Event "Endgames: Pawns"]
[StudyName "Endgames"]
[ChapterName "Pawns"]
[Orientation "white"]

1. e4 (1. d4 {The other one} d5 2. c4) 1... e5 2. Nf3 Nc6 *
''';

/// While something else is on the board — a lesson, the Book's free board,
/// a game being guessed, the Analysis tab — nothing done by hand changes the
/// document behind it, nor, under a lesson, the move it is on.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final d4 = NodePath.of(const [1]);

  String text(DocumentRef ref) => switch (w.store.documents[ref]) {
    Opened(:final text) => text,
    _ => '',
  };
  String shown() => writeChapter(w.session.chapter!);

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> drawArrow(WidgetTester tester) async {
    final board = tester.getRect(find.byType(BoardView));
    final square = board.width / 8;
    final gesture = await tester.startGesture(
      board.topLeft + Offset(1.5 * square, 1.5 * square),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.moveTo(board.topLeft + Offset(2.5 * square, 3.5 * square));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Finder noteField() => find.descendant(
    of: find.byType(CommentField),
    matching: find.byType(TextField),
  );

  /// Repertoires on Edit, on 1. d4 of a chapter of 1. e4 and 1. d4.
  Future<void> onD4(WidgetTester tester) async {
    w.store.documents[kidMain] = Opened(_two, scriptedRevision(_two));
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    w.session.cursor.goTo(d4);
    await tester.pumpAndSettle();
    expect(w.session.handEdits, HandEdits.edit);
    expect(w.session.cursor.currentMove?.san, 'd4');
  }

  final study = studyRef('Endgames');

  /// Study on Edit, on 1. d4, a variation of the one chapter.
  Future<void> inStudy(WidgetTester tester) async {
    w.store.documents[study] = Opened(_study, scriptedRevision(_study));
    w.studyFiles.listing = StudiesListed([study]);
    await w.pumpShell(tester, openFolders: false);
    await w.requests.openStudy(study);
    w.session.cursor.goTo(d4);
    await tester.pumpAndSettle();
    expect(w.session.handEdits, HandEdits.edit);
    expect(w.session.cursor.currentMove?.san, 'd4');
  }

  /// Study's Train tab, beside the moves; the lesson starts with [learn].
  Future<void> trainTab(WidgetTester tester) async {
    tester
        .widget<WorkspaceView>(find.byType(WorkspaceView))
        .layout!
        .reveal(WorkspaceTab.train);
    await tester.pumpAndSettle();
  }

  Future<void> learn(WidgetTester tester) async {
    await tester.tap(find.textContaining(RegExp(r'^Learn \d')));
    await tester.pumpAndSettle();
    expect(w.lineTrainer.board.value, isNotNull, reason: 'the lesson is up');
  }

  /// Everything a hand can do under the board, on the keyboard and in the
  /// menus.
  Future<void> everything(WidgetTester tester) async {
    for (final glyph in ['!!', '?']) {
      if (find.text(glyph).evaluate().isEmpty) continue;
      await tester.tap(find.text(glyph).first, warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    if (noteField().evaluate().isNotEmpty) {
      await tester.tap(noteField(), warnIfMissed: false);
      await tester.pumpAndSettle();
      tester.testTextInput.enterText('Typed unseen');
      await tester.pumpAndSettle();
    }
    for (final icon in [AppIcons.undo, AppIcons.redo]) {
      final button = find.descendant(
        of: find.byType(EditStrip),
        matching: find.byIcon(icon),
      );
      if (button.evaluate().isEmpty) continue;
      await tester.tap(button.first, warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    await drawArrow(tester);
    await ctrl(tester, LogicalKeyboardKey.keyZ);
    await ctrl(tester, LogicalKeyboardKey.keyY);
  }

  /// The Actions menu's edits are off.
  Future<void> menuIsOff(WidgetTester tester) async {
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    for (final label in ['Undo', 'Redo', 'Play as Black']) {
      final entry = find.widgetWithText(MenuItemButton, label);
      if (entry.evaluate().isEmpty) continue;
      expect(
        tester.widget<MenuItemButton>(entry).onPressed,
        isNull,
        reason: label,
      );
    }
    // The menu, taller than the room below, lies over its own button.
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(MenuItemButton), findsNothing);
  }

  group('a lesson in Study', () {
    testWidgets('has the board to itself: nothing changes the file', (
      tester,
    ) async {
      await inStudy(tester);
      w.session.setComment(NodePath.of(const [0]), 'Before the lesson');
      await tester.pumpAndSettle();
      final before = text(study);
      await trainTab(tester);
      await learn(tester);

      await everything(tester);
      await w.saver.flush();
      expect(w.lineTrainer.board.value, isNotNull);
      expect(text(study), before);
      expect(shown(), before);
      expect(w.session.cursor.value, d4);
      await menuIsOff(tester);
    });

    testWidgets('nor do the keys and the row of arrows move the document\'s '
        'move', (tester) async {
      await inStudy(tester);
      await trainTab(tester);
      await learn(tester);
      for (final key in [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.end,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.home,
        LogicalKeyboardKey.keyF,
      ]) {
        await press(tester, key);
        expect(w.session.cursor.value, d4, reason: key.debugName);
        expect(w.session.flipped, isFalse);
      }
      for (final icon in [
        AppIcons.first,
        AppIcons.previous,
        AppIcons.next,
        AppIcons.last,
      ]) {
        await tester.tap(
          find.descendant(of: find.byType(NavRow), matching: find.byIcon(icon)),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(w.session.cursor.value, d4);
      }
      // Esc leaves the lesson, not the variation behind it.
      await press(tester, LogicalKeyboardKey.escape);
      expect(w.session.cursor.value, d4);
      expect(w.lineTrainer.board.value, isNull);
    });

    testWidgets('says nothing of the move behind it, in the same room', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await inStudy(tester);
      await trainTab(tester);
      Rect strip() => tester.getRect(find.byType(EditStrip));
      Rect row() => tester.getRect(find.byType(NavRow));
      final (stripBefore, rowBefore) = (strip(), row());
      expect(stripBefore.height, greaterThan(100), reason: 'the strip is open');
      expect(find.bySemanticsLabel(RegExp('Move notes')), findsWidgets);

      await learn(tester);
      expect(strip(), stripBefore);
      expect(row(), rowBefore);
      // Kept in its room, neither seen, touched nor read out.
      expect(
        find.semantics.byLabel(RegExp('Move notes|Note on')),
        findsNothing,
      );
      expect(find.text('!!').hitTestable(), findsNothing);
      expect(noteField().hitTestable(), findsNothing);

      w.lineTrainer.leave();
      await tester.pumpAndSettle();
      expect(strip(), stripBefore);
      expect(row(), rowBefore);
      expect(noteField().hitTestable(), findsOneWidget);
      await tester.tap(find.text('!!'));
      await tester.pumpAndSettle();
      await w.saver.flush();
      expect(text(study), contains(r'1. d4 $3 {The other one}'));
      semantics.dispose();
    });

    for (final read in [false, true]) {
      testWidgets('takes a note still being typed as another mode does, on '
          '${read ? 'Read' : 'Edit'}', (tester) async {
        await inStudy(tester);
        final view = tester.widget<WorkspaceView>(find.byType(WorkspaceView));
        await trainTab(tester);
        if (read) {
          await tester.tap(find.text('Read'));
          view.layout!
            ..show(1, WorkspaceTab.train)
            ..show(0, WorkspaceTab.notes);
        }
        await tester.pumpAndSettle();
        await tester.enterText(noteField(), 'Typed before');
        w.lineTrainer.learn();
        await tester.pumpAndSettle();
        expect(w.lineTrainer.board.value, isNotNull);
        await w.saver.flush();
        expect(w.session.commentAt(d4), contains('Typed before'));
        expect(w.session.hasHeldEdits, read);
        expect(text(study), read ? _study : contains('Typed before'));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('pauses when its tab is closed', (tester) async {
      await inStudy(tester);
      await trainTab(tester);
      await learn(tester);
      final layout = tester
          .widget<WorkspaceView>(find.byType(WorkspaceView))
          .layout!;
      layout.closeTab(layout.paneOf(WorkspaceTab.train)!, WorkspaceTab.train);
      await tester.pumpAndSettle();
      expect(w.lineTrainer.lesson!.suspended, isTrue);
      expect(w.lineTrainer.board.value, isNull);
    });

    testWidgets('keeps a note the file will not take for its move', (
      tester,
    ) async {
      await inStudy(tester);
      await trainTab(tester);
      await tester.enterText(noteField(), 'a } b');
      w.lineTrainer.learn();
      await tester.pumpAndSettle();
      expect(text(study), _study);
      w.lineTrainer.leave();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(noteField()).controller!.text, 'a } b');
    });
  });

  testWidgets('a lesson resumed over a scratch copy leaves the copy alone', (
    tester,
  ) async {
    await onD4(tester);
    w.requests.toTrain();
    await tester.pumpAndSettle();
    await learn(tester);
    await tester.tap(find.text('Study position'));
    await tester.pumpAndSettle();
    expect(w.session.isScratch, isTrue);
    final at = w.session.cursor.value;
    w.session.setComment(at, 'On the copy');
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    final lesson = w.lineTrainer.board.value;
    expect(lesson, isNotNull);
    final before = shown();
    await everything(tester);
    await press(tester, LogicalKeyboardKey.home);
    await press(tester, LogicalKeyboardKey.keyF);
    expect(shown(), before);
    expect(w.session.cursor.value, at);
    expect(w.lineTrainer.board.value, isNotNull);
    expect(text(kidMain), _two);
  });

  testWidgets('a lesson in Study leaves the study alone', (tester) async {
    final ref = studyRef('Endgames');
    w.store.documents[ref] = Opened(
      twoChapterStudy,
      scriptedRevision(twoChapterStudy),
    );
    w.studyFiles.listing = StudiesListed([ref]);
    await w.pumpShell(tester);
    await w.requests.openStudy(ref);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    w.session.cursor.forward();
    await tester.pumpAndSettle();
    final at = w.session.cursor.value;
    expect(w.session.handEdits, HandEdits.edit);
    tester
        .widget<WorkspaceView>(find.byType(WorkspaceView))
        .layout!
        .reveal(WorkspaceTab.train);
    await tester.pumpAndSettle();
    await learn(tester);
    final before = text(ref);
    await everything(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await w.saver.flush();
    expect(w.requests.mode, Mode.study);
    expect(text(ref), before);
    expect(w.session.cursor.value, at);
    await menuIsOff(tester);
  });

  group('the explorer Book\'s free board', () {
    /// 1. d4 g6, a reply the file does not have.
    Future<void> offTheFile(WidgetTester tester) async {
      await onD4(tester);
      w.session.setComment(NodePath.of(const [0]), 'Before');
      w.parts.workspace.tree.watch();
      await tester.pumpAndSettle();
      w.parts.workspace.tree.play('g7g6');
      await tester.pumpAndSettle();
      expect(w.session.boardHold, BoardHold.aside);
    }

    testWidgets('leaves the move behind it alone, in the same room', (
      tester,
    ) async {
      await onD4(tester);
      Rect strip() => tester.getRect(find.byType(EditStrip));
      final before = strip();
      await offTheFile(tester);
      expect(strip(), before);
      final written = text(kidMain);
      await everything(tester);
      await w.saver.flush();
      expect(text(kidMain), written);
      expect(w.parts.workspace.tree.offFile, hasLength(1));
      expect(find.textContaining('The board is off the file'), findsOneWidget);
      await menuIsOff(tester);

      // \u2190 takes the move back, and the file takes edits again.
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(w.session.boardHold, BoardHold.none);
      expect(w.session.cursor.value, d4);
      expect(find.textContaining('The board is off the file'), findsNothing);
      expect(strip(), before);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(text(kidMain), _two);
    });

    testWidgets('and is left by a step in the file', (tester) async {
      await offTheFile(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(w.session.boardHold, BoardHold.none);
      expect(w.session.cursor.currentMove?.san, 'd5');
    });

    testWidgets('agrees with the board when a note was still being typed', (
      tester,
    ) async {
      await onD4(tester);
      final tree = w.parts.workspace.tree..watch();
      await tester.pumpAndSettle();
      await tester.enterText(noteField(), 'Typed before');
      tree.play('g7g6');
      await tester.pumpAndSettle();
      expect(text(kidMain), contains('Typed before'));
      expect(
        w.session.boardHold,
        tree.board.value == null ? BoardHold.none : BoardHold.aside,
      );
      expect(tree.board.value == null, tree.offFile.isEmpty);
    });
  });

  group('in the viewer on Edit', () {
    Future<void> reading(WidgetTester tester) async {
      w.store.documents[kidMain] = Opened(_two, scriptedRevision(_two));
      await w.pumpShell(tester);
      await w.requests.readInViewer(kidMain, game: 0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(w.requests.mode, Mode.pgnViewer);
      expect(w.session.handEdits, HandEdits.edit);
    }

    testWidgets('a game being guessed is not undone or drawn on', (
      tester,
    ) async {
      await reading(tester);
      final last = w.session.tree!.endOfLineFrom(const NodePath.root());
      w.session.setComment(last, 'The last move');
      await tester.pumpAndSettle();
      final before = text(kidMain);
      final solitaire = w.parts.workspace.solitaire!..start();
      await tester.pumpAndSettle();
      expect(solitaire.active, isTrue);
      await drawArrow(tester);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      await ctrl(tester, LogicalKeyboardKey.keyY);
      await w.saver.flush();
      expect(solitaire.active, isTrue, reason: 'the same game goes on');
      expect(text(kidMain), before);
      await menuIsOff(tester);

      solitaire.stop();
      await tester.pumpAndSettle();
      expect(find.textContaining('Training does not change'), findsNothing);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(text(kidMain), _two);
    });

    testWidgets('a note being typed is in the game that is guessed', (
      tester,
    ) async {
      await reading(tester);
      await tester.enterText(noteField(), 'Typed before');
      final solitaire = w.parts.workspace.solitaire!..start();
      await tester.pumpAndSettle();
      expect(solitaire.active, isTrue);
      expect(text(kidMain), contains('Typed before'));
    });

    testWidgets('the Analysis tab\'s board keeps its edits to itself', (
      tester,
    ) async {
      await reading(tester);
      w.session.setComment(const NodePath.root(), 'Before the tab');
      await w.saver.flush();
      final before = text(kidMain);
      tester
          .widget<WorkspaceView>(find.byType(WorkspaceView))
          .tabs
          .show(WorkspaceTab.analysis);
      await tester.pumpAndSettle();
      final scratch = w.parts.workspace.inspection!;
      expect(scratch.active, isTrue);
      expect(w.session.boardHold, BoardHold.aside);
      expect(w.session.takesHandEdits, isFalse);
      expect(scratch.session.takesHandEdits, isTrue);
      await drawArrow(tester);
      expect(scratch.session.canUndo, isTrue);
      await everything(tester);
      await w.saver.flush();
      expect(text(kidMain), before);

      tester
          .widget<WorkspaceView>(find.byType(WorkspaceView))
          .tabs
          .show(WorkspaceTab.moves);
      await tester.pumpAndSettle();
      expect(w.session.boardHold, BoardHold.none);
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(text(kidMain), _two);
    });
  });

  testWidgets('another answer on the puzzle\'s board changes nothing in the '
      'set', (tester) async {
    await w.pumpShell(tester);
    w.requests.toPuzzles();
    await tester.pumpAndSettle();
    await w.trainer.start(first: w.tactics.puzzles.first);
    await tester.pumpAndSettle();
    expect(w.trainer.up, isNotNull);
    w.trainer.board.value = BoardClaim(
      fen: w.session.cursor.fen,
      orientation: w.session.orientation,
      onMove: null,
    );
    await tester.pumpAndSettle();
    expect(w.session.boardHold, BoardHold.aside);
    await drawArrow(tester);
    await ctrl(tester, LogicalKeyboardKey.keyZ);
    w.session.setGlyph(const NodePath.root(), 1);
    await w.saver.flush();
    expect(text(tacticsRef), tacticsSet);
    w.trainer.board.value = null;
    await tester.pumpAndSettle();
    expect(w.session.boardHold, BoardHold.none);
    expect(w.session.takesHandEdits, isFalse, reason: 'Tactics takes none');
  });
}
