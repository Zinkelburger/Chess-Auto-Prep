// Where the PGN Viewer's list is: which list shows once a file comes back,
// and what of a long one is on screen as it is searched, filtered and left.
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/features/pgn_viewer/pgn_viewer_panel.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/search_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_store.dart';
import '../../support/viewer_fixture.dart';

final _many = [
  for (var i = 1; i <= 400; i++)
    '[Event "Round $i"]\n[White "A$i"]\n[Black "B$i"]\n'
        '[Result "${i.isEven ? '1-0' : '0-1'}"]\n\n1. e4 *\n\n',
].join();

GameFilter _where(String field, String value) => GameFilter(
  rules: [HeaderRule(field: field, value: value)],
);

void main() {
  late ViewerFixture fixture;
  tearDown(() => fixture.dispose());

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: PgnViewerPanel(
              viewer: fixture.viewer,
              filter: fixture.filter,
              onOpen: (_) {},
              onBrowse: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> many(WidgetTester tester) async {
    fixture = await viewerOver(_many);
    await fixture.open(game: 299);
    await pump(tester);
  }

  Future<void> search(WidgetTester tester, String words) async {
    await tester.enterText(
      find.descendant(
        of: find.byType(SearchField),
        matching: find.byType(TextField),
      ),
      words,
    );
    await tester.pumpAndSettle();
  }

  Finder game(int number) => find.text('A$number – B$number').hitTestable();
  final back = find.byTooltip('Back to recent files');

  testWidgets('a file left by the back arrow lists its games when it comes '
      'back by its tab', (tester) async {
    fixture = await viewerOver(threeGameFile);
    final other = collectionRef('other');
    fixture.store.documents[other] = Opened(_many, scriptedRevision(_many));
    await fixture.open();
    await pump(tester);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('Recent files'), findsOneWidget);
    await fixture.session.open(other, game: 0);
    await fixture.viewer.opened(other);
    await tester.pumpAndSettle();
    expect(game(1), findsOneWidget);
    await fixture.open();
    await tester.pumpAndSettle();
    expect(find.text('Recent files'), findsNothing);
    expect(find.text('3 games'), findsOneWidget);
    // Closed from the list of recent files, it opens on its games too.
    await tester.tap(back);
    await tester.pumpAndSettle();
    fixture.viewer.closed();
    await tester.pumpAndSettle();
    await fixture.open();
    await tester.pumpAndSettle();
    expect(find.text('3 games'), findsOneWidget);
  });

  testWidgets('back from the recent files the list is at the game on the '
      'board', (tester) async {
    await many(tester);
    expect(game(300), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListRow).first);
    await tester.pumpAndSettle();
    expect(game(300), findsOneWidget);
  });

  testWidgets('a search starts at the top of what it finds, and cleared it '
      'brings the game on the board back', (tester) async {
    await many(tester);
    await search(tester, 'round');
    expect(game(1), findsOneWidget);
    expect(find.text('400 of 400'), findsOneWidget);
    await search(tester, '');
    expect(game(300), findsOneWidget);
  });

  testWidgets('a filter does the same, and an edit to the file moves nothing', (
    tester,
  ) async {
    await many(tester);
    fixture.filter.apply(_where('Result', '1-0'));
    await tester.pumpAndSettle();
    expect(game(2), findsOneWidget);
    expect(find.text('200 of 400'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(game(2), findsNothing);
    fixture.session.playMove('e2e4');
    fixture.session.playMove('c7c5');
    await tester.pumpAndSettle();
    expect(game(2), findsNothing);
    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(game(300), findsOneWidget);
    expect(find.text('400 games'), findsOneWidget);
  });

  testWidgets('the count is of the rows with a filter and a search both on', (
    tester,
  ) async {
    await many(tester);
    fixture.filter.apply(_where('Result', '1-0'));
    await search(tester, 'a30');
    // 30, 300, 302, 304, 306 and 308.
    expect(find.byType(ListRow), findsNWidgets(6));
    expect(find.text('6 of 400'), findsOneWidget);
  });
}
