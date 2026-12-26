import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/explorer_answer.dart';
import 'package:chess_auto_prep/chess/explorer_choice.dart';
import 'package:chess_auto_prep/storage/master_book.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_corpus.dart';
import '../support/scripted_explorer.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

/// A database with games, of which every search finds none.
final class _Corpus extends ScriptedCorpus {
  @override
  Future<CorpusResult<CorpusSize>> size(String path) async => const CorpusRead((
    games: 3,
    unindexed: 0,
    unplaced: 0,
    bytes: 100,
    firstDate: '',
    lastDate: '',
    firstIssue: 0,
    lastIssue: 0,
    imports: 0,
  ));

  @override
  Future<CorpusResult<CorpusPage>> search(
    String path,
    CorpusFilter filter, {
    PositionGames? among,
    Future<void>? cancel,
  }) async => const CorpusRead((games: [], more: false));

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusFailure('no games');

  @override
  Future<CorpusResult<(int, int)>> importPgn(
    String source,
    String path,
  ) async => const CorpusRead((0, 0));
}

void main() {
  testWidgets('database mode keeps the workspace and its navigation history', (
    tester,
  ) async {
    final app = WindowFixture();
    addTearDown(app.dispose);
    await app.pumpShell(tester);
    await app.requests.open(kidMain);
    final chapter = app.parts.session.chapter;
    app.requests.switchTo(Mode.databases);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Import PGN…'), findsOneWidget);
    expect(app.parts.session.chapter, same(chapter));
    await app.requests.back();
    await tester.pumpAndSettle();
    expect(app.requests.mode, Mode.repertoires);
    expect(app.parts.session.chapter, same(chapter));
    expect(tester.takeException(), isNull);
  });

  testWidgets('from the TWIC table the board’s position opens in Databases '
      'with the moves that led there, and Back returns to the board', (
    tester,
  ) async {
    final app = WindowFixture(
      masterGames: '/master_games.db',
      masterCorpus: _Corpus(),
    );
    addTearDown(app.dispose);
    final moves = [
      '1. e4 e5',
      for (var n = 2; n < 17; n++) '$n. ${n.isEven ? 'Nf3 Nf6' : 'Ng1 Ng8'}',
    ].join(' ');
    final text =
        '// Color: White\n\n[Event "Long"]\n[Result "*"]\n\n$moves *\n';
    app.store.documents[kidMain] = Opened(text, scriptedRevision(text));
    (app.parts.env.masterBook as ScriptedBook).answer = (_, _) =>
        const BookFound(ExplorerAnswer.empty);
    await app.pumpShell(tester);
    await app.requests.open(kidMain);
    app.session.cursor.toEnd();
    app.explorer.choose(const ExplorerChoice(source: ExplorerSource.twic));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open tools and arrange panes').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Explorer'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(RegExp('^Search in Databases')));
    await tester.pumpAndSettle();

    expect(app.requests.mode, Mode.databases);
    final position = app.session.cursor.fen;
    expect(app.parts.databases.filter.rules.position, position);
    expect(app.parts.databases.filter.rules.active, isEmpty);
    expect(tester.widget<BoardView>(find.byType(BoardView)).fen, position);
    await tester.tap(find.byTooltip('Back (←)'));
    await tester.pumpAndSettle();
    expect(app.parts.databases.filter.rules.position!.ply, position.ply - 1);
    await app.requests.back();
    await tester.pumpAndSettle();
    expect(app.requests.mode, Mode.repertoires);
    expect(app.session.cursor.fen, position);
  });
}
