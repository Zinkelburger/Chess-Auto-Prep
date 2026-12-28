// What the top bar's menus do to what is open, in the window: the line, the
// chapter and the repertoire of the Repertoire menu, the chapters deleted,
// and the puzzle that is up.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/books/books_panel.dart';
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Future<void> openChapter(WidgetTester tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
  }

  String chapter() => (w.store.documents[kidMain]! as Opened).text;

  testWidgets(
    'Rename asks which is meant, and takes the line the board is in',
    (tester) async {
      await openChapter(tester);
      w.session.cursor.goTo(NodePath.of([0]));
      await tester.pumpAndSettle();
      await chooseAction(tester, TopMenu.repertoire, 'Rename');
      expect(find.text('Chapter: Main'), findsOneWidget);
      expect(find.text('Repertoire: KID'), findsOneWidget);
      await tester.tap(find.textContaining('Line: '));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Sicilian');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      await w.saver.flush();
      expect('[Event "Sicilian"]'.allMatches(chapter()), hasLength(1));
    },
  );

  testWidgets('Delete of the chapter and of the repertoire each ask first', (
    tester,
  ) async {
    await openChapter(tester);
    for (final (way, question) in [
      ('Chapter: Main', 'Delete chapter “Main”?'),
      ('Repertoire: KID', 'Delete repertoire “KID”?'),
    ]) {
      await chooseAction(tester, TopMenu.repertoire, 'Delete');
      await tester.tap(find.text(way));
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
    expect(w.session.source, kidMain);
  });

  testWidgets('Move leaves the repertoire out: it is in no other', (
    tester,
  ) async {
    await openChapter(tester);
    w.session.cursor.goTo(NodePath.of([0]));
    await tester.pumpAndSettle();
    await chooseAction(tester, TopMenu.repertoire, 'Move');
    expect(find.text('Chapter: Main'), findsOneWidget);
    expect(find.text('Repertoire: KID'), findsNothing);
  });

  testWidgets('Deleted chapters brings the hidden list out, from the books '
      'too, and another mode puts it away', (tester) async {
    await openChapter(tester);
    await tester.tap(find.byTooltip('Hide the list'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPanel), findsNothing);
    await chooseAction(tester, TopMenu.file, 'Deleted chapters');
    expect(find.byTooltip('Back to repertoires'), findsOneWidget);
    expect(find.byType(LibraryPanel), findsOneWidget);

    await chooseAction(tester, TopMenu.file, 'Edit opening books');
    expect(find.byType(BooksPanel), findsOneWidget);
    await openMenu(tester, TopMenu.file);
    expect(find.text('Edit opening books'), findsNothing, reason: 'in sight');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await chooseAction(tester, TopMenu.file, 'Deleted chapters');
    expect(find.byType(BooksPanel), findsNothing);

    w.requests.switchTo(Mode.study);
    await tester.pumpAndSettle();
    w.requests.switchTo(Mode.repertoires);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back to repertoires'), findsNothing);
  });

  testWidgets('Puzzle is there with a puzzle up, and has its row’s menu', (
    tester,
  ) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.myGames);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(TopMenu.puzzle)), findsNothing);
    await tester.tap(find.byTooltip(RegExp('^Play .* puzzles')));
    await tester.pumpAndSettle();
    await openMenu(tester, TopMenu.puzzle);
    expect(
      find.widgetWithText(MenuItemButton, 'Copy FEN'),
      findsNothing,
      reason: 'in Board',
    );
    expect(
      find.widgetWithText(MenuItemButton, 'Delete puzzle'),
      findsOneWidget,
    );
  });
}
