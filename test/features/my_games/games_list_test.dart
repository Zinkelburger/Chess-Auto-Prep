import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/features/my_games/game_book.dart';
import 'package:chess_auto_prep/features/my_games/games_list.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_fonts.dart';
import '../../support/book_fixture.dart';

/// The Games and Openings lists over a real [GameBook] on scripted files: the games
/// with their verdicts, the search and the Openings view.
void main() {
  late BookFixture fixture;
  late DocumentSaver saver;
  late DocumentSession session;

  setUp(() async {
    fixture = BookFixture();
    await fixture.games.accounts.load();
    saver = DocumentSaver(fixture.store, delay: Duration.zero);
    session = DocumentSession(fixture.store, saver);
  });

  tearDown(() {
    fixture.dispose();
    session.dispose();
    saver.dispose();
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  late List<CheckedGame> opened;

  Future<void> pumpPanel(WidgetTester tester, {bool byOpening = false}) {
    opened = [];
    return pump(
      tester,
      GamesList(
        book: fixture.book,
        session: session,
        byOpening: byOpening,
        games: fixture.games,
        onOpen: opened.add,
      ),
    );
  }

  testWidgets('lists the games newest first with their verdicts', (
    tester,
  ) async {
    await pumpPanel(tester);
    expect(find.text('5 games, newest first'), findsOneWidget);
    expect(find.text('2.Nc3 left book', findRichText: true), findsNWidgets(2));
    expect(
      find.text('3...cxd4 book ended', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Won vs Rival (2105)'), findsNWidgets(4));
    // In the narrow column the date is beside the verdict, whole.
    final date = tester.renderObject<RenderBox>(find.text('2026.09.21'));
    expect(date.size.width, date.getMaxIntrinsicWidth(double.infinity));
    await tester.tap(find.text('2...Nc6 not in book', findRichText: true));
    expect(opened.single.game.date, '2026.09.21');
  });

  testWidgets('the search narrows by opponent, date or verdict', (
    tester,
  ) async {
    await pumpPanel(tester);
    await tester.enterText(find.byType(TextField), 'nc3');
    await tester.pumpAndSettle();
    expect(find.text('2 of 5 games'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches "nobody".'), findsOneWidget);
  });

  testWidgets('the search is the book\'s, so the column built again still '
      'shows it', (tester) async {
    await pumpPanel(tester);
    await tester.enterText(find.byType(TextField), 'NC3');
    await tester.pumpAndSettle();
    expect(fixture.book.query, 'nc3');
    expect(fixture.book.shown, hasLength(2));
    await pump(tester, const SizedBox.shrink());
    await pumpPanel(tester);
    expect(find.text('2 of 5 games'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'nc3'), findsOneWidget);
  });

  testWidgets('Openings groups the ways the games left the book', (
    tester,
  ) async {
    await pumpPanel(tester, byOpening: true);
    expect(find.text('You left book (1)'), findsOneWidget);
    expect(find.text('Not in your book (1)'), findsOneWidget);
    expect(find.text('Book ended (1)'), findsOneWidget);
    expect(find.text('2 games'), findsOneWidget);
    expect(find.text('Book 2.Nf3 · Sicilian'), findsOneWidget);
    expect(find.text('after 3...cxd4'), findsOneWidget);
    await tester.tap(find.text('2.Nc3'));
    // The newest game of the group.
    expect(opened.single.game.date, '2026.09.20');
  });

  testWidgets(
    'with no book chosen the games are read against every repertoire',
    (tester) async {
      fixture.books.activate(null);
      await pumpPanel(tester);
      expect(find.text('5 games, newest first'), findsOneWidget);
      await pumpPanel(tester, byOpening: true);
      expect(find.text('You left book (1)'), findsOneWidget);
    },
  );

  testWidgets('the time controls are behind the filter, in the games and in '
      'the openings, and are there still when they leave no game', (
    tester,
  ) async {
    fixture.saveGames([
      for (final game in savedGames)
        game.replaceFirst('[UTCDate', '[TimeControl "180+0"]\n[UTCDate'),
    ]);
    await pumpPanel(tester);
    expect(find.text('Bullet'), findsNothing);
    await tester.tap(find.byTooltip('Time controls'));
    await tester.pumpAndSettle();
    await fixture.settings.update(
      fixture.settings.value.copyWith(myGameSpeeds: {GameSpeed.blitz}),
    );
    await tester.pumpAndSettle();
    FilterChip chip(String speed) =>
        tester.widget(find.widgetWithText(FilterChip, speed));
    expect(chip('Blitz').onSelected, isNull, reason: 'the only one on');
    expect(chip('Bullet').selected, isFalse);
    expect(find.text('5 games, newest first'), findsOneWidget);
    // The saved games are all blitz.
    await tester.tap(find.text('Bullet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blitz'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No games saved yet'), findsOneWidget);
    expect(chip('Blitz').selected, isFalse);
    await tester.tap(find.text('Blitz'));
    await tester.pumpAndSettle();
    expect(find.text('5 games, newest first'), findsOneWidget);
    await pump(tester, const SizedBox.shrink());
    await pumpPanel(tester, byOpening: true);
    expect(find.text('5 games compared'), findsOneWidget);
    expect(find.byTooltip('Time controls'), findsOneWidget);
  });

  testWidgets('the four time controls share a line of the list\'s column', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    await pumpPanel(tester);
    await tester.binding.setSurfaceSize(const Size(listColumnWidth, 600));
    await tester.tap(find.byTooltip('Time controls'));
    await tester.pumpAndSettle();
    final tops = {
      for (final speed in ['Bullet', 'Blitz', 'Rapid', 'Classical'])
        tester.getTopLeft(find.widgetWithText(FilterChip, speed)).dy,
    };
    expect(tops, hasLength(1));
  });

  testWidgets('says what is missing before there is anything to list', (
    tester,
  ) async {
    fixture.saveGames([]);
    await pumpPanel(tester);
    expect(find.text('No games saved yet.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Get games'), findsOneWidget);
  });

  testWidgets('a later comparison that fails says so over the last one, '
      'with Try again', (tester) async {
    await pumpPanel(tester);
    expect(find.text('5 games, newest first'), findsOneWidget);
    fixture.accounts.unavailable = true;
    fixture.book.recheck();
    await tester.pumpAndSettle();
    expect(find.text('5 games, newest first'), findsOneWidget);
    expect(find.text('Could not compare your games.'), findsOneWidget);
    fixture.accounts.unavailable = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Could not compare your games.'), findsNothing);
    expect(find.text('5 games, newest first'), findsOneWidget);
  });

  testWidgets('the games that came last are first, in the list and in the '
      'ways they left the book', (tester) async {
    await fixture.cache.notes.update(
      (notes) => notes.copyWith(
        fresh: {'lichess_game0002', 'lichess_game0005', 'lichess_gone'},
      ),
    );
    await pumpPanel(tester);
    expect(find.text('New (2)'), findsOneWidget);
    expect(find.text('Earlier (3)'), findsOneWidget);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('2026.09.18'), lessThan(top('Earlier (3)')));
    expect(top('2026.09.20'), greaterThan(top('Earlier (3)')));
    await pumpPanel(tester, byOpening: true);
    expect(find.text('2 games, 1 new'), findsOneWidget);
  });

  testWidgets('with larger text the two-line rows grow rather than cut '
      'their words', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Scaffold(
            body: GamesList(
              book: fixture.book,
              session: session,
              games: fixture.games,
              onOpen: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('5 games, newest first'), findsOneWidget);
  });
}
