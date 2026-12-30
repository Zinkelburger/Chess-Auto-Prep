import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

void main() {
  late SessionFixture fixture;
  final sicilian = NodePath.of([0]);

  setUp(() async => fixture = await openSession(blackChapter));

  tearDown(() => fixture.dispose());

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              CommentField(session: fixture.session),
              // Something else to give the focus to, as the move list does.
              const TextField(key: Key('elsewhere')),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> blur(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('elsewhere')));
    await tester.pump();
  }

  testWidgets('shows the words of the move under the cursor, not its tokens', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    expect(find.text('The Sicilian'), findsOneWidget);
    expect(find.textContaining('[%eval'), findsNothing);
  });

  testWidgets('what is typed is written when the field loses the focus', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'Our Sicilian');
    await blur(tester);
    await tester.pumpAndSettle();
    expect(fixture.onDisk, contains('{Our Sicilian [%eval 0.30]}'));
  });

  testWidgets('clearing a shared move note preserves the other game’s note', (
    tester,
  ) async {
    fixture.dispose();
    fixture = await openSession(
      '[Event "A"]\n[Result "*"]\n\n1. d4 d5 {first} 2. c4 *\n\n'
      '[Event "B"]\n[Result "*"]\n\n1. d4 d5 {second} 2. Nf3 *\n',
    );
    final d5 = NodePath.of([0, 0]);
    fixture.session.cursor.goTo(d5);
    await pump(tester);
    expect(find.text('first'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(fixture.session.commentAt(d5), 'second');

    await blur(tester);
    await tester.pumpAndSettle();
    expect(fixture.onDisk, isNot(contains('{first}')));
    expect(fixture.onDisk, contains('d5 {second} 2. Nf3'));
  });

  testWidgets('words typed are written when the panel goes away', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'Our Sicilian');
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    await tester.pumpAndSettle();
    expect(fixture.session.commentAt(sicilian), 'Our Sicilian [%eval 0.30]');
    expect(fixture.onDisk, contains('{Our Sicilian [%eval 0.30]}'));
  });

  testWidgets('words written as the field goes reach what still shows the '
      'document', (tester) async {
    fixture.session.cursor.goTo(sicilian);
    final open = ValueNotifier(true);
    addTearDown(open.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ListenableBuilder(
                listenable: fixture.session,
                builder: (_, _) =>
                    Text('now: ${fixture.session.commentAt(sicilian)}'),
              ),
              ValueListenableBuilder(
                valueListenable: open,
                builder: (_, shown, _) => shown
                    ? CommentField(session: fixture.session)
                    : const SizedBox(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Our Sicilian');
    open.value = false;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('now: Our Sicilian [%eval 0.30]'), findsOneWidget);
  });

  testWidgets('words written as the field turns to another document reach what '
      'still shows the first', (tester) async {
    final other = await openSession(blackChapter);
    addTearDown(other.dispose);
    fixture.session.cursor.goTo(sicilian);
    final shown = ValueNotifier(fixture.session);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ListenableBuilder(
                listenable: fixture.session,
                builder: (_, _) =>
                    Text('now: ${fixture.session.commentAt(sicilian)}'),
              ),
              ValueListenableBuilder(
                valueListenable: shown,
                builder: (_, session, _) => CommentField(session: session),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Our Sicilian');
    shown.value = other.session;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('now: Our Sicilian [%eval 0.30]'), findsOneWidget);
    expect(other.session.commentAt(sicilian), isNot(contains('Our')));
  });

  testWidgets('the lines the user broke stay broken', (tester) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'One\nTwo');
    await blur(tester);
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.controller.text, 'One\nTwo');
    expect(fixture.session.commentAt(sicilian), 'One\nTwo [%eval 0.30]');

    await tester.enterText(find.byType(TextField).first, 'One Two');
    await blur(tester);
    await tester.pumpAndSettle();
    expect(fixture.onDisk, contains('{One Two [%eval 0.30]}'));
  });

  testWidgets('the words follow the cursor', (tester) async {
    await pump(tester);
    expect(find.text('The Sicilian'), findsNothing);
    fixture.session.cursor.goTo(sicilian);
    await tester.pump();
    expect(find.text('The Sicilian'), findsOneWidget);
    fixture.session.cursor.goTo(NodePath.of([0, 1])); // 2. Nc3 {Closed}
    await tester.pump();
    expect(find.text('Closed'), findsOneWidget);
  });

  testWidgets('words typed under one move do not land on another', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'Mine');
    fixture.session.cursor.goTo(NodePath.of([0, 1]));
    await tester.pump();
    await blur(tester);
    await tester.pumpAndSettle();
    expect(fixture.session.commentAt(sicilian), 'Mine [%eval 0.30]');
    expect(fixture.session.commentAt(NodePath.of([0, 1])), 'Closed');
  });

  testWidgets('a note the session refuses stays in the field', (tester) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'a } b');
    await blur(tester);
    await tester.pumpAndSettle();
    expect(fixture.session.refusedEdit, isA<WordsRefused>());
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.controller.text, 'a } b', reason: 'to be put right');
    // Nor does the next thing the session says take them away.
    fixture.session.flip();
    await tester.pump();
    expect(field.controller.text, 'a } b');
    expect(fixture.onDisk, blackChapter);
  });

  testWidgets('a note refused as the cursor moves on is asked for once, and '
      'the field follows the cursor', (tester) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'a } b');
    fixture.session.cursor.goTo(NodePath.of([0, 1])); // 2. Nc3 {Closed}
    await tester.pump();
    expect(fixture.session.refusedEdit, isA<WordsRefused>());
    expect(find.text('Closed'), findsOneWidget);
    expect(fixture.onDisk, blackChapter);
  });

  testWidgets('refused words are there again on their move until they are put '
      'right or taken back', (tester) async {
    final closed = NodePath.of([0, 1]);
    String shown() => tester
        .widget<EditableText>(find.byType(EditableText).first)
        .controller
        .text;
    Future<void> goTo(NodePath at) async {
      fixture.session.cursor.goTo(at);
      await tester.pump();
    }

    await goTo(sicilian);
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'a } b');
    await goTo(closed);
    await goTo(sicilian);
    expect(shown(), 'a } b');
    expect(fixture.session.refusedEdit, isA<WordsRefused>());
    // The panel gone and back, as when another tab of the pane is up.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
    await pump(tester);
    expect(shown(), 'a } b');

    await tester.enterText(find.byType(TextField).first, 'The Sicilian');
    await blur(tester);
    expect(fixture.session.refusedEdit, isNull);
    expect(fixture.onDisk, blackChapter);
    await goTo(closed);
    await goTo(sicilian);
    expect(shown(), 'The Sicilian');

    await tester.enterText(find.byType(TextField).first, 'a } b');
    await goTo(closed);
    await goTo(sicilian);
    await tester.enterText(find.byType(TextField).first, 'a b');
    await goTo(closed);
    expect(fixture.onDisk, contains('{a b [%eval 0.30]}'));
    await goTo(sicilian);
    expect(shown(), 'a b');
  });

  group('when another document goes up while words are in the field', () {
    Future<SessionFixture> gamesOf(WidgetTester tester, String text) async {
      final games = await openSession(text, name: 'Games');
      addTearDown(games.dispose);
      await games.session.open(games.ref, game: 0);
      games.session.cursor.goTo(NodePath.of([0]));
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(body: CommentField(session: games.session)),
        ),
      );
      await tester.pump();
      return games;
    }

    testWidgets('they go into the game they were typed for', (tester) async {
      final games = await gamesOf(tester, _twoGames);
      await tester.enterText(find.byType(TextField).first, 'for the first');
      games.session.showGame(1); // a viewer moving on; the field has focus
      await tester.pumpAndSettle();
      expect(games.onDisk, contains('1. e4 {for the first} e5 *'));
      expect(games.onDisk, contains('1. d4 d5 *'));
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(
        field.controller.text,
        isEmpty,
        reason: 'the second game has none',
      );
    });

    testWidgets('they go into the file they were typed for', (tester) async {
      final other = chapterRef('KID', 'Other');
      fixture.store.documents[other] = Opened(
        whiteChapter,
        scriptedRevision(whiteChapter),
      );
      fixture.session.cursor.goTo(sicilian);
      await pump(tester);
      await tester.enterText(find.byType(TextField).first, 'Mine');
      await fixture.session.open(other);
      await tester.pumpAndSettle();
      expect(fixture.onDisk, contains('{Mine [%eval 0.30]}'));
      expect(
        (fixture.store.documents[other]! as Opened).text,
        whiteChapter,
        reason: 'nothing typed for one file lands in the next',
      );
    });

    testWidgets('words the one they were typed for would not take never go '
        'into the next', (tester) async {
      final games = await gamesOf(tester, _brokenThenWhole);
      await tester.enterText(find.byType(TextField).first, 'mine');
      games.session.showGame(1);
      await tester.pumpAndSettle();
      expect(games.onDisk, _brokenThenWhole, reason: 'nothing was written');
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.controller.text, isNot('mine'));
      expect(games.session.refusedEdit, isA<LineNotWhole>());
      games.session.showGame(0);
      games.session.cursor.goTo(NodePath.of([0]));
      await tester.pumpAndSettle();
      final back = tester.widget<EditableText>(find.byType(EditableText));
      expect(back.controller.text, 'mine', reason: 'still the user’s');
    });
  });

  testWidgets('with nothing open the field takes no words', (tester) async {
    final empty = await openSession('// Color: White\n');
    addTearDown(empty.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(body: CommentField(session: empty.session)),
      ),
    );
    expect(find.text('About this chapter'), findsNothing);
  });

  testWidgets('as a page, shows the note the file wrote before the move, read '
      'only; under the moves, which have it, not', (tester) async {
    fixture.dispose();
    fixture = await openSession(introducedChapter);
    // 1. d4, then its variation 1. c4, which the note introduces.
    fixture.session.cursor.goTo(NodePath.of([1]));
    await pump(tester);
    expect(find.text('Before this move'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: CommentField(session: fixture.session, search: true),
        ),
      ),
    );
    expect(find.text('Before this move'), findsOneWidget);
    expect(find.text('A sideline.'), findsOneWidget);
    expect(find.text('[%eval 0.05]'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      isEmpty,
      reason: 'the field still edits the comment after the move',
    );
  });

  testWidgets('a note asked for has the caret, whether its box is there yet '
      'or not', (tester) async {
    bool typing() => tester
        .widget<TextField>(find.byType(TextField).first)
        .focusNode!
        .hasFocus;
    final cursor = fixture.session.cursor
      ..goTo(sicilian)
      ..noteAsked.value = sicilian;
    await pump(tester);
    await tester.pump();
    expect(typing(), isTrue);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    cursor.noteAsked.value = sicilian;
    await tester.pumpAndSettle();
    expect(typing(), isTrue);
    expect(cursor.noteAsked.value, isNull);
    // The board went elsewhere before the box took the keys.
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    cursor
      ..noteAsked.value = sicilian
      ..goTo(const NodePath.root());
    await tester.pumpAndSettle();
    expect(typing(), isFalse);
  });

  group('the caret', () {
    TextEditingController words(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField).first).controller!;

    testWidgets('is where it was when the window comes back', (tester) async {
      fixture.session.cursor.goTo(sicilian);
      await pump(tester);
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      words(tester).selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pumpAndSettle();
      }
      expect(words(tester).selection.baseOffset, 3);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('goes where refused words, which are on screen, are clicked', (
      tester,
    ) async {
      fixture.session.cursor.goTo(sicilian);
      await pump(tester);
      await tester.enterText(find.byType(TextField).first, 'a } b and more');
      await blur(tester);
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getTopLeft(find.byType(EditableText).first) + const Offset(1, 8),
      );
      await tester.pumpAndSettle();
      expect(words(tester).selection.baseOffset, 0);
    }, variant: TargetPlatformVariant.desktop());
  });

  group('undoing in the box', () {
    final closed = NodePath.of([0, 1]);
    const typed = Duration(seconds: 1); // what the box takes as one change
    Future<void> undo(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(typed);
    }

    String shown(WidgetTester tester) => tester
        .widget<EditableText>(find.byType(EditableText).first)
        .controller
        .text;

    for (final (how, wait) in [
      ('', typed),
      (' left while typing', Duration.zero),
    ]) {
      testWidgets('never brings back the words of a move$how', (tester) async {
        fixture.session.cursor.goTo(sicilian);
        await pump(tester);
        await tester.enterText(find.byType(TextField).first, 'Mine');
        await tester.pump(wait);
        // Clicked in the moves: the box keeps the keys.
        fixture.session.cursor.goTo(closed);
        await tester.pump();
        await tester.pump(wait);
        await undo(tester);
        expect(shown(tester), 'Closed');
        await blur(tester);
        await tester.pumpAndSettle();
        expect(fixture.session.commentAt(closed), 'Closed');
        expect(fixture.session.commentAt(sicilian), 'Mine [%eval 0.30]');
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    }

    testWidgets('goes back to the words the note had', (tester) async {
      fixture.session.cursor.goTo(sicilian);
      await pump(tester);
      await tester.tap(find.byType(TextField).first);
      await tester.pump(typed);
      fixture.session.cursor.goTo(closed);
      await tester.pump(typed);
      await tester.pump(typed);
      await tester.enterText(find.byType(TextField).first, 'Closed, slowly');
      await tester.pump(typed);
      await undo(tester);
      expect(shown(tester), 'Closed');
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  testWidgets('a note asked for on a move since left is not asked for when it '
      'is gone back to', (tester) async {
    fixture.session.cursor
      ..goTo(sicilian)
      ..noteAsked.value = sicilian
      ..goTo(const NodePath.root())
      ..goTo(sicilian);
    await pump(tester);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.focusNode!.hasFocus, isFalse);
  });

  testWidgets('a box that waits has no scrollbar for the words it hides', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    fixture.session.setComment(sicilian, 'Words. ' * 60);
    await pump(tester);
    double? bar() => ScrollbarTheme.of(
      tester.element(find.byType(TextField).first),
    ).thickness?.resolve({});
    expect(bar(), 0);
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(bar(), isNot(0));
  });

  testWidgets('has no such label for a move nothing introduces', (
    tester,
  ) async {
    fixture.session.cursor.goTo(sicilian);
    await pump(tester);
    expect(find.text('Before this move'), findsNothing);
  });
}

/// Two games of a file read one at a time, as a viewer or a study reads it.
const _twoGames = '''
[Event "First"]
[Result "*"]

1. e4 e5 *

[Event "Second"]
[Result "*"]

1. d4 d5 *
''';

/// The same, the first stopped by `--`, a null move this reader cannot play:
/// it is not read whole, so no edit may write it.
const _brokenThenWhole = '''
[Event "First"]
[Result "*"]

1. e4 e5 -- 2. Nf3 *

[Event "Second"]
[Result "*"]

1. d4 d5 *
''';

/// A chapter whose variation is introduced by a note written before its
/// first move.
const introducedChapter = '''
// Color: White

[Event "Introduced"]
[Result "*"]

1. d4 ({A sideline. [%eval 0.05]} 1. c4 e5) 1... d5 *
''';
