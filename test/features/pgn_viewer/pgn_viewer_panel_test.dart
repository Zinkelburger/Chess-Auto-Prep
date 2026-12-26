import 'dart:async';

import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/pgn/collection_player.dart';
import 'package:chess_auto_prep/chess/pgn/game_order.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/reading_place.dart';
import 'package:chess_auto_prep/features/pgn_viewer/list_choices.dart';
import 'package:chess_auto_prep/features/pgn_viewer/pgn_viewer_panel.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/recent_pgn_files.dart';
import 'package:chess_auto_prep/storage/viewer_places.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/search_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_fonts.dart';
import '../../support/viewer_fixture.dart';

/// The search box over the games, beside the other boxes of the column.
final _searchBox = find.descendant(
  of: find.byType(SearchField),
  matching: find.byType(TextField),
);

/// Three games of one match, alike but for when they were played and what.
const _matchGames = '''
[Event "World Championship"]
[Date "1984.09.17"]
[Round "3"]
[White "Karpov, Anatoly"]
[Black "Kasparov, Gary"]
[Result "1-0"]
[ECO "B44"]

1. e4 c5 1-0

[Event "World Championship"]
[Date "1985.09.03"]
[Round "1"]
[White "Kasparov, Gary"]
[Black "Karpov, Anatoly"]
[Result "1-0"]
[ECO "E20"]

1. d4 Nf6 1-0

[Event "World Championship"]
[Date "1985.09.05"]
[Round "2"]
[White "Karpov, Anatoly"]
[Black "Kasparov, Gary"]
[Result "1/2-1/2"]
[ECO "B80"]

1. e4 c5 1/2-1/2
''';

/// About as wide as the list pane opens.
const _panelWidth = 300.0;

