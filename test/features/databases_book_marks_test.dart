import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/features/databases/position_board.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/workspace/book/book_mark.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_rows.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/book_moves_fixture.dart';
import '../support/databases_page.dart';
import '../support/scripted_corpus.dart';
import '../support/scripted_explorer.dart' show startAnswer;
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

const _someGames = (
  games: 250,
  unindexed: 0,
  unplaced: 0,
  bytes: 3 << 20,
  firstDate: '',
  lastDate: '',
  firstIssue: 0,
  lastIssue: 0,
  imports: 0,
);

/// A database whose games all play on from the first position.
final class _Corpus extends ScriptedCorpus {
  _Corpus() {
    counted = _someGames.games;
    positions[Fen.initial.position] = (
      games: PositionGames.none,
      answer: startAnswer,
    );
  }

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async =>
      const CorpusRead(_someGames);

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async => const CorpusRead((games: [], more: false));

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusRead('1. e4 *');

  @override
  Future<CorpusResult<(int, int)>> importPgn(
    String source,
    String path,
  ) async => const CorpusRead((0, 0));
}

const _white = '''
// Color: White

[Event "Open games"]
[Result "*"]

1. e4 {Best by test.} (1. b4) *
''';

const _black = '''
// Color: Black

[Event "Sicilian"]
[Result "*"]

1. d4 d5 *
''';

/// The table's row for the move [san].
Finder _row(String san) =>
    find.ancestor(of: find.text(san), matching: find.byType(ExplorerMoveRow));

/// The player's own book in the Databases table, which counts other
/// people's games.
void main() {
  late BookMovesFixture mine;
  late PositionBoard board;

  Future<void> show(WidgetTester tester) async {
    final library = DatabaseLibrary(
      path: '/master_games.db',
      corpus: _Corpus(),
      picker: ScriptedPicker('/games.pgn'),
      documents: ScriptedDocumentStore(),
      collections: '/collections',
      pending: PendingWrites(),
      measureWith: (_) async => const [],
    );
    addTearDown(library.dispose);
    board = PositionBoard(library);
    addTearDown(board.dispose);
    mine = BookMovesFixture({'Open games': _white, 'Sicilian': _black});
    addTearDown(mine.dispose);
    // Chapters are parsed off the UI isolate, outside the test's clock.
    await tester.runAsync(() async {
      mine.moves.watch();
      while (mine.moves.chapters(Side.white).isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      DatabasesPage(library, board: board, book: mine.moves),
    );
    await tester.runAsync(library.refresh);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  final marks = find.byType(BookMark);
  Finder inRow(String san, Finder what) =>
      find.descendant(of: _row(san), matching: what);

  testWidgets('the player’s own moves are marked, and one no game found '
      'played has a row', (tester) async {
    await show(tester);
    expect(
      [for (final mark in tester.widgetList<BookMark>(marks)) mark.tip],
      ['In Mine · Open games: Best by test.', 'In Mine · Open games'],
    );
    expect(inRow('e4', marks), findsOneWidget);
    expect(inRow('b4', marks), findsOneWidget);
    expect(inRow('b4', find.text('–')), findsOneWidget);

    // From the other side it is that side's book.
    board.flip();
    await tester.pump();
    expect(find.text('b4'), findsNothing);
    expect(inRow('d4', marks), findsOneWidget);
    expect(marks, findsOneWidget);
  });

  testWidgets('the row under the pointer is drawn on the board', (
    tester,
  ) async {
    await show(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('b4')));
    await tester.pump();
    expect(board.pointed.value, (from: Fen.initial, uci: 'b2b4'));
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(board.pointed.value, isNull);
  });
}
