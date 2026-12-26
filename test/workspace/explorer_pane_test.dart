import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/explorer_choice.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/net/lichess_explorer.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/my_games_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/book/book_mark.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_shelf.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_tree.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_pane.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_rows.dart';
import 'package:chess_auto_prep/workspace/explorer/file_filter.dart';
import 'package:chess_auto_prep/workspace/explorer/local_games.dart';
import 'package:chess_auto_prep/workspace/explorer/opening_names.dart';
import 'package:chessground/chessground.dart' show StaticChessboard;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/books_fixture.dart';
import '../support/my_games_fixture.dart';
import '../support/scripted_explorer.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

const chapter = '''
// Color: White

[Event "Open"]
[Result "*"]

1. e4 e5 *
''';

void main() {
  late SessionFixture fixture;
  late SettingsStore settings;
  late ScriptedExplorerApi lichess;
  late ScriptedBook book;
  late Explorer explorer;
  final opened = <ExplorerGame>[];

  setUp(() async {
    fixture = await openSession(chapter);
    settings = SettingsStore();
    lichess = ScriptedExplorerApi();
    book = ScriptedBook(present: true);
    opened.clear();
  });

  tearDown(() {
    settings.dispose();
    fixture.dispose();
  });

  /// The owner is made inside the test body, so its futures run under the
  /// test's clock. [beside] are other chapters of the book, by name.
  Future<void> show(
    WidgetTester tester, {
    LocalGames? thisFile,
    SavedGames? myGames,
    Future<bool> Function(BuildContext)? onLogIn,
    Future<bool> Function(BuildContext)? onDownloadTwic,
    ValueChanged<GameFilter>? onSearchGames,
    OpeningNames? openings,
    double width = 960,
    Map<String, String> beside = const {},
  }) async {
    final names = openings ?? OpeningNames(() async => const []);
    addTearDown(names.dispose);
    explorer = explorerOver(
      fixture.session,
      settings: settings,
      lichess: lichess,
      book: book,
      thisFile: thisFile,
      myGames: myGames,
    );
    addTearDown(explorer.dispose);
    final games = gamesOver(fixture.store, lichess: lichess, book: book);
    addTearDown(games.dispose);
    final books = booksWith(beside.isEmpty ? null : {'KID'});
    for (final MapEntry(key: name, value: text) in beside.entries) {
      fixture.store.documents[chapterRef('KID', name)] = Opened(
        text,
        scriptedRevision(text),
      );
    }
    final tree = RepertoireTree(
      session: fixture.session,
      shelf: RepertoireShelf(
        files: ScriptedFiles(
          listing: Repertoires([
            if (beside.isNotEmpty) folder('KID', ['Main', ...beside.keys]),
          ]),
        ),
        documents: fixture.store,
      ),
      books: books,
    );
    addTearDown(tree.dispose);
    await tester.binding.setSurfaceSize(const Size(1000, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: SizedBox(
                  // The test font's letters are square: six sources need
                  // the room.
                  width: width,
                  child: ExplorerPane(
                    session: fixture.session,
                    explorer: explorer,
                    games: games,
                    tree: tree,
                    books: books,
                    openings: names,
                    onOpenGame: opened.add,
                    onLogIn: onLogIn,
                    onDownloadTwic: onDownloadTwic,
                    onSearchGames: onSearchGames,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('names the opening the board is in over the table, on a line '
      'that is there before the book names anything', (tester) async {
    final openings = OpeningNames(
      () async => ['eco\tname\tpgn\nC20\tKing\'s Pawn Game\t1. e4 e5\n'],
    );
    await tester.runAsync(openings.load);
    await show(tester, openings: openings);
    final name = find.byKey(const ValueKey('explorer-opening'));
    expect(tester.widget<Text>(name).data, '');
    final tableAt = tester.getTopLeft(find.text('Move')).dy;
    fixture.session.cursor.toEnd();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(name).data, "C20 King's Pawn Game");
    expect(tester.getTopLeft(find.text('Move')).dy, tableAt);
  });

  testWidgets('shows the databases, the moves with their games and shares, a '
      'tick on the one the chapter plays, the totals and the games', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Masters'), findsOneWidget);
    expect(find.text('Move'), findsOneWidget);
    expect(find.textContaining('e4'), findsOneWidget);
    expect(find.text('180 · 60%'), findsOneWidget);
    expect(find.text('120 · 40%'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget, reason: 'e4 only');
    expect(find.text('Σ'), findsOneWidget);
    expect(find.text('300'), findsOneWidget);
    expect(find.byType(ResultBar), findsNWidgets(3));
    expect(find.text('56%'), findsOneWidget, reason: 'e4: 100 of 180 white');
    expect(find.text('Carlsen (2830) – Nakamura (2780)'), findsOneWidget);
    expect(find.byTooltip('M. Carlsen – H. Nakamura'), findsOneWidget);
    expect(find.text('1-0'), findsOneWidget);
    expect(find.text('2024'), findsOneWidget);
  });

  testWidgets('a move another chapter of the book plays is marked too, and one '
      'the database does not list has a row under the others', (tester) async {
    await show(
      tester,
      beside: {
        'Flank': '''
// Color: White

[Event "Flank"]
[Result "*"]

1. d4 {Now and then.} d5 *

[Event "Flank"]
[Result "*"]

1. b3 *
''',
      },
    );
    String tipOn(String move) => tester
        .widget<BookMark>(
          find.descendant(
            of: find.ancestor(
              of: find.text(move),
              matching: find.byType(ExplorerMoveRow),
            ),
            matching: find.byType(BookMark),
          ),
        )
        .tip;
    expect(tipOn('e4'), 'In Main');
    expect(tipOn('d4'), 'In Flank: Now and then.');
    expect(tipOn('b3'), 'In Flank');
    expect(find.text('–'), findsOneWidget, reason: 'no games for b3');
    expect(
      tester.getTopLeft(find.text('b3')).dy,
      greaterThan(tester.getTopLeft(find.text('d4')).dy),
    );
    expect(
      tester.getTopLeft(find.text('b3')).dy,
      lessThan(tester.getTopLeft(find.text('Σ')).dy),
    );
    final marks = find.byType(BookMark);
    expect(
      {
        for (var i = 0; i < marks.evaluate().length; i++)
          tester.getTopLeft(marks.at(i)).dx,
      },
      hasLength(1),
      reason: 'the ticks are one column, with a bar beside them or not',
    );
    await tester.tap(find.text('b3'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.san, 'b3');
  });

  testWidgets('where the database has no games the book\'s moves are still '
      'listed', (tester) async {
    lichess.answer = (_) => const ExplorerFetched(ExplorerAnswer.empty);
    await show(tester);
    expect(find.text('No games found for this position.'), findsOneWidget);
    expect(find.text('e4'), findsOneWidget);
    expect(find.byType(BookMark), findsOneWidget);
  });

  testWidgets('the narrowest pane keeps the moves and their games, and leaves '
      'out the bars', (tester) async {
    // In the fonts the player sees: the test font is wider than any.
    await tester.runAsync(loadAppFonts);
    await show(tester, width: paneMinWidth - 2 * Space.xs);
    expect(tester.takeException(), isNull);
    expect(find.text('180 · 60%'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byType(ResultBar), findsNothing);
    final move = find.textContaining('e4').first;
    expect(tester.getSize(move).width, greaterThan(20));
  });

  testWidgets('resting on a move draws it on the board, floating nothing, '
      'until the board moves on under the still pointer', (tester) async {
    lichess.answer = (query) =>
        ExplorerFetched(query.fen == Fen.initial ? startAnswer : afterE4Answer);
    await show(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.textContaining('d4')));
    expect(fixture.session.cursor.pointed.value, (
      from: Fen.initial,
      uci: 'd2d4',
    ));
    await tester.pump(previewDelay);
    expect(find.byType(StaticChessboard), findsNothing);
    fixture.session.cursor.forward();
    await tester.pumpAndSettle();
    expect(find.textContaining('d4'), findsNothing, reason: 'its row is gone');
    expect(fixture.session.cursor.pointed.value, isNull);
  });

  testWidgets('clicking a move plays it into the document', (tester) async {
    await show(tester);
    await tester.tap(find.textContaining('d4'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.san, 'd4');
    expect(fixture.onDisk, contains('d4'), reason: 'written');
  });

  testWidgets('clicking a game asks for it to be opened', (tester) async {
    await show(tester);
    await tester.tap(find.textContaining('Carlsen'));
    expect(opened.single.id, 'abcd1234');
  });

  testWidgets('the databases sit side by side at the top; Filters unfolds '
      'the chosen one\'s chips and is always called Filters', (tester) async {
    await show(tester);
    expect(find.text('Masters'), findsOneWidget);
    expect(find.text('TWIC'), findsOneWidget);
    expect(find.text('Filters'), findsNothing, reason: 'Masters has none');
    await tester.tap(find.text('Lichess'));
    await tester.pumpAndSettle();
    expect(settings.value.explorer.source, ExplorerSource.lichess);
    expect(lichess.asked.last.choice.source, ExplorerSource.lichess);
    expect(find.text('Blitz Rapid Classical · 2000+'), findsNothing);
    expect(find.text('Speed'), findsNothing, reason: 'folded');
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('Speed'), findsOneWidget);
    await tester.tap(find.text('Bullet'));
    await tester.pumpAndSettle();
    expect(settings.value.explorer.speeds, contains(LichessSpeed.bullet));
    await tester.tap(find.text('1600'));
    await tester.pumpAndSettle();
    expect(settings.value.explorer.ratings, contains(1600));
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    expect(find.text('Speed'), findsNothing);
    expect(find.text('Filters'), findsOneWidget, reason: 'not the settings');
    await tester.tap(find.text('TWIC'));
    await tester.pumpAndSettle();
    expect(settings.value.explorer.source, ExplorerSource.twic);
    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Classical OTB only'));
    await tester.pumpAndSettle();
    expect(settings.value.explorer.classicalOnly, isTrue);
  });

  testWidgets('too narrow for the databases side by side, they are one box '
      'to type or pick a database in', (tester) async {
    await show(tester, width: 300);
    expect(find.byType(SegmentedButton<ExplorerSource>), findsNothing);
    final box = find.byType(ChoiceField);
    expect(box, findsOneWidget);
    // Its name, on the box's edge, is all there, and so is the table's.
    expect(
      tester.getTopLeft(find.text('Database')).dy,
      greaterThanOrEqualTo(tester.getTopLeft(find.byType(ExplorerPane)).dy),
    );
    final header = tester.renderObject<RenderParagraph>(find.text('W / D / B'));
    expect(header.size.height, lessThan(explorerHeaderHeight));
    expect(
      find.descendant(of: box, matching: find.text('Masters')),
      findsOneWidget,
    );
    await tester.tap(box);
    await tester.pumpAndSettle();
    await tester.tap(find.text('TWIC').last);
    await tester.pumpAndSettle();
    expect(settings.value.explorer.source, ExplorerSource.twic);
    expect(tester.takeException(), isNull);
  });

  testWidgets('beside the moves in a small window the database and what goes '
      'with it are one line, and the bars have the room of the shares', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    final asked = <GameFilter>[];
    var downloads = 0;
    await show(
      tester,
      width: 246,
      onSearchGames: asked.add,
      onDownloadTwic: (_) async {
        downloads++;
        return false;
      },
    );
    explorer.choose(explorer.choice.copyWith(source: ExplorerSource.twic));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(ChoiceField));
    for (final tip in ['Download TWIC…', 'Filters']) {
      final button = tester.getRect(find.byTooltip(tip));
      expect(button.top, greaterThanOrEqualTo(box.top), reason: tip);
      expect(button.bottom, lessThanOrEqualTo(box.bottom), reason: tip);
      expect(button.right, lessThanOrEqualTo(246));
    }
    await tester.tap(find.byTooltip('Download TWIC…'));
    expect(downloads, 1);
    await tester.tap(find.byTooltip(RegExp('^Search in Databases')));
    expect(asked, [GameFilter.none]);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Classical OTB only'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('Filters'),
              matching: find.byType(IconButton),
            ),
          )
          .isSelected,
      isTrue,
      reason: 'the table is narrowed',
    );

    expect(find.text('W / D / B'), findsOneWidget);
    expect(find.text('180'), findsOneWidget);
    expect(find.byTooltip('180 · 60%'), findsOneWidget);
    expect(find.text('56%'), findsOneWidget, reason: 'a bar worth reading');
    expect(tester.takeException(), isNull);
  });

  testWidgets('in a card of its own the six databases are one row of whole '
      'words', (tester) async {
    await tester.runAsync(loadAppFonts);
    final files = ScriptedLocalGames();
    final mine = ScriptedLocalGames();
    addTearDown(files.dispose);
    addTearDown(mine.dispose);
    // The card in a window 1280 wide.
    await show(tester, width: 502, thisFile: files, myGames: mine);
    expect(find.byType(ChoiceField), findsNothing);
    final heights = {
      for (final source in ExplorerSource.values)
        tester.getRect(find.text(source.title)).height.roundToDouble(),
    };
    expect(heights, hasLength(1), reason: 'all of one size');
    expect(heights.single, inInclusiveRange(16, 24), reason: 'on one line');
  });

  testWidgets('This file is the open file\'s games and My games the '
      'user\'s saved ones, each with its games under the moves', (
    tester,
  ) async {
    final filter = FileFilter(fixture.session, delay: Duration.zero);
    addTearDown(filter.dispose);
    final thisFile = FileTree(filter: filter);
    addTearDown(thisFile.dispose);
    final saved = ScriptedDocumentStore();
    final cache = GamesCache(saved, folder: '/games_library');
    const mine =
        '[Event "Rated blitz game"]\n[Site "https://lichess.org/Mine1234"]\n'
        '[Date "2026.09.01"]\n[White "Me"]\n[Black "Rival"]\n'
        '[Result "0-1"]\n\n1. d4 d5 0-1\n';
    saved.documents[cache.refFor(GameSite.lichess, 'Me')] = Opened(
      mine,
      scriptedRevision(mine),
    );
    final myGames = MyGamesTree(
      accounts: MemoryAccounts({GameSite.lichess: const Account('Me')}),
      cache: cache,
    );
    addTearDown(myGames.dispose);
    await show(tester, thisFile: thisFile, myGames: myGames);

    await tester.tap(find.text('This file'));
    await tester.pumpAndSettle();
    expect(find.text('e4'), findsOneWidget);
    expect(find.text('1 · 100%'), findsOneWidget);
    expect(find.text('1 game'), findsOneWidget, reason: 'the summary');
    expect(find.text('Masters'), findsOneWidget, reason: 'the row stays');
    expect(lichess.asked.map((q) => q.choice.source), [ExplorerSource.masters]);

    await tester.tap(find.text('My games'));
    await tester.pumpAndSettle();
    expect(find.text('d4'), findsOneWidget);
    expect(find.text('1 · 100%'), findsOneWidget);
    expect(find.text('e4'), findsOneWidget, reason: 'the chapter plays it');
    expect(find.text('–'), findsOneWidget, reason: 'and no game here did');
    expect(find.text('Me – Rival'), findsOneWidget);
    expect(find.text('0-1'), findsOneWidget);
    await tester.tap(find.text('Me – Rival'));
    expect(opened.single.id, 'lichess_Mine1234');
  });

  testWidgets('an empty position with a partial account read offers a retry', (
    tester,
  ) async {
    final myGames = ScriptedLocalGames()
      ..state = const TreeBuilt(notice: 'Could not read your Lichess games.')
      ..answer = ExplorerAnswer.empty;
    addTearDown(myGames.dispose);
    await show(tester, myGames: myGames);
    await tester.tap(find.text('My games'));
    await tester.pumpAndSettle();
    expect(find.text('Could not read your Lichess games.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(myGames.forgotten, 1);
  });

  testWidgets(
    'authentication rejection offers login and retries after success',
    (tester) async {
      lichess.answer = (_) =>
          const ExplorerNotFetched(ExplorerProblem.rejected);
      var logins = 0;
      await show(
        tester,
        onLogIn: (_) async {
          logins++;
          lichess.answer = (_) => const ExplorerFetched(startAnswer);
          return true;
        },
      );
      expect(find.text('Log in to Lichess…'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      await tester.tap(find.text('Log in to Lichess…'));
      await tester.pumpAndSettle();
      expect(logins, 1);
      expect(explorer.state, isA<ExplorerShown>());
    },
  );

  testWidgets('missing TWIC offers download then shows the downloaded games', (
    tester,
  ) async {
    book = ScriptedBook(answer: (_, _) => const BookAbsent());
    var downloads = 0;
    await show(
      tester,
      onDownloadTwic: (_) async {
        downloads++;
        book.answer = (_, _) => const BookFound(startAnswer);
        return true;
      },
    );
    await tester.tap(find.text('TWIC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download TWIC…'));
    await tester.pumpAndSettle();
    expect(downloads, 1);
    expect(explorer.state, isA<ExplorerShown>());
  });

  testWidgets('one button searches the master games for the position: where '
      'the TWIC table stops, and under the moves a quicker order reached', (
    tester,
  ) async {
    fixture = await openSession(
      '[Event "Long"]\n[Result "*"]\n\n'
      '${[for (var n = 1; n < 17; n++) '$n. ${n.isOdd ? 'Nf3 Nf6' : 'Ng1 Ng8'}'].join(' ')} *\n',
    );
    fixture.session.cursor.toEnd();
    final asked = <GameFilter>[];
    book.answer = (_, _) => const BookFound(ExplorerAnswer.empty);
    await show(tester, onSearchGames: asked.add);
    await tester.tap(find.text('TWIC'));
    await tester.pumpAndSettle();
    expect(find.text('The TWIC table stops at move 15.'), findsOneWidget);
    await tester.tap(find.text('Search in Databases'));
    expect(asked.single, GameFilter.none);

    book.answer = (_, _) => const BookFound(startAnswer);
    explorer.choose(explorer.choice.copyWith(classicalOnly: true));
    await tester.pumpAndSettle();
    expect(find.text('180 · 60%'), findsOneWidget);
    expect(
      find.text('Only games that got here by move 15 are counted.'),
      findsOneWidget,
    );
    final search = find.text('Search in Databases').hitTestable();
    expect(
      search,
      findsOneWidget,
      reason: 'over the table, whatever its length',
    );
    await tester.tap(search);
    expect(asked.last.rules.single.field, gameTypeField);
  });

  testWidgets('a failure is a sentence with Try again, and the table comes '
      'when the answer does', (tester) async {
    lichess.answer = (_) =>
        const ExplorerNotFetched(ExplorerProblem.unreachable);
    await show(tester);
    expect(
      find.text(
        'Could not reach the Lichess database — it needs a connection. '
        'TWIC works offline.',
      ),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // What the book plays needs no connection.
    expect(find.text('e4'), findsOneWidget);
    expect(find.byType(BookMark), findsOneWidget);
    lichess.answer = (_) => const ExplorerFetched(startAnswer);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('180 · 60%'), findsOneWidget);
  });

  testWidgets('a rating whose bar part is narrow carries no number', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: const Scaffold(
          body: SizedBox(
            width: 300,
            child: ResultBar(white: 95, draws: 3, black: 2),
          ),
        ),
      ),
    );
    expect(find.text('95%'), findsOneWidget);
    expect(find.text('3%'), findsNothing);
  });

  testWidgets('a part too narrow for its number is still drawn full height', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: ResultBar(white: 60, draws: 5, black: 35),
            ),
          ),
        ),
      ),
    );
    final draws = find.byWidgetPredicate(
      (w) => w is ColoredBox && w.color == resultBarDraw,
    );
    expect(tester.getSize(draws).height, explorerBarHeight);
    expect(find.text('5%'), findsNothing);
  });
}
