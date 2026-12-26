import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_shelf.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_tree.dart';
import 'package:chess_auto_prep/workspace/book/tree_pane.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/books_fixture.dart';
import '../support/scripted_files.dart';
import '../support/session_fixture.dart';

/// The chapter on the board: two lines of the Italian.
const italian = '''
// Color: White

[Event "Italian"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 *

[Event "Italian"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. d3 *
''';

void main() {
  late SessionFixture fixture;

  setUp(() async {
    fixture = await openSession(italian, name: 'Italian', repertoire: 'e4');
  });

  tearDown(() => fixture.dispose());

  /// The tree is made inside the test body, so the reads it starts run
  /// while the test pumps.
  Future<void> show(WidgetTester tester, {double width = 600}) async {
    final tree = RepertoireTree(
      session: fixture.session,
      shelf: RepertoireShelf(
        files: ScriptedFiles(
          listing: Repertoires([
            folder('e4', ['Italian']),
          ]),
        ),
        documents: fixture.store,
      ),
      books: booksWith({'e4'}),
    );
    addTearDown(tree.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 400,
            child: TreePane(session: fixture.session, tree: tree),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a pane too narrow for every column drops Goes on whole', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Goes on'), findsOneWidget);
    expect(tester.getSize(find.text('Goes on')).width, greaterThan(100));

    await show(tester, width: 280);
    expect(find.text('Goes on'), findsNothing);
    expect(find.text('Found in'), findsOneWidget);
    expect(find.text('Italian'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving the tab with moves on the free board gives the board '
      'back to the file once the frame is done', (tester) async {
    final tree = RepertoireTree(
      session: fixture.session,
      shelf: RepertoireShelf(
        files: ScriptedFiles(
          listing: Repertoires([
            folder('e4', ['Italian']),
          ]),
        ),
        documents: fixture.store,
      ),
      books: booksWith({'e4'}),
    );
    addTearDown(tree.dispose);
    var tab = true;
    late StateSetter setTab;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setTab = setState;
              return Column(
                children: [
                  ValueListenableBuilder(
                    valueListenable: tree.board,
                    builder: (context, claim, _) =>
                        Text(claim == null ? 'the file' : 'the free board'),
                  ),
                  if (tab)
                    SizedBox(
                      width: 600,
                      height: 400,
                      child: TreePane(session: fixture.session, tree: tree),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tree.play('d2d4');
    await tester.pump();
    expect(find.text('the free board'), findsOneWidget);
    setTab(() => tab = false);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('the file'), findsOneWidget);
  });

  testWidgets('the arrow goes when the rows change under the pointer, and '
      'the row now there draws its own once the pointer moves', (tester) async {
    await show(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('e4')));
    final pointed = fixture.session.cursor.pointed;
    expect(pointed.value?.uci, 'e2e4');
    fixture.session.cursor.forward();
    await tester.pump();
    await tester.pump(previewDelay);
    expect(pointed.value, isNull);
    await mouse.moveBy(const Offset(2, 0));
    expect(pointed.value, (from: fixture.session.cursor.fen, uci: 'e7e5'));
  });
}
