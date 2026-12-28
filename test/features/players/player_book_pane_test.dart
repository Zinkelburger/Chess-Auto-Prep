// The My book tab: a row for every way the person goes into the user's book,
// how likely, how it went, and how far the book goes or that it stops; what
// its buttons and rows do; and, with nothing to list, the one line that says
// why and the one thing that helps.
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/likely_lines.dart';
import 'package:chess_auto_prep/features/players/player_analysis.dart';
import 'package:chess_auto_prep/features/players/player_book.dart';
import 'package:chess_auto_prep/features/players/player_book_pane.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/opponent_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/window_fixture.dart';

const _spanish = '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6';
const _scotch = '1. e4 e5 2. Nf3 Nc6 3. d4 exd4';

void main() {
  late WindowFixture w;
  final opened = <LikelyLine>[], added = <LikelyLine>[];
  final places = <BookSpot>[];
  final picks = <LinePick>[];
  var books = 0, more = 0;

  setUp(() {
    for (final list in [opened, added, places, picks]) {
      list.clear();
    }
    books = more = 0;
    w = WindowFixture();
    const text = '// Color: Black\n\n[Event "1"]\n\n$_spanish *\n';
    w.store.documents[kidMain] = Opened(text, scriptedRevision(text));
  });
  tearDown(() => w.dispose());

  PlayerAnalysis analysis() => w.parts.players.analysis;

  /// Alex's games read, [white] of them as White and [black] as Black, and
  /// the pane up with the book read.
  Future<void> show(
    WidgetTester tester, {
    List<(int, String)>? white,
    List<(int, String)> black = const [],
    String? search,
    double width = 560,
    double textScale = 1,
  }) async {
    await tester.runAsync(() async {
      await w.parts.books.load();
      await w.library.refresh();
      if (white == null) return;
      final games = gamesOfAlex(white) + gamesOfAlex(black, side: Side.black);
      const ref = DocumentRef('/collections/alex.pgn');
      w.store.documents[ref] = Opened(games, scriptedRevision(games));
      final alex = Player.create('Alex').edited({
        'pgn_files': [ref.path],
      });
      await analysis().select(alex);
    });
    if (search != null) analysis().search(search);
    await tester.binding.setSurfaceSize(Size(width, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        builder: (context, app) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: app!,
        ),
        home: Scaffold(
          body: PlayerBookPane(
            book: w.parts.players.book,
            session: w.session,
            bookChip: const Text('The book'),
            onOpen: opened.add,
            onBook: places.add,
            onAddLine: added.add,
            onTrain: picks.add,
            onBooks: () => books++,
            onGames: (_) => (label: 'Get games', run: () => more++),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }

  FilledButton train(WidgetTester tester) => tester.widget<FilledButton>(
    find.widgetWithText(FilledButton, 'Train these lines'),
  );

  testWidgets('a row for each way: its moves, how often and how it went, and '
      'how far the book goes or that it has a gap', (tester) async {
    await show(
      tester,
      white: [(15, _spanish), (5, _scotch)],
      black: [(3, '1. e4 c5')],
    );
    expect(find.text('1 gap'), findsOneWidget);
    expect(find.text('1.e4 e5 2.Nf3 Nc6 3.Bb5'), findsOneWidget);
    expect(find.text('Main'), findsWidgets);
    expect(find.text('15'), findsOneWidget);
    expect(find.byTooltip('+15 =0 −0'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('move 3'), findsOneWidget);
    expect(find.text('1.e4 e5 2.Nf3 Nc6 3.d4'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(
      find.byTooltip(
        'Your book has no answer to 3.d4 (5 games). Click to open it there.',
      ),
      findsOneWidget,
    );
    expect(find.text('Get games'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the columns grow with the text', (tester) async {
    double width(String words) => tester.getSize(find.text(words)).width;
    await show(tester, white: [(15, _spanish)]);
    const names = ['Likely', 'Book to', 'move 3'];
    final normal = [for (final name in names) width(name)];
    await show(tester, textScale: 1.5);
    expect(
      [for (final name in names) width(name)],
      [for (final width in normal) width * 1.5],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row opens their game there, its gap the book, its menu '
      'either, and the button trains the lines', (tester) async {
    await show(tester, white: [(15, _spanish), (5, _scotch)]);
    await tester.tap(find.text('1.e4 e5 2.Nf3 Nc6 3.d4'));
    expect(opened.single.sans.last, 'd4');
    await tester.tap(find.text('gap'));
    expect(places.single.chapter, kidMain);
    expect(places.single.sans, ['e4', 'e5', 'Nf3', 'Nc6']);
    expect(opened, hasLength(1), reason: 'the gap is not the row');

    await tester.tap(find.byTooltip('Line actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to prep study'));
    await tester.pumpAndSettle();
    expect(added.single.sans.last, 'Bb5');
    await tester.tap(find.byTooltip('Line actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in Repertoires'));
    await tester.pumpAndSettle();
    expect(places.last.sans.last, 'Bb5');

    await tester.tap(find.text('Train these lines'));
    expect(
      picks.single(trainedLines({'Main': '[Event "1"]\n\n$_spanish *\n'})),
      hasLength(1),
    );
  });

  testWidgets('the other colour is a click away, and says what it has', (
    tester,
  ) async {
    await show(tester, white: [(3, '1. d4 d5')], black: [(12, '1. e4 c5')]);
    await tester.tap(find.text('Black: your book has no White repertoire'));
    await tester.pump();
    expect(analysis().side, Side.black);
    expect(find.text('Your book has no White repertoire.'), findsOneWidget);
    expect(train(tester).onPressed, isNull);
    await tester.tap(find.text('Choose book'));
    expect(books, 1);
    analysis().setSide(Side.white);
    await tester.pump();
    expect(find.text('3 games · 1 gap'), findsOneWidget);
  });

  testWidgets('with a handful of games, offers to get more', (tester) async {
    await show(tester, white: [(3, _spanish)]);
    expect(find.text('3 games'), findsOneWidget);
    expect(find.text('No games as Black'), findsOneWidget);
    await tester.tap(find.text('Get games'));
    expect(more, 1);
  });

  testWidgets('with no games of the colour asked for, says how many of the '
      'other there are', (tester) async {
    await show(tester, white: const [], black: [(4, '1. e4 c5')]);
    expect(analysis().side, Side.black, reason: 'the one they have');
    analysis().setSide(Side.white);
    await tester.pump();
    expect(find.text('No games as White, 4 as Black.'), findsOneWidget);
    await tester.tap(find.text('Show Black'));
    expect(analysis().side, Side.black);
  });

  testWidgets('with nobody open, no games, or none left by the filters, says '
      'so and trains nothing', (tester) async {
    await show(tester);
    expect(find.text('No games read yet.'), findsOneWidget);
    expect(train(tester).onPressed, isNull);
    await show(tester, white: const []);
    expect(find.text('This player has no games yet.'), findsOneWidget);
    await show(tester, white: [(12, _spanish)], search: 'nobody');
    expect(find.text('No games match. Loosen the filters.'), findsOneWidget);
    expect(train(tester).onPressed, isNull);
  });

  testWidgets('a book their games never go into says so', (tester) async {
    await show(tester, white: const [], black: [(12, '1. e4 c5')]);
    const text =
        '// Color: White\n\n[Event "1"]\n[SetUp "1"]\n'
        '[FEN "4k3/8/8/8/8/8/8/4K3 w - - 0 1"]\n\n1. Kd2 Kd7 *\n';
    w.store.documents[kidMain] = Opened(text, scriptedRevision(text));
    w.shelf.forget();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(find.text('None of them go into your White book.'), findsOneWidget);
    expect(train(tester).onPressed, isNull);
  });

  testWidgets('in a narrow pane a row keeps its last moves', (tester) async {
    await show(tester, white: [(15, _spanish), (5, _scotch)], width: 320);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('3.Bb5'), findsOneWidget);
  });
}