void main() {
  late ViewerFixture fixture;
  late List<ChapterRef> opened;
  var browsed = 0;

  tearDown(() => fixture.dispose());

  Future<void> pump(WidgetTester tester) async {
    opened = [];
    browsed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: _panelWidth,
            child: PgnViewerPanel(
              viewer: fixture.viewer,
              filter: fixture.filter,
              onOpen: opened.add,
              onBrowse: () => browsed++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Follow a player follows one of the file, any name typed, or '
      'nobody, and the file keeps who', (tester) async {
    final places = _Places();
    fixture = await viewerOver(_carlsenGames, places: places);
    await fixture.open();
    await pump(tester);
    Future<void> ask() async {
      unawaited(
        followPlayerOf(
          tester.element(find.byType(PgnViewerPanel)),
          fixture.viewer,
        ),
      );
      await tester.pumpAndSettle();
    }

    final typed = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(fixture.viewer.followed, 'Carlsen, Magnus');

    await ask();
    await tester.enterText(typed, 'Nak');
    await tester.pumpAndSettle();
    expect(fixture.viewer.followed, 'Carlsen, Magnus');
    await tester.tap(find.text('Nakamura, Hikaru').last);
    await tester.pumpAndSettle();
    expect(fixture.viewer.followed, 'Nakamura, Hikaru');
    expect(fixture.session.orientation, Side.black);

    await ask();
    await tester.enterText(typed, 'Someone Else');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(fixture.viewer.followed, 'Someone Else');

    await ask();
    await tester.tap(find.text('Nobody'));
    await tester.pumpAndSettle();
    expect(fixture.viewer.followed, isNull);

    await tester.runAsync(pumpEventQueue);
    expect(places.perspectives.last, const FollowNobody());
    expect(places.perspectives, contains(const FollowPlayer('Someone Else')));
  });

  testWidgets('search matches a chapter name', (tester) async {
    fixture = await viewerOver(courseFile);
    await fixture.open();
    await pump(tester);
    await tester.enterText(_searchBox, 'sicilian');
    await tester.pumpAndSettle();
    expect(fixture.viewer.chapters, hasLength(1));
    expect(find.text('Najdorf'), findsOneWidget);
  });

  testWidgets('new file clears displayed search', (tester) async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    await pump(tester);
    await tester.enterText(_searchBox, 'giri');
    await tester.pumpAndSettle();
    await fixture.open();
    await tester.pumpAndSettle();
    expect(fixture.viewer.query, isEmpty);
    expect(tester.widget<TextField>(_searchBox).controller!.text, isEmpty);
  });

  testWidgets('search reveals an explicitly folded chapter', (tester) async {
    fixture = await viewerOver(courseFile);
    await fixture.open();
    await pump(tester);
    await tester.tap(find.text('Italian'));
    await tester.pumpAndSettle();
    await tester.enterText(_searchBox, 'knights');
    await tester.pumpAndSettle();
    expect(find.text('Two Knights'), findsOneWidget);
  });

  testWidgets('with nothing open, the recent files are offered', (
    tester,
  ) async {
    fixture = await viewerOver(
      threeGameFile,
      recent: const RecentFilesListed([
        '/home/me/Downloads/twic.pgn',
        '/home/me/Games/club.pgn',
        '/home/me/Old/club.pgn',
        '/home/me/Games/A long course on one opening Part 1.pgn',
        '/home/me/Games/A long course on one opening Part 2.pgn',
      ]),
    );
    await pump(tester);
    expect(find.text('Recent files'), findsOneWidget);
    expect(find.text('twic'), findsOneWidget);
    // The folder is said only where two files share a name.
    expect(find.text('/home/me/Downloads'), findsNothing);
    expect(find.text('/home/me/Games'), findsOneWidget);
    expect(find.text('/home/me/Old'), findsOneWidget);
    // Two parts of a course are told apart by the end of their names.
    for (final end in ['1', '2']) {
      expect(find.text(' Part $end').hitTestable(), findsOneWidget);
    }
    // The way to any other file says so in words.
    expect(find.text('Open PGN file…'), findsOneWidget);
    await tester.tap(find.text('twic'));
    expect(opened, [ChapterRef.at('/home/me/Downloads/twic.pgn')]);
  });

  testWidgets('with no recent files, the panel says so and offers the dialog', (
    tester,
  ) async {
    fixture = await viewerOver(threeGameFile);
    await pump(tester);
    expect(find.textContaining('No PGN open'), findsOneWidget);
    await tester.tap(find.text('Open PGN file…'));
    await tester.pumpAndSettle();
    expect(browsed, 1);
    // One button for it, not another in the header.
    expect(find.byTooltip('Open PGN file… (Ctrl+O)'), findsNothing);
  });

  testWidgets('an open file lists its games, and a click shows one', (
    tester,
  ) async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    await pump(tester);
    expect(find.text('games'), findsOneWidget);
    expect(find.text('3 games'), findsOneWidget);
    expect(find.text('Carlsen – Nakamura'), findsOneWidget);
    expect(find.text('½-½'), findsOneWidget);
    await tester.tap(find.text('Ding – Giri'));
    await tester.pumpAndSettle();
    expect(fixture.session.game, 1);
  });

  testWidgets('the search narrows the list and says when nothing matches', (
    tester,
  ) async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    await pump(tester);
    await tester.enterText(_searchBox, 'giri');
    await tester.pumpAndSettle();
    expect(find.text('Ding – Giri'), findsOneWidget);
    expect(find.text('Club night'), findsNothing);
    await tester.enterText(_searchBox, 'fischer');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches "fischer".'), findsOneWidget);
  });

  testWidgets('the filter button asks for the Filter tab; a filter that '
      'narrows the list says how far and clears from here', (tester) async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    var asked = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: _panelWidth,
            child: PgnViewerPanel(
              viewer: fixture.viewer,
              filter: fixture.filter,
              onFilter: () => asked++,
              onOpen: (_) {},
              onBrowse: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Clear filters'), findsNothing);
    await tester.tap(find.byTooltip('Filter games'));
    expect(asked, 1);

    fixture.filter.apply(
      const GameFilter(rules: [HeaderRule(value: 'Carlsen')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget);
    expect(
      tester.getSize(find.text('1 of 3')).width,
      greaterThan(6 * 10),
      reason: 'whole',
    );
    expect(find.text('Ding – Giri'), findsNothing);
    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Ding – Giri'), findsOneWidget);
    expect(fixture.filter.narrowing, isFalse);
  });

  testWidgets('a filter nothing passes says so and clears back to every game', (
    tester,
  ) async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    fixture.filter.apply(
      const GameFilter(rules: [HeaderRule(value: 'Fischer')]),
    );
    await pump(tester);
    expect(find.text('No games match the filter.'), findsOneWidget);
    expect(find.text('0 of 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Club night'), findsOneWidget);
  });

  testWidgets('a followed player\'s collection lists who they played and '
      'the colour they had, not their own name on every row', (tester) async {
    fixture = await viewerOver(_kasparovGames);
    await fixture.open();
    await pump(tester);
    expect(fixture.viewer.followed, 'Kasparov, Gary');
    expect(find.text('Chandler'), findsOneWidget);
    expect(find.text('Galle'), findsOneWidget);
    expect(find.textContaining('Kasparov –'), findsNothing);
    expect(find.byTooltip('Had White'), findsNWidgets(2));
    expect(find.byTooltip('Had Black'), findsOneWidget);
    expect(fixture.viewer.followedSides, (white: 2, black: 1));
    fixture.viewer.follow('');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Had White'), findsNothing);
    expect(find.text('Kasparov – Galle'), findsOneWidget);
  });

  testWidgets('games between the same players are told apart by a second '
      'line, and the search finds what it says', (tester) async {
    fixture = await viewerOver(_matchGames);
    await fixture.open();
    await pump(tester);
    // Every row would repeat the event; two of 1985 need their round.
    expect(find.text('1984'), findsOneWidget);
    expect(find.text(' (2)'), findsOneWidget);
    expect(find.text('B44'), findsOneWidget);
    expect(find.text('Karpov – Kasparov'), findsNWidgets(2));
    await tester.enterText(_searchBox, 'e20');
    await tester.pumpAndSettle();
    expect(find.text(' (1)'), findsOneWidget);
    expect(find.text('B44'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('games the file says the same of keep one line', (tester) async {
    fixture = await viewerOver(
      _matchGames.replaceAll(RegExp(r'\[(Date|Round|ECO) .*\]\n'), ''),
    );
    await fixture.open();
    await pump(tester);
    expect(find.text('World Championship'), findsNothing);
  });

  testWidgets('a row has no number and all of the names on hover, and one '
      'game has no search', (tester) async {
    fixture = await viewerOver(_matchGames);
    await fixture.open();
    await pump(tester);
    expect(find.text('1'), findsNothing);
    expect(
      find.byTooltip(
        'Gary Kasparov – Anatoly Karpov\n'
        '1985 · World Championship · round 1 · E20 · game 2',
      ),
      findsOneWidget,
    );
    fixture.dispose();
    fixture = await viewerOver(_matchGames.split('\n\n').take(2).join('\n\n'));
    await fixture.open();
    await pump(tester);
    expect(find.byType(SearchField), findsNothing);
  });

  testWidgets('chapters that start alike are cut before what parts them', (
    tester,
  ) async {
    fixture = await viewerOver(
      [
        for (final end in ['9.b4', '9.b4', '9.Ne1'])
          '[Event "Classical Variation - 7.O-O Nc6 8.d5 Ne7 $end"]\n'
              '[White "Line"]\n[Black "?"]\n[Result "*"]\n\n1. d4 *\n\n',
      ].join(),
    );
    await fixture.open();
    await pump(tester);
    expect(find.text(' Ne7 9.b4').hitTestable(), findsOneWidget);
    expect(find.text(' 9.Ne1').hitTestable(), findsOneWidget);
  });

  testWidgets('a followed player\'s score is of the games listed', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    fixture = await viewerOver(_matchGames);
    await fixture.open();
    await pump(tester);
    final score = find.byKey(const ValueKey('followed-score'));
    expect(score, findsNothing);
    fixture.viewer.follow('Karpov, Anatoly');
    await tester.pumpAndSettle();
    expect(find.text('3 games'), findsOneWidget);
    expect(tester.widget<Text>(score).data, '+1 =1 −1  50%');
    fixture.viewer.search('1985');
    await tester.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    expect(tester.widget<Text>(score).data, '+0 =1 −1  25%');
  });

  testWidgets('the heading has the end of a short name, and not the author of '
      'a long one', (tester) async {
    await tester.runAsync(loadAppFonts);
    for (final (name, shown) in [
      ('Smith - Jones', 'Smith  Jones'),
      (
        'A long course on one opening Part 1 - Somebody Longnamed',
        'A long course on one opening Part 1',
      ),
    ]) {
      fixture = await viewerOver(threeGameFile, name: name);
      await fixture.open();
      await pump(tester);
      expect(find.text(shown), findsOneWidget);
      expect(find.byTooltip('$name.pgn'), findsOneWidget);
      if (name.startsWith('Smith')) fixture.dispose();
    }
  });

  testWidgets('the score says how many of the games listed are theirs', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    fixture = await viewerOver(
      '$_matchGames\n[Event "x"]\n[White "A"]\n[Black "B"]\n[Result "1-0"]'
      '\n\n1. e4 1-0\n',
    );
    await fixture.open();
    await pump(tester);
    fixture.viewer.follow('Karpov, Anatoly');
    await tester.pumpAndSettle();
    final score = find.byKey(const ValueKey('followed-score'));
    expect(find.text('4 games'), findsOneWidget);
    expect(tester.widget<Text>(score).data, endsWith('50% in 3'));
  });

  testWidgets('Enter follows the likeliest player for what is typed, and who '
      'is followed is marked', (tester) async {
    fixture = await viewerOver(
      [
        for (final (white, black) in [
          ('Karlsen,A', 'Mcarlsen,B'),
          ('Mcarlsen,B', 'Karlsen,A'),
          ('Mcarlsen,B', 'Carlsen,M'),
          ('Carlsen,M', 'Karlsen,A'),
          ('Carlsen,H', 'Karlsen,A'),
        ])
          '[Event "x"]\n[White "$white"]\n[Black "$black"]\n\n1. e4 *\n',
      ].join('\n'),
    );
    await fixture.open();
    await pump(tester);
    Future<void> follow(String typed) async {
      unawaited(
        followPlayerOf(
          tester.element(find.byType(PgnViewerPanel)),
          fixture.viewer,
        ),
      );
      await tester.pumpAndSettle();
      if (typed.isEmpty) return;
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        typed,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await follow('carlsen');
    expect(fixture.viewer.followed, 'Carlsen,M');
    // A name the file does not hold is in the list while it is followed.
    await follow('Zz');
    expect(fixture.viewer.followed, 'Zz');
    await follow('');
    final marked = [
      for (final row in tester.widgetList<ListRow>(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(ListRow),
        ),
      ))
        if (row.selected) row,
    ];
    expect(marked, hasLength(1));
    expect(
      find.descendant(
        of: find.byWidget(marked.single),
        matching: find.text('Zz'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Order games marks the order there is, and the line under the '
      'name says another', (tester) async {
    fixture = await viewerOver(threeGameFile);
    await fixture.open();
    await pump(tester);
    expect(find.text('3 games'), findsOneWidget);
    unawaited(
      orderGamesOf(tester.element(find.byType(PgnViewerPanel)), fixture.viewer),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Newest first'));
    await tester.pumpAndSettle();
    expect(fixture.viewer.sort, GameOrder.dateDesc);
    expect(find.byTooltip('3 games · newest first'), findsOneWidget);
  });

  testWidgets('a game come to by its number is unfolded, scrolled to and '
      'marked', (tester) async {
    fixture = await viewerOver(_longCourse);
    await fixture.open();
    await pump(tester);
    expect(find.text('Line 195'), findsNothing);
    fixture.viewer.showGame(194);
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListRow, 'Line 195');
    expect(row.hitTestable(), findsOneWidget);
    expect(tester.widget<ListRow>(row).selected, isTrue);
    // Folded by hand it stays folded while the board stays in it.
    await tester.tap(find.text('Chapter 20'));
    await tester.pumpAndSettle();
    expect(find.text('Line 195'), findsNothing);
    fixture.viewer.showGame(3);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(ListRow, 'Line 4').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('a game come to in a file without chapters is scrolled to', (
    tester,
  ) async {
    fixture = await viewerOver(_manyGames);
    await fixture.open();
    await pump(tester);
    expect(find.text('A300 – B300'), findsNothing);
    fixture.viewer.showGame(299);
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListRow, 'A300 – B300');
    expect(row.hitTestable(), findsOneWidget);
    expect(tester.widget<ListRow>(row).selected, isTrue);
  });

  testWidgets('the row of a game being guessed does not say how it ended or '
      'its opening', (tester) async {
    fixture = await viewerOver(_matchGames);
    await fixture.open();
    await pump(tester);
    expect(find.text('1-0'), findsNWidgets(2));
    expect(find.text('B44'), findsOneWidget);
    fixture.session.showOnlyTo(const NodePath.root());
    await tester.pumpAndSettle();
    expect(find.text('1-0'), findsOneWidget);
    expect(find.text('B44'), findsNothing);
    fixture.session.showOnlyTo(null);
    await tester.pumpAndSettle();
    expect(find.text('B44'), findsOneWidget);
  });

  testWidgets('nothing under the search moves when the list is filtered, '
      'ordered or followed', (tester) async {
    fixture = await viewerOver(_matchGames);
    await fixture.open();
    await pump(tester);
    double search() => tester.getTopLeft(_searchBox).dy;
    double firstRow() => tester.getTopLeft(find.byType(ListRow).first).dy;
    final (box, row) = (search(), firstRow());
    fixture.viewer
      ..follow('Karpov, Anatoly')
      ..sortBy(GameOrder.dateDesc);
    fixture.filter.apply(
      const GameFilter(rules: [HeaderRule(value: 'Karpov')]),
    );
    await tester.pumpAndSettle();
    expect((search(), firstRow()), (box, row));
    expect(tester.takeException(), isNull);
  });

  // Under 64 KiB, so the file is read on this isolate: a widget test's
  // clock is fake, and a read on another isolate would never come back.
  testWidgets('a long file lists only the rows on screen', (tester) async {
    fixture = await viewerOver(_manyGames);
    await fixture.open();
    await pump(tester);
    expect(find.text('A1 – B1'), findsOneWidget);
    expect(find.text('A300 – B300'), findsNothing);
  });

  testWidgets('a course lists its lines under foldable chapters, the open '
      "game's chapter unfolded, each line by its own title", (tester) async {
    fixture = await viewerOver(courseFile);
    await fixture.open();
    await pump(tester);
    expect(find.text('Italian'), findsOneWidget);
    expect(find.byTooltip('2 games'), findsNWidgets(2));
    expect(find.text('Main line'), findsOneWidget);
    expect(find.text('Two Knights'), findsOneWidget);
    expect(find.text('Sicilian'), findsOneWidget);
    expect(find.text('Najdorf'), findsNothing, reason: 'folded');
    await tester.tap(find.text('Sicilian'));
    await tester.pumpAndSettle();
    expect(find.text('Najdorf'), findsOneWidget);
    await tester.tap(find.text('Najdorf'));
    await tester.pumpAndSettle();
    expect(fixture.session.game, 2);
    expect(find.text('Main line'), findsOneWidget, reason: 'stays open');
    await tester.tap(find.text('Italian'));
    await tester.pumpAndSettle();
    expect(find.text('Main line'), findsNothing);
  });

  testWidgets('a study chapter of one game is that game\'s row', (
    tester,
  ) async {
    fixture = await viewerOver(studyFile);
    await fixture.open();
    await pump(tester);
    expect(find.text('Chapter one'), findsOneWidget);
    expect(find.text('Chapter two'), findsOneWidget);
    expect(find.byTooltip('1 game'), findsNothing);
    await tester.tap(find.text('Chapter two'));
    await tester.pumpAndSettle();
    expect(fixture.session.game, 1);
  });

  testWidgets('the search unfolds the chapters it finds lines in', (
    tester,
  ) async {
    fixture = await viewerOver(courseFile);
    await fixture.open();
    await pump(tester);
    await tester.enterText(_searchBox, 'najdorf');
    await tester.pumpAndSettle();
    expect(find.text('Sicilian'), findsOneWidget);
    expect(find.text('Najdorf'), findsOneWidget);
    expect(find.text('Italian'), findsNothing);
  });
}

final _manyGames = [
  for (var i = 1; i <= 400; i++)
    '[Event "Round $i"]\n[White "A$i"]\n[Black "B$i"]\n\n1. e4 *\n\n',
].join();

/// Twenty chapters of ten lines each.
final _longCourse = [
  for (var i = 0; i < 200; i++)
    '[Event "Course"]\n[White "Chapter ${i ~/ 10 + 1}"]\n'
        '[Black "Line ${i + 1}"]\n[Result "*"]\n\n1. e4 *\n\n',
].join();

/// A course export: the chapter in `White`, the line's title in `Black`.
const courseFile = '''
[Event "Course"]
[White "Italian"]
[Black "Main line"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 *

[Event "Course"]
[White "Italian"]
[Black "Two Knights"]
[Result "*"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 *

[Event "Course"]
[White "Sicilian"]
[Black "Najdorf"]
[Result "*"]

1. e4 c5 2. Nf3 d6 *

[Event "Course"]
[White "Sicilian"]
[Black "Dragon"]
[Result "*"]

1. e4 c5 2. Nf3 g6 *
''';

/// A Lichess study export: one game a chapter, named in `ChapterName`.
const studyFile = '''
[Event "My study: Chapter one"]
[ChapterName "Chapter one"]
[Result "*"]

1. d4 d5 *

[Event "My study: Chapter two"]
[ChapterName "Chapter two"]
[Result "*"]

1. c4 e5 *
''';

/// Three games of Carlsen's, as White, Black and White.
const _carlsenGames = '''
[Event "Open"]
[White "Carlsen, Magnus"]
[Black "Nakamura, Hikaru"]

1. e4 e5 *

[Event "Open"]
[White "Caruana, Fabiano"]
[Black "Carlsen, Magnus"]

1. d4 d5 *

[Event "Open"]
[White "Carlsen, Magnus"]
[Black "Giri, Anish"]

1. c4 e5 *
''';

/// One player's finished games, with either colour.
const _kasparovGames = '''
[Event "Wch U16"]
[White "Chandler, Murray G"]
[Black "Kasparov, Gary"]
[Result "1-0"]

1. e4 c5 1-0

[Event "Wch U16"]
[White "Kasparov, Gary"]
[Black "Galle, Andre"]
[Result "1-0"]

1. d4 d5 1-0

[Event "Wch U16"]
[White "Kasparov, Gary"]
[Black "Grinberg, Nir"]
[Result "1/2-1/2"]

1. d4 Nf6 1/2-1/2
''';

/// Every reading place saved, in order.
final class _Places implements ViewerPlaces {
  final perspectives = <Perspective>[];

  @override
  Future<ReadingPlace?> load(String path) async => null;

  @override
  Future<void> save(String path, ReadingPlace place) async =>
      perspectives.add(place.perspective);
}
