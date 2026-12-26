import 'dart:async';

import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/features/databases/database_library.dart';
import 'package:chess_auto_prep/storage/master_corpus.dart';
import 'package:chess_auto_prep/storage/master_lines.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/ui/search_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/databases_page.dart';
import '../support/scripted_corpus.dart';
import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';

CorpusGame _game(int id, String white) => (
  id: id,
  white: white,
  black: 'Bob',
  event: 'Club',
  date: '2026.09.27',
  eco: 'C20',
  result: '1-0',
  whiteElo: 2400,
  blackElo: 2300,
  moves: '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6',
);

/// Answers every search from two games, filtered by player as typed.
final class _Corpus extends ScriptedCorpus {
  final searched = <CorpusFilter>[];

  @override
  Future<CorpusResult<CorpusSize>> size(String path) async => const CorpusRead((
    games: 2,
    unindexed: 0,
    unplaced: 0,
    bytes: 100,
    firstDate: '2026.09.27',
    lastDate: '2026.09.27',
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
  }) async {
    searched.add(filter);
    return CorpusRead((
      games: [
        for (final game in [_game(1, 'Alice'), _game(2, 'Carol')])
          if (game.white.contains(ruleValue(filter, playerField))) game,
      ],
      more: false,
    ));
  }

  @override
  Future<CorpusResult<String>> game(String path, int id) async =>
      const CorpusRead('1. e4 *');

  @override
  Future<CorpusResult<(int, int)>> importPgn(
    String source,
    String path,
  ) async => const CorpusRead((5, 0));
}

/// The box a player is searched for with.
Finder _value() => find.descendant(
  of: find.byType(SearchField),
  matching: find.byType(TextField),
);

void main() {
  testWidgets('the player box says what the list shows after an import', (
    tester,
  ) async {
    final corpus = _Corpus();
    final library = DatabaseLibrary(
      path: '/master_games.db',
      corpus: corpus,
      picker: ScriptedPicker('/games.pgn'),
      documents: ScriptedDocumentStore(),
      collections: '/collections',
      pending: PendingWrites(),
    );
    addTearDown(library.dispose);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(DatabasesPage(library));
    await tester.runAsync(library.refresh);
    await tester.pump();

    await tester.enterText(_value(), 'Alice');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('Alice (2400) – Bob (2300)'), findsOneWidget);
    expect(find.text('Carol (2400) – Bob (2300)'), findsNothing);

    // The box follows a filter changed from outside even with the caret in it.
    unawaited(library.importFile());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    final shown = tester.widget<TextField>(_value()).controller!.text;
    expect(library.message, 'Imported 5 games · 0 skipped.');
    expect(shown, ruleValue(library.filter, playerField));
    final listed = find.text('Carol (2400) – Bob (2300)').evaluate().isNotEmpty;
    expect(listed, shown.isEmpty);
  });
}
