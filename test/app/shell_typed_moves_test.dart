import 'package:chess_auto_prep/chess/generation/expectimax_options.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/search_field.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:chess_auto_prep/workspace/search/search_settings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/my_games_parts.dart';
import '../support/repertoire_sides.dart';
import '../support/window_fixture.dart';

/// Moves typed with no field to click, in each place the user plays moves:
/// a typed move takes the path a move made on the board takes, so it is
/// saved, taken back, judged and graded the same.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final field = find.descendant(
    of: find.byType(MoveField),
    matching: find.byType(TextField),
  );

  String kidOnDisk() => switch (w.store.documents[kidMain]) {
    Opened(:final text) => text,
    _ => '',
  };

  /// The words in the box; null while it is not up.
  String? words(WidgetTester tester) => field.evaluate().isEmpty
      ? null
      : tester.widget<TextField>(field).controller!.text;

  /// The window with the KID chapter open: Black to move after 1. e4.
  Future<void> openKid(WidgetTester tester) async {
    await w.pumpShell(tester);
    await tester.tap(
      find
          .descendant(
            of: find.byType(LibraryPanel),
            matching: find.text('Main'),
          )
          .last,
    );
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  /// Presses the keys of [text] where the focus is, with no frame between
  /// them: a fast typist, or a busy computer.
  Future<void> press(WidgetTester tester, String text) async {
    for (final letter in text.split('')) {
      await tester.sendKeyEvent(
        LogicalKeyboardKey(letter.toLowerCase().codeUnitAt(0)),
        character: letter,
      );
    }
  }

  Future<void> type(WidgetTester tester, String text) async {
    for (final letter in text.split('')) {
      await press(tester, letter);
      await tester.pumpAndSettle();
    }
  }

  /// A click on the board, which every platform takes the focus from a text
  /// field for when it is a mouse's.
  Future<void> clickBoard(WidgetTester tester) async {
    await tester.tap(find.byType(BoardView), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  const refused = 'That move is not legal here.';

  /// Longer than F waits for the next letter of a move.
  const aWhile = Duration(milliseconds: 500);

  testWidgets('on Train a new move is not added to the repertoire; a '
      'new analysis tab takes it', (tester) async {
    await openKid(tester);
    final original = kidOnDisk();
    w.requests.toTrain();
    await tester.pumpAndSettle();
    final at = w.session.cursor.value;

    w.session.playMove('g8f6');
    await tester.pumpAndSettle();
    await w.saver.flush();
    expect(kidOnDisk(), original);
    expect(w.session.cursor.value, at);
    expect(w.session.refusedEdit, isA<FileOnlyFollowed>());

    await w.requests.analysis.newAnalysisBoard();
    await tester.pumpAndSettle();
    expect(w.session.isScratch, isTrue);
    w.session.playMove('g8f6');
    await tester.pumpAndSettle();
    expect(w.session.tree!.nodeAt(w.session.cursor.value)?.san, 'Nf6');
    await w.saver.flush();
    expect(kidOnDisk(), original);

    w.requests.offTrain();
    await tester.pumpAndSettle();
    expect(w.session.handEdits, HandEdits.edit);
  });

  group('on a chapter', () {
    testWidgets('what is typed into the Expectimax settings is no move', (
      tester,
    ) async {
      await openKid(tester);
      await tester.tap(find.text('Expectimax'));
      await tester.pumpAndSettle();
      final file = kidOnDisk();
      final moves = tester.widget<MoveField>(find.byType(MoveField)).entry;
      final boxes = {
        for (final name in ['Moves compared', 'Opponent rating', 'Depth'])
          find.byWidgetPredicate((w) => w is SearchNumberBox && w.name == name):
              name == 'Opponent rating' ? '2000' : '8',
        // The settings are built anew at `tw`, under the box being typed in.
        find.byType(ChoiceField): 'twic',
      };
      for (final MapEntry(key: box, value: text) in boxes.entries) {
        final typed = find.descendant(
          of: box,
          matching: find.byType(TextField),
        );
        await tester.tap(typed);
        await tester.pumpAndSettle();
        for (var i = 1; i <= text.length; i++) {
          await press(tester, text[i - 1]);
          tester.testTextInput.enterText(text.substring(0, i));
          await tester.pump();
          final field = tester.widget<TextField>(typed);
          expect(field.focusNode!.hasFocus, isTrue);
          expect(field.controller!.text, text.substring(0, i));
          expect(moves.open.value, isFalse);
        }
      }
      await tester.pumpAndSettle();
      final now = w.settings.value;
      expect(now.expectimax.rootMoves, 8);
      expect(now.opponentElo, 2000);
      expect(now.expectimax.depth, 8);
      expect(now.expectimax.replies, ReplySource.twic);
      expect(w.session.cursor.value, const NodePath.root());
      expect(kidOnDisk(), file);
    });

    testWidgets('a move\'s first letter brings its box up, and the move is '
        'played into the chapter the moment it is named', (tester) async {
      await openKid(tester);
      expect(words(tester), isNull);
      await type(tester, 'N');
      expect(words(tester), 'N');
      expect(
        w.session.cursor.value,
        const NodePath.root(),
        reason: 'which knight?',
      );
      await type(tester, 'f6');
      expect(w.session.cursor.currentMove?.san, 'Nf6');
      expect(kidOnDisk(), contains('Nf6'), reason: 'saved');
      expect(words(tester), isNull, reason: 'played, so out of the way');
      await type(tester, 'd4');
      expect(w.session.cursor.currentMove?.san, 'd4');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(w.session.cursor.currentMove?.san, 'Nf6', reason: 'keys are back');
    });

    testWidgets('a move the chapter holds is followed, not written again', (
      tester,
    ) async {
      await openKid(tester);
      final before = kidOnDisk();
      await type(tester, 'c5');
      expect(w.session.cursor.value, NodePath.of([0]));
      expect(kidOnDisk(), before);
    });

    testWidgets('a move typed before the board shows the one before it is '
        'played too', (tester) async {
      await openKid(tester);
      await press(tester, 'c5Nf3');
      await tester.pumpAndSettle();
      expect(w.session.cursor.currentMove?.san, 'Nf3');
      expect(words(tester), isNull);
    });

    testWidgets('Enter plays the one move the words leave, and asks for more '
        'when they leave several', (tester) async {
      await openKid(tester);
      await type(tester, 'N');
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('Specify the full move, such as Ngf3.'), findsOneWidget);
      await type(tester, 'h');
      expect(w.session.cursor.value, const NodePath.root());
      await key(tester, LogicalKeyboardKey.enter);
      expect(w.session.cursor.currentMove?.san, 'Nh6');
      expect(words(tester), isNull);
    });

    testWidgets('words no move is written as say so, are never played, and '
        'can be put right', (tester) async {
      await openKid(tester);
      await type(tester, 'Ke7');
      expect(find.text(refused), findsOneWidget);
      await key(tester, LogicalKeyboardKey.enter);
      expect(w.session.cursor.value, const NodePath.root());
      expect(find.byType(Dialog), findsNothing);
      expect(words(tester), 'Ke7', reason: 'left to be put right');
      await tester.enterText(field, 'Nf');
      await tester.pumpAndSettle();
      expect(find.text(refused), findsNothing);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(words(tester), isNull, reason: 'nothing left to say');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Esc puts the box away and gives the keys back', (
      tester,
    ) async {
      await openKid(tester);
      await type(tester, 'Nf');
      expect(words(tester), 'Nf');
      expect(w.session.flipped, isFalse, reason: 'the words have the keys');
      await key(tester, LogicalKeyboardKey.escape);
      expect(words(tester), isNull);
      await type(tester, 'f');
      await tester.pump(aWhile);
      expect(w.session.flipped, isTrue, reason: 'the keys are back');
      expect(words(tester), isNull);
    });

    testWidgets('F flips the board, and is the f pawn\'s when its move '
        'follows', (tester) async {
      await openKid(tester);
      await type(tester, 'f');
      await tester.pump(aWhile);
      expect(w.session.flipped, isTrue);
      await type(tester, 'e5');
      expect(w.session.flipped, isTrue, reason: 'fe5 is no move here');
      expect(w.session.cursor.currentMove?.san, 'e5');
      await type(tester, 'f');
      await tester.pump(aWhile);
      expect(w.session.flipped, isFalse);
      await type(tester, 'f');
      await tester.pump(aWhile);
      expect(w.session.flipped, isTrue);
      await type(tester, '4');
      expect(w.session.cursor.currentMove?.san, 'f4');
      expect(w.session.flipped, isFalse, reason: 'that F was a letter');
    });

    testWidgets('an f pawn\'s move typed at a normal pace never turns the '
        'board; another key after F turns it first', (tester) async {
      await openKid(tester);
      await type(tester, 'e5');
      final turned = <bool>[];
      void look() => turned.add(w.session.flipped);
      w.session.anyChange.addListener(look);
      await press(tester, 'f');
      await tester.pump(const Duration(milliseconds: 250));
      await type(tester, '4');
      await tester.pump(aWhile);
      w.session.anyChange.removeListener(look);
      expect(w.session.cursor.currentMove?.san, 'f4');
      expect(turned, everyElement(isFalse));

      await press(tester, 'f');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(w.session.flipped, isTrue);
      expect(w.session.cursor.currentMove?.san, 'e5');
      await tester.pump(aWhile);
      expect(w.session.flipped, isTrue, reason: 'once');
    });

    testWidgets('F held down flips the board once', (tester) async {
      await openKid(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF, character: 'f');
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(
          LogicalKeyboardKey.keyF,
          character: 'f',
        );
        await tester.pump(aWhile);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.pump(aWhile);
      expect(w.session.flipped, isTrue);
      expect(words(tester), isNull);
    });

    testWidgets('Tab goes to the move box, where F is a letter and the '
        'arrows still step', (tester) async {
      await openKid(tester);
      await key(tester, LogicalKeyboardKey.tab);
      expect(words(tester), '');
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.tab);
      expect(words(tester), '', reason: 'still there, nothing to say');
      expect(find.text('Specify the full move, such as Ngf3.'), findsNothing);
      await type(tester, 'f');
      await tester.pump(aWhile);
      expect(words(tester), 'f');
      expect(w.session.flipped, isFalse);
      await type(tester, '5');
      expect(w.session.cursor.currentMove?.san, 'f5');
      expect(words(tester), isNull);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(w.session.cursor.value, const NodePath.root());
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.escape);
      expect(words(tester), isNull);
    });

    testWidgets('Tab goes to the move box from a note, which keeps its words, '
        'and from a search to the next control', (tester) async {
      await openKid(tester);
      final note = find.descendant(
        of: find.byType(CommentField),
        matching: find.byType(TextField),
      );
      await tester.tap(note.first);
      await tester.pumpAndSettle();
      await tester.enterText(note.first, 'Black fights for e4');
      await key(tester, LogicalKeyboardKey.tab);
      expect(words(tester), '');
      await type(tester, 'c5');
      expect(w.session.cursor.currentMove?.san, 'c5');
      await w.saver.flush();
      expect(kidOnDisk(), contains('Black fights for e4'));

      final search = find.descendant(
        of: find.byType(SearchField),
        matching: find.byType(TextField),
      );
      await tester.tap(search.first);
      await tester.pumpAndSettle();
      await key(tester, LogicalKeyboardKey.tab);
      expect(words(tester), isNull);
    });

    testWidgets('a press on the board puts the box away and is the board\'s', (
      tester,
    ) async {
      await openKid(tester);
      await type(tester, 'N');
      await clickBoard(tester);
      expect(words(tester), isNull);
      await type(tester, 'c5');
      expect(w.session.cursor.value, NodePath.of([0]));
    });

    testWidgets('letters typed in a note, a search or a dialog are no move; '
        'back on the board they are', (tester) async {
      await openKid(tester);
      final note = find.descendant(
        of: find.byType(CommentField),
        matching: find.byType(TextField),
      );
      final search = find.descendant(
        of: find.byType(SearchField),
        matching: find.byType(TextField),
      );
      for (final box in [note, search]) {
        await tester.tap(box.first);
        await tester.pumpAndSettle();
        await type(tester, 'Nf6 c5');
        expect(words(tester), isNull);
        expect(w.session.cursor.value, const NodePath.root());
        await clickBoard(tester);
        await type(tester, 'c5');
        expect(w.session.cursor.value, NodePath.of([0]), reason: '$box');
        await key(tester, LogicalKeyboardKey.home);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await type(tester, 'c5');
      expect(w.session.cursor.value, const NodePath.root());
      await key(tester, LogicalKeyboardKey.escape);
      if (find.byType(Dialog).evaluate().isNotEmpty) {
        await key(tester, LogicalKeyboardKey.escape);
      }
      expect(find.byType(Dialog), findsNothing);
      await type(tester, 'c5');
      expect(w.session.cursor.value, NodePath.of([0]));
    });

    testWidgets('moves typed faster than the board shows them are each read '
        'where they are played', (tester) async {
      await openKid(tester);
      await type(tester, 'd5');
      await key(tester, LogicalKeyboardKey.home);
      // Both sides have a move written Nd5 here, so the second is only the
      // knight of the side to move once the first is on the board.
      await press(tester, 'Nf6Nc3Nd5Nxd5');
      await tester.pumpAndSettle();
      expect(w.session.cursor.currentMove?.san, 'Nxd5');
      expect(words(tester), isNull);
      expect(w.session.flipped, isFalse);
    });

    testWidgets('an f pawn\'s move typed before the board shows the one '
        'before it is that move, and the board is not left turned', (
      tester,
    ) async {
      await openKid(tester);
      await press(tester, 'c5f4');
      await tester.pumpAndSettle();
      expect(w.session.cursor.currentMove?.san, 'f4');
      expect(w.session.flipped, isFalse);
    });

    testWidgets('Enter right after a typed move ends it and does nothing '
        'else', (tester) async {
      await openKid(tester);
      await type(tester, 'c5');
      await type(tester, 'd4');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      await type(tester, 'a3');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      // At the move before the variations: c5 has them after it.
      await type(tester, 'c5');
      final at = w.session.cursor.value;
      expect(w.session.tree!.nodeAt(at)!.children.length, greaterThan(1));
      await key(tester, LogicalKeyboardKey.enter);
      expect(w.session.cursor.value, at, reason: 'the Enter was the move\'s');
      await key(tester, LogicalKeyboardKey.enter);
      expect(w.session.cursor.value, isNot(at), reason: 'this one is not');
    });

    testWidgets('leaving the window with a move half typed and coming back '
        'finds the words and the keys', (tester) async {
      await openKid(tester);
      await type(tester, 'N');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pumpAndSettle();
      }
      await type(tester, 'f6');
      expect(w.session.cursor.currentMove?.san, 'Nf6');
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(w.session.cursor.value, const NodePath.root());
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('the box has a name for a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await openKid(tester);
      await type(tester, 'N');
      final data = tester.getSemantics(field).getSemanticsData();
      expect(data.label, contains('Typed move'));
      expect(data.value, 'N');
      expect(data.flagsCollection.isTextField, isTrue);
      handle.dispose();
    });

    testWidgets('a menu that was open leaves the keys to the board', (
      tester,
    ) async {
      await openKid(tester);
      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      await type(tester, 'c5');
      expect(w.session.cursor.value, const NodePath.root());
      await key(tester, LogicalKeyboardKey.escape);
      await type(tester, 'c5');
      expect(w.session.cursor.value, NodePath.of([0]));
    });
  });

  testWidgets('a new training board clears notation refused on the document', (
    tester,
  ) async {
    await openKid(tester);
    await type(tester, 'Ke7');
    expect(find.text(refused), findsOneWidget);
    w.requests.toTrain();
    await tester.pumpAndSettle();
    w.lineTrainer.learn();
    await tester.pumpAndSettle();
    expect(words(tester), isNull);
    expect(find.text(refused), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('words refused in one position are gone in the next', (
    tester,
  ) async {
    await openKid(tester);
    await type(tester, 'Ke7');
    expect(find.text(refused), findsOneWidget);
    w.session.cursor.forward();
    await tester.pumpAndSettle();
    expect(words(tester), isNull);
    expect(find.text(refused), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on the analysis board a typed move is taken back by Ctrl+Z', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.analysis.newAnalysisBoard();
    await tester.pumpAndSettle();
    expect(w.session.isScratch, isTrue);
    await type(tester, 'e2e4');
    expect(w.session.cursor.currentMove?.san, 'e4');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(w.session.tree?.children, isEmpty);
  });

  testWidgets('a typed f pawn\'s move is played on the analysis board the '
      'way up it was, which its file keeps', (tester) async {
    await w.pumpShell(tester);
    await w.requests.analysis.newAnalysisBoard();
    await tester.pumpAndSettle();
    final side = w.session.orientation;
    final playedOn = <Object>[];
    void look() {
      if (w.session.cursor.currentMove?.san == 'f4') {
        playedOn.add(w.session.orientation);
      }
    }

    w.session.anyChange.addListener(look);
    await type(tester, 'f4');
    w.session.anyChange.removeListener(look);
    expect(playedOn, isNotEmpty);
    expect(playedOn, everyElement(side));
  });

  testWidgets('on a puzzle a typed move is judged as the board judges it, '
      'and nothing is written into the set', (tester) async {
    await w.pumpShell(tester);
    w.requests.toPuzzles();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play 4 puzzles'));
    await tester.pumpAndSettle();
    expect(find.text('Black to play · 2 moves'), findsOneWidget);
    await type(tester, 'd5');
    expect(find.text('Incorrect — d5 is not it.'), findsOneWidget);
    await type(tester, 'e5');
    expect(find.text('Correct! (1/2)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(w.session.cursor.currentMove?.san, 'Nf3', reason: 'the reply came');
    expect(w.session.tree?.children.map((move) => move.san), ['e5']);
  });

  testWidgets('a Space typed after a move on a puzzle does not give the '
      'answer away; the next one does', (tester) async {
    await w.pumpShell(tester);
    w.requests.toPuzzles();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play 4 puzzles'));
    await tester.pumpAndSettle();
    await type(tester, 'd5');
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Incorrect — d5 is not it.'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Incorrect — d5 is not it.'), findsNothing);
  });

  testWidgets('in a Train drill a click on the board puts the box away and '
      'the lesson has its keys again', (tester) async {
    await openKid(tester);
    w.requests.toTrain();
    await tester.pumpAndSettle();
    w.lineTrainer.learn();
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Your move'), findsOneWidget);
    final lesson = FocusManager.instance.primaryFocus;
    expect(lesson?.debugLabel, 'lesson');
    await type(tester, 'c');
    expect(words(tester), 'c');
    await clickBoard(tester);
    expect(words(tester), isNull);
    expect(FocusManager.instance.primaryFocus, lesson);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('in a Train drill a letter typed on the lesson starts the '
      'move, which is graded; the lesson then has the keys again', (
    tester,
  ) async {
    await openKid(tester);
    if (find.text('Train').evaluate().isEmpty) {
      await tester.tap(find.byTooltip('Open tools and arrange panes').first);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Train'));
    await tester.pumpAndSettle();
    w.lineTrainer.learn();
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Your move'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.keyC);
    expect(words(tester), 'c');
    // The rest is typed into the box, after the letter that opened it.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5, character: '5');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final attempt = w.progress.attempts.single;
    expect(attempt.played, 'c5');
    expect(attempt.correct, isTrue);
    expect(words(tester), isNull, reason: 'the lesson has the keys');
    // On a desktop a field selects its words as the focus comes, and the
    // second letter would replace the first.
  }, variant: TargetPlatformVariant.desktop());
}
