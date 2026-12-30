import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart' show Opened;
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/document/session_results.dart';
import 'package:chess_auto_prep/workspace/reading/line_frame.dart';
import 'package:chess_auto_prep/workspace/reading/move_tree_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

/// A chapter whose introduction and whose first move both carry the tokens
/// an engine pass leaves behind.
const annotatedChapter = '''
// Color: White

[Event "Annotated"]
[Result "*"]

{Play the Exchange. [%eval 0.21]} 1. d4 ({A sideline. [%eval 0.05]} 1. c4 e5) 1... d5 {[%clk 0:29:41] Our move.} *
''';

/// [onAnnotate] adds `Comment this move` to the menu, as the workspace does.
Future<void> pumpTree(
  WidgetTester tester,
  SessionFixture fixture, {
  VoidCallback? onAnnotate,
}) async {
  await tester.binding.setSurfaceSize(const Size(400, 600));
  await tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: MoveTreeView(
          session: fixture.session,
          moveMenu: onAnnotate == null
              ? null
              : (path) => [
                  AppAction('Comment this move', () {
                    fixture.session.cursor.goTo(path);
                    onAnnotate();
                  }),
                ],
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Two lines from 1. e4 e5, the second holding a move no reader can play,
/// so it is not read whole and no edit may write it.
const brokenSecondLine = '''
// Color: White

[Event "Fine"]
[Result "*"]

1. e4 e5 2. Nf3 *

[Event "Broken"]
[Result "*"]

1. e4 e5 2. Qq9 *
''';

/// Two lines from 1. d4, the second of them a branch at the first move.
const twoLines = '''
// Color: White

[Event "Queen's"]
[Result "*"]

1. d4 d5 2. c4 *

[Event "Indian"]
[Result "*"]

1. d4 Nf6 *
''';

void main() {
  testWidgets('Shift+F10 opens the focused move menu', (tester) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);
    Focus.of(tester.element(find.textContaining('Nf6').first)).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('Copy line PGN'), findsOneWidget);
  });

  testWidgets('a move copies the line that leads to it, or its position', (
    tester,
  ) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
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
    await pumpTree(tester, fixture);

    await tester.longPress(find.textContaining('Nf6'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy line PGN'));
    await tester.pumpAndSettle();
    expect(copied, '1. d4 Nf6 *');

    await tester.longPress(find.textContaining('Nf6'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy FEN'));
    await tester.pumpAndSettle();
    expect(
      copied,
      startsWith('rnbqkb1r/pppppppp/5n2/8/3P4/8/PPP1PPPP/RNBQKBNR w'),
    );
  });

  testWidgets('a move menu cannot delete from a file opened while it was '
      'up', (tester) async {
    final fixture = await openSession('[Event "A"]\n\n1. e4 e5 2. Nf3 *\n');
    addTearDown(fixture.dispose);
    final other = chapterRef('KID', 'B');
    const text = '[Event "B"]\n\n1. d4 d5 2. c4 *\n';
    fixture.store.documents[other] = Opened(text, scriptedRevision(text));
    await pumpTree(tester, fixture);

    fixture.store.hold = true;
    final opening = fixture.session.open(other);
    await tester.pump();
    expect(fixture.store.waiting, 1);
    await tester.tap(find.textContaining('e5'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final delete = find.text('Delete from here');
    expect(delete, findsOneWidget);
    fixture.store.hold = false;
    fixture.store.releaseNext();
    expect(await opening, isA<DocumentOpened>());
    await tester.pumpAndSettle();
    if (delete.evaluate().isNotEmpty) {
      await tester.tap(delete);
      await tester.pumpAndSettle();
    }

    await fixture.saver.flush();
    expect(fixture.session.source, other);
    expect(fixture.session.tree!.mainLine.map((move) => move.san), [
      'd4',
      'd5',
      'c4',
    ]);
    expect((fixture.store.documents[other] as Opened).text, text);
  });

  testWidgets('Comment this move declines a path that now names another '
      'move', (tester) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    var opened = false;
    await pumpTree(tester, fixture, onAnnotate: () => opened = true);
    final path = NodePath.of([0, 1]);
    await tester.longPress(find.textContaining('Nf6'));
    await tester.pumpAndSettle();
    makeMainLine(fixture.session, path);
    await tester.pump();
    expect(fixture.session.tree!.nodeAt(path)?.san, 'd5');
    await tester.tap(find.text('Comment this move'));
    await tester.pumpAndSettle();
    expect(opened, isFalse);
  });

  testWidgets('Comment this move still works after a note lands on the '
      'move', (tester) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    final session = fixture.session;
    NodePath? editing;
    await pumpTree(
      tester,
      fixture,
      onAnnotate: () => editing = session.cursor.value,
    );
    final path = NodePath.of([0, 0, 0]);
    await tester.longPress(find.textContaining('c4'));
    await tester.pumpAndSettle();
    session.setComment(NodePath.of([0, 0]), 'Annotations landed');
    session.setGlyph(path, 2);
    await tester.pump();
    await tester.tap(find.text('Comment this move'));
    await tester.pumpAndSettle();
    expect(editing, path);
    expect(session.cursor.currentMove?.san, 'c4');
  });

  testWidgets('a move menu still acts after another game is renamed', (
    tester,
  ) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    await fixture.session.open(fixture.ref, game: 0);
    await pumpTree(tester, fixture);
    await tester.longPress(find.textContaining('c4'));
    await tester.pumpAndSettle();
    expect(renameLine(fixture.session, 1, 'Renamed'), isNull);
    await tester.pump();
    await tester.tap(find.text('Delete from here'));
    await tester.pumpAndSettle();
    expect(fixture.onDisk, contains('1. d4 d5 *'));
    expect(fixture.onDisk, contains('[Event "Renamed"]'));
  });

  testWidgets('a move with arrows offers to remove them; one without does '
      'not', (tester) async {
    final fixture = await openSession('''
// Color: White

[Event "Drawn"]
[Result "*"]

1. e4 {Hold d5. [%cal Ge4d5,Rf1c4]} 1... e5 *
''');
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);
    await tester.tap(find.text('1... e5'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Copy FEN'), findsOneWidget);
    expect(find.text('Remove shapes'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('e4'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove shapes'));
    await tester.pumpAndSettle();
    expect(fixture.onDisk, contains('1. e4 {Hold d5.}'));
  });

  testWidgets('a move offers what can be done to it, and does it', (
    tester,
  ) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);

    await tester.longPress(find.textContaining('Nf6'));
    await tester.pumpAndSettle();
    expect(find.text('Promote variation'), findsOneWidget);
    expect(find.text('Delete from here'), findsOneWidget);
    await tester.tap(find.text('Make main line'));
    await tester.pumpAndSettle();

    expect(fixture.session.tree!.children.first.children.first.san, 'Nf6');
    expect(
      fixture.onDisk.indexOf('[Event "Indian"]'),
      lessThan(fixture.onDisk.indexOf('[Event "Queen\'s"]')),
    );
  });

  testWidgets('the main line is bolder than its variations, and only where '
      'there is one, or a comment, to stand out from', (tester) async {
    final fixture = await openSession(annotatedChapter);
    addTearDown(fixture.dispose);
    FontWeight? weightOf(String san) {
      FontWeight? found;
      for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
        text.text.visitChildren((span) {
          if (span is TextSpan && span.text == san) {
            found = span.style?.fontWeight;
          }
          return true;
        });
      }
      return found;
    }

    await pumpTree(tester, fixture);
    expect(weightOf('d4'), FontWeight.w600);
    expect(weightOf('c4'), isNull);
    deleteFrom(fixture.session, NodePath.of([1]));
    await tester.pumpAndSettle();
    expect(find.textContaining('c4', findRichText: true), findsNothing);
    expect(weightOf('d4'), FontWeight.w600, reason: 'there are comments');
    final bare = await openSession('[Event "Bare"]\n\n1. d4 d5 *\n');
    addTearDown(bare.dispose);
    await pumpTree(tester, bare);
    expect(weightOf('d4'), isNull);
  });

  testWidgets('another heading over the same moves takes the place of the '
      'last one', (tester) async {
    final fixture = await openSession(annotatedChapter);
    addTearDown(fixture.dispose);
    Future<void> headed(String heading) => tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: MoveTreeView(session: fixture.session, heading: Text(heading)),
        ),
      ),
    );
    await headed('Viewer');
    await tester.pump();
    await headed('Study');
    expect(find.text('Study'), findsOneWidget);
    expect(find.text('Viewer'), findsNothing);
    fixture.session.cursor.forward();
    await tester.pump();
    expect(find.text('Study'), findsOneWidget);
  });

  testWidgets('with no moves, a heading taller than the pane scrolls', (
    tester,
  ) async {
    final fixture = await openSession('[Event "Empty"]\n\n*\n');
    addTearDown(fixture.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(400, 60));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: MoveTreeView(
            session: fixture.session,
            heading: const SizedBox(height: 80, child: Text('Title')),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('No moves'), 40);
    expect(find.text('No moves').hitTestable(), findsOneWidget);
  });

  testWidgets('the menu opens where the move was right-clicked, and no move '
      'carries a menu of its own', (tester) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);
    expect(find.byType(MenuAnchor), findsNothing);

    for (final move in ['Nf6', 'c4']) {
      final at = tester.getCenter(find.textContaining(move));
      await tester.tapAt(at, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      // Its first entry, inside the menu's own padding.
      final entry = tester.getTopLeft(
        find.widgetWithText(PopupMenuItem<VoidCallback>, 'Promote variation'),
      );
      expect(entry.dy - at.dy, inInclusiveRange(0, 32), reason: move);
      expect(entry.dx - at.dx, inInclusiveRange(0, 32), reason: move);
      // A click anywhere else puts it away.
      await tester.tapAt(const Offset(390, 590));
      await tester.pumpAndSettle();
      expect(find.text('Promote variation'), findsNothing);
    }
  });

  testWidgets('deleting from a move takes it off the screen quietly and undo '
      'puts it back', (tester) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);

    await tester.longPress(find.textContaining('c4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete from here'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(MoveTreeView),
        matching: find.textContaining('c4'),
      ),
      findsNothing,
    );
    expect(fixture.onDisk, contains('1. d4 d5 *'));
    expect(find.byType(SnackBar), findsNothing);

    await fixture.session.undo();
    await tester.pumpAndSettle();

    expect(fixture.onDisk, twoLines);
  });

  testWidgets('a delete that was refused says why', (tester) async {
    final fixture = await openSession(brokenSecondLine);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);

    await tester.longPress(find.textContaining('e5'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete from here'));
    await tester.pumpAndSettle();

    expect(fixture.session.refusedEdit, isA<EditNotWritten>());
  });

  testWidgets('shows the introduction without its machine tokens', (
    tester,
  ) async {
    final fixture = await openSession(annotatedChapter);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);

    expect(find.text('Play the Exchange.'), findsOneWidget);
    expect(find.text('Our move.'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data ?? '').contains('[%'),
      ),
      findsNothing,
      reason: 'engine tokens belong to the move, not to the reader',
    );
  });

  testWidgets('reads a note the file wrote before a move before it', (
    tester,
  ) async {
    final fixture = await openSession(annotatedChapter);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);

    expect(find.textContaining('A sideline.'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('1. c4')).dx,
      greaterThan(tester.getTopLeft(find.text('1. d4')).dx + 100),
      reason: 'the note is read before it, on the same line',
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data ?? '').contains('[%'),
      ),
      findsNothing,
    );
  });

  testWidgets('another game of the file starts at the top of the list', (
    tester,
  ) async {
    // Two games, each with a long note on every move, so the list scrolls.
    final note = List.filled(40, 'words').join(' ');
    String game(String event) =>
        '[Event "$event"]\n[Result "*"]\n\n'
        '1. e4 {$note} e5 {$note} 2. Nf3 {$note} Nc6 {$note} '
        '3. Bb5 {$note} a6 {$note} 4. Ba4 {$note} Nf6 {$note} *\n';
    final fixture = await openSession('${game('One')}\n${game('Two')}');
    addTearDown(fixture.dispose);
    await fixture.session.open(fixture.ref, game: 0);
    await pumpTree(tester, fixture);

    final list = find.byType(Scrollable).first;
    ScrollPosition position() => tester.state<ScrollableState>(list).position;
    position().jumpTo(position().maxScrollExtent);
    await tester.pump();
    expect(position().pixels, greaterThan(0));

    fixture.session.showGame(1);
    await tester.pumpAndSettle();
    expect(position().pixels, 0);
  });

  group('a game of hundreds of variations', () {
    // Fourteen answers to each of sixty moves: the first is far from the last.
    final replies = [
      for (final from in ['a', 'b', 'c', 'd', 'e', 'f', 'g'])
        for (final to in ['5', '6']) '$from$to',
    ];
    String variations(int move) => [
      for (final (n, reply) in replies.indexed)
        '($move... $reply {Answer ${move * 100 + n}})',
    ].join(' ');
    // White shuffles a knight and Black another, which no reply hinders.
    final moves = [
      for (var move = 1; move <= 60; move++)
        '$move. ${move.isOdd ? 'Nf3' : 'Ng1'} '
            '${move.isOdd ? 'Nh6' : 'Ng8'} ${variations(move)}',
    ].join(' ');
    final game = '[Event "Wide"]\n[Result "*"]\n\n$moves *\n';

    Future<SessionFixture> openWide(WidgetTester tester) async {
      final fixture = await openSession(game);
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      return fixture;
    }

    /// A note among the moves of its line.
    Finder answer(int number) =>
        find.textContaining(RegExp('Answer $number\\b'));

    int built() => find
        .descendant(
          of: find.byType(MoveTreeView),
          matching: find.byType(InkWell),
        )
        .evaluate()
        .length;

    testWidgets('builds only the lines near the screen', (tester) async {
      await openWide(tester);
      expect(answer(100), findsOneWidget);
      expect(answer(6013), findsNothing);
      expect(built(), lessThan(120));
    });

    testWidgets('goes straight to a move far down it, and back', (
      tester,
    ) async {
      final fixture = await openWide(tester);
      final screen = tester.getRect(find.byType(MoveTreeView));
      bool onScreen(int number) =>
          screen.contains(tester.getCenter(answer(number)));

      // 40... Ng8, then a variation beside it.
      fixture.session.cursor.goTo(NodePath.of([...List.filled(79, 0), 7]));
      await tester.pumpAndSettle();
      expect(onScreen(4006), isTrue);
      expect(built(), lessThan(240));

      fixture.session.cursor.goTo(NodePath.of(List.filled(120, 0)));
      await tester.pumpAndSettle();
      expect(onScreen(6000), isTrue);

      fixture.session.cursor.goTo(NodePath.of([0]));
      await tester.pumpAndSettle();
      expect(onScreen(100), isTrue);
    });

    testWidgets('stays where it was scrolled when an edit is made', (
      tester,
    ) async {
      final fixture = await openWide(tester);
      fixture.session.cursor.goTo(NodePath.of(List.filled(80, 0)));
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(answer(4002));

      fixture.session.setComment(NodePath.of([0]), 'Far above');
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(answer(4002)), before);
    });
  });

  group('side lines fold', () {
    // Enough before and after the line for the page to scroll either way.
    final note = List.filled(60, 'words').join(' ');
    final game =
        '[Event "Annotated"]\n[Result "*"]\n\n'
        '1. e4 {$note} e5 {$note} 2. Nf3 {The usual move.} '
        '(2. f4 exf4 3. Nf3 {The gambit} (3. Bc4 Qh4+ 4. Kf1) 3... g5) '
        '(2. Bc4) 2... Nc6 {$note} 3. Bb5 {$note} a6 {$note} *\n';
    final gambit = NodePath.of([0, 0, 1]);

    Future<SessionFixture> open(WidgetTester tester) async {
      final fixture = await openSession(game);
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      fixture.session.cursor.goTo(NodePath.of([0, 0, 0]));
      await tester.pumpAndSettle();
      return fixture;
    }

    Finder mark() => find.byTooltip('Fold this line');

    testWidgets('by the mark at their head, leaving their first move where '
        'they stood and the page still; a click opens them again', (
      tester,
    ) async {
      final fixture = await open(tester);
      final before = fixture.onDisk;
      final top = tester.getTopLeft(find.text('2. Nf3')).dy;
      expect(find.text('2. f4'), findsOneWidget);

      await tester.tap(mark().first);
      await tester.pumpAndSettle();
      expect(find.text('2. f4'), findsNothing);
      expect(find.textContaining('The gambit'), findsNothing);
      expect(find.text('2. Bc4'), findsOneWidget, reason: 'the other is open');
      expect(tester.getTopLeft(find.text('2. Nf3')).dy, top);

      await tester.tap(find.text('f4'));
      await tester.pumpAndSettle();
      expect(find.text('2. f4'), findsOneWidget);
      expect(find.textContaining('The gambit'), findsOneWidget);
      expect(tester.getTopLeft(find.text('2. Nf3')).dy, top);
      expect(fixture.session.cursor.value, NodePath.of([0, 0, 0]));
      await tester.pump(const Duration(seconds: 1));
      expect(fixture.onDisk, before, reason: 'only how it is read');
    });

    testWidgets('by the rule beside any part of them', (tester) async {
      await open(tester);
      final row = tester.getRect(find.text('3... g5'));
      final rule = tester.getRect(find.byType(LineFrame).first).left + 2;
      await tester.tapAt(Offset(rule, row.center.dy));
      await tester.pumpAndSettle();
      expect(find.text('2. f4'), findsNothing);
      expect(find.text('f4'), findsOneWidget);
    });

    testWidgets('by the menu of a move in them, and not of a main move', (
      tester,
    ) async {
      await open(tester);
      await tester.longPress(find.text('2. Nf3'));
      await tester.pumpAndSettle();
      expect(find.text('Fold this line'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Qh4+'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fold this line'));
      await tester.pumpAndSettle();
      expect(find.text('Qh4+'), findsNothing, reason: 'the innermost line');
      expect(find.text('2. f4'), findsOneWidget);
    });

    testWidgets('and open for the cursor, with every line on the way', (
      tester,
    ) async {
      final fixture = await open(tester);
      final cursor = fixture.session.cursor;
      cursor.folds.turnAll(folded: true);
      await tester.pumpAndSettle();
      expect(mark(), findsNothing);

      cursor.goTo(NodePath.of([...gambit.indexes, 0, 1, 0]));
      await tester.pumpAndSettle();
      expect(find.text('Qh4+'), findsOneWidget);
      expect(find.text('2. Bc4'), findsNothing, reason: 'still folded');

      // Folded over the cursor they stay so, and the next step opens them.
      cursor.folds.turn(gambit);
      await tester.pumpAndSettle();
      expect(find.text('Qh4+'), findsNothing);
      cursor.forward();
      await tester.pumpAndSettle();
      expect(find.text('4. Kf1'), findsOneWidget);
    });

    testWidgets('from the middle of the page, leaving the move the text goes '
        'on with where it is', (tester) async {
      // No note parts the moves, so those on either side of the line are one
      // row of several lines once it is folded.
      String shuffle(int from, int to) => [
        for (var move = from; move <= to; move++)
          '$move. ${move.isOdd ? 'Nf3 Nf6' : 'Ng1 Ng8'}',
      ].join(' ');
      final fixture = await openSession(
        '[Event "A"]\n[Result "*"]\n\n${shuffle(1, 20)} 21. Nf3 '
        '(21. e4 {${'words ' * 100}} e5) 21... Nf6 ${shuffle(22, 80)} *\n',
      );
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      double middle(String move) => tester.getCenter(find.text(move)).dy;
      fixture.session.cursor.goTo(NodePath.of(List.filled(42, 0)));
      await tester.pumpAndSettle();
      page.jumpTo(page.pixels + middle('21... Nf6') - 60);
      await tester.pump();
      expect(find.text('21. e4').hitTestable(), findsNothing);
      final onward = middle('21... Nf6');

      final line = NodePath.of([...List.filled(40, 0), 1]);
      fixture.session.cursor.folds.turn(line);
      await tester.pump();
      expect(find.text('21. e4'), findsNothing);
      expect(find.text('e4'), findsOneWidget);
      expect(middle('21... Nf6'), moreOrLessEquals(onward, epsilon: 1));
    });

    testWidgets('all at once under a note longer than the page, which stays '
        'where it is', (tester) async {
      final lines = [
        for (final move in ['c4', 'Nf3', 'e4', 'g3', 'b3', 'f4'])
          '(1. $move {${'other ' * 45}} e6)',
      ].join(' ');
      final fixture = await openSession(
        '[Event "A"]\n[Result "*"]\n\n'
        '1. d4 {${'words ' * 900}} $lines 1... d5 {${'words ' * 99}} *\n',
      );
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      final folds = fixture.session.cursor.folds;
      folds.turnAll(folded: true);
      await tester.pump();
      final note = find.textContaining('words words').first;
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      page.jumpTo(tester.getRect(note).bottom - 200);
      await tester.pump();
      final bottom = tester.getRect(note).bottom;
      expect(bottom, moreOrLessEquals(200, epsilon: 1));

      folds.turnAll(folded: false);
      await tester.pump();
      expect(tester.getRect(note).bottom, bottom);
      expect(find.text('1. c4').hitTestable(), findsOneWidget);
      folds.turnAll(folded: true);
      await tester.pump();
      expect(tester.getRect(note).bottom, bottom);
    });

    testWidgets('from their own first move, whose name takes its place', (
      tester,
    ) async {
      final fixture = await open(tester);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      page.jumpTo(page.pixels + tester.getRect(find.text('2. f4')).top - 4);
      await tester.pump();
      final first = tester.getCenter(find.text('2. f4')).dy;
      fixture.session.cursor.folds.turn(gambit);
      await tester.pump();
      expect(
        tester.getCenter(find.text('f4')).dy,
        moreOrLessEquals(first, epsilon: 1),
      );
    });

    testWidgets('and the rule is not lit when they open again', (tester) async {
      await open(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(mark().first));
      await tester.pump();
      Iterable<Color> rules() => [
        for (final box in tester.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(LineFrame),
            matching: find.byType(DecoratedBox),
          ),
        ))
          if ((box.decoration as BoxDecoration).border case final Border rule)
            rule.left.color,
      ];
      expect(rules().toSet(), hasLength(2), reason: 'one is lit');
      await mouse.down(tester.getCenter(mark().first));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('2. f4'), findsNothing);
      await mouse.moveTo(tester.getCenter(find.text('f4')));
      await mouse.down(tester.getCenter(find.text('f4')));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('2. f4'), findsOneWidget);
      expect(rules().toSet(), hasLength(1));
    });

    testWidgets('by one named button each, and no other', (tester) async {
      final handle = tester.ensureSemantics();
      final fixture = await open(tester);
      expect(find.bySemanticsLabel('Fold this line'), findsNWidgets(3));
      final unnamed = <SemanticsNode>[];
      void visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.hasAction(SemanticsAction.tap) && data.label.isEmpty) {
          unnamed.add(node);
        }
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.getSemantics(find.byType(MoveTreeView)));
      expect(unnamed, isEmpty);
      fixture.session.cursor.folds.turn(gambit);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Open the line f4'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('and stay folded when the moves are edited', (tester) async {
      final fixture = await open(tester);
      fixture.session.cursor.folds.turn(gambit);
      fixture.session.setComment(NodePath.of([0]), 'Best by test');
      await tester.pumpAndSettle();
      expect(find.text('f4'), findsOneWidget);
      // Taking out a line before it in the file moves the others up.
      deleteFrom(fixture.session, NodePath.of([0, 0, 2]));
      await tester.pumpAndSettle();
      expect(find.text('f4'), findsOneWidget);
      expect(find.text('2. f4'), findsNothing);
    });
  });

  testWidgets('a course in one tree starts as its main line, and builds only '
      'what is near the screen whatever is open', (tester) async {
    // Fourteen long answers to each of sixty moves.
    // Under 64 KiB, or it is read on an isolate the fake clock waits for.
    const files = 'abcdefg';
    final note = List.filled(9, 'words').join(' ');
    final moves = [
      for (var move = 1; move <= 60; move++)
        '$move. ${move.isOdd ? 'Nf3' : 'Ng1'} ${move.isOdd ? 'Nh6' : 'Ng8'} '
            '${[
              for (final file in files.split(''))
                for (final rank in [5, 6]) '($move... $file$rank {$note})',
            ].join(' ')}',
    ].join(' ');
    final fixture = await openSession(
      '[Event "Course"]\n[Result "*"]\n\n$moves *\n',
    );
    addTearDown(fixture.dispose);
    await fixture.session.open(fixture.ref, game: 0);
    await pumpTree(tester, fixture);
    int built() => find.byType(InkWell).evaluate().length;

    expect(find.byTooltip('Fold this line'), findsNothing);
    expect(find.text('a5'), findsWidgets);
    expect(find.textContaining('words'), findsNothing);

    fixture.session.cursor.folds.turnAll(folded: false);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Fold this line'), findsWidgets);
    expect(built(), lessThan(120));
    fixture.session.cursor.goTo(NodePath.of([...List.filled(79, 0), 7]));
    await tester.pumpAndSettle();
    expect(built(), lessThan(240));
  });

  group('stepping', () {
    testWidgets('leaves the page still while the move is well on it, and '
        'turns it when the move leaves', (tester) async {
      final note = List.filled(12, 'words').join(' ');
      final moves = [
        for (var move = 1; move <= 30; move++)
          '$move. ${move.isOdd ? 'Nf3' : 'Ng1'} {$note} '
              '${move.isOdd ? 'Nf6' : 'Ng8'}',
      ].join(' ');
      final fixture = await openSession(
        '[Event "Long"]\n[Result "*"]\n\n$moves *\n',
      );
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final screen = tester.getSize(find.byType(MoveTreeView)).height;
      var turns = 0;
      for (var step = 0; step < 60; step++) {
        final before = page.pixels;
        fixture.session.cursor.forward();
        await tester.pumpAndSettle();
        if (page.pixels != before) turns++;
      }
      // Some 4300 px of moves, turned by near half the 600 px pane; keeping
      // the move in the middle would scroll at each of the sixty rows.
      expect(turns, inInclusiveRange(3, 17));
      final last = tester.getRect(find.text('30... Ng8'));
      expect(last.bottom, lessThanOrEqualTo(screen));

      fixture.session.cursor.toStart();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('1. Nf3')).top, inInclusiveRange(0, 40));
    });

    testWidgets('keeps the move in sight when the pane gets lower or '
        'narrower, and leaves a reader who scrolled away', (tester) async {
      final fixture = await openSession(
        '[Event "Long"]\n[Result "*"]\n\n'
        '${[for (var move = 1; move <= 60; move++) '$move. ${move.isOdd ? 'Nf3 {A note} Nf6' : 'Ng1 {A note} Ng8'}'].join(' ')} *\n',
      );
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      Future<void> size(double width, double height) async {
        await tester.binding.setSurfaceSize(Size(width, height));
        await tester.pumpAndSettle();
      }

      bool seen(double height) {
        final move = find.text('10... Ng8');
        if (move.evaluate().isEmpty) return false;
        final at = tester.getRect(move);
        return at.top >= 0 && at.bottom <= height;
      }

      while (fixture.session.cursor.value.indexes.length < 20) {
        fixture.session.cursor.forward();
        await tester.pumpAndSettle();
      }
      expect(seen(600), isTrue);
      final page = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      await size(400, 180);
      expect(seen(180), isTrue);
      await size(200, 180);
      expect(seen(180), isTrue);
      final before = page.pixels;
      await size(200, 400);
      expect(page.pixels, before, reason: 'a higher pane turns no page');

      await tester.drag(find.byType(MoveTreeView), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(seen(400), isFalse);
      final read = page.pixels;
      await size(200, 200);
      expect(page.pixels, read);
    });

    testWidgets('a click on a move in sight does not scroll it from under '
        'the pointer', (tester) async {
      final fixture = await openSession(
        '[Event "Long"]\n[Result "*"]\n\n'
        '${[for (var move = 1; move <= 60; move++) '$move. ${move.isOdd ? 'Nf3 {A note} Nf6' : 'Ng1 {A note} Ng8'}'].join(' ')} *\n',
      );
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      final low = find
          .byType(InkWell)
          .evaluate()
          .map((element) => tester.getRect(find.byWidget(element.widget)))
          .where((rect) => rect.bottom < 590)
          .last;
      await tester.tapAt(low.center);
      await tester.pumpAndSettle();
      expect(fixture.session.cursor.value.isRoot, isFalse);
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        0,
      );
    });
  });

  testWidgets('a move in a note is as big as the words around it at any text '
      'size', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fixture = await openSession(
      '[Event "A"]\n\n1. e4 {Then 1... c5 is sharp.} (1. d4 {Solid.} d5) *\n',
    );
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);
    // As drawn: a move in a side line is text too.
    double height(String move) => tester.getRect(find.text(move)).height;
    expect(
      height('1... c5'),
      moreOrLessEquals(1.5 * 16 * readingProseText.height!, epsilon: 1),
    );
    expect(
      height('1. d4'),
      moreOrLessEquals(1.5 * 15 * sideLineText.height!, epsilon: 1),
    );
  });

  testWidgets('a main move has nothing to promote; a move further into a '
      'variation promotes it', (tester) async {
    final fixture = await openSession(
      '[Event "A"]\n\n1. d4 d5 (1... Nf6 2. c4) *\n',
    );
    addTearDown(fixture.dispose);
    await fixture.session.open(fixture.ref, game: 0);
    await pumpTree(tester, fixture);
    bool enabled(String label) => tester
        .widget<PopupMenuItem<VoidCallback>>(
          find.widgetWithText(PopupMenuItem<VoidCallback>, label),
        )
        .enabled;
    await tester.longPress(find.text('1. d4'));
    await tester.pumpAndSettle();
    expect(enabled('Promote variation'), isFalse);
    expect(enabled('Make main line'), isFalse);
    expect(enabled('Delete from here'), isTrue);
    await tester.tapAt(const Offset(390, 590));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('2. c4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote variation'));
    await tester.pumpAndSettle();
    expect(fixture.session.tree!.mainLine.map((move) => move.san), [
      'd4',
      'Nf6',
      'c4',
    ]);
  });
}
