// The positions table's header and rows: the column the table is sorted by
// carries the arrow, pointing the way it sorts, and a position's line says
// its unfinished games and its engine score. (Sorting by a column's name is
// in shell_players_test.dart.)
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/opening_index.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/features/players/analysis_rows.dart';
import 'package:chess_auto_prep/features/players/player_analysis.dart';
import 'package:chess_auto_prep/features/players/player_games.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/ui/app_icons.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Future<void> show(WidgetTester tester, Widget child, {double width = 400}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: SizedBox(width: width, child: child),
          ),
        ),
      );

  /// The column whose name carries the arrow, and which way it points.
  (String, IconData)? sorted(WidgetTester tester) {
    final arrows = find.byWidgetPredicate(
      (w) =>
          w is Icon &&
          (w.icon == AppIcons.sortAscending ||
              w.icon == AppIcons.sortDescending),
    );
    final icons = tester.widgetList<Icon>(arrows).toList();
    expect(icons.length, lessThanOrEqualTo(1));
    if (icons.isEmpty) return null;
    for (final name in ['Eval', 'Games', 'Score']) {
      // The nearest row is the column's own: its name and the arrow.
      final column = find
          .ancestor(of: find.text(name), matching: find.byType(Row))
          .first;
      if (find.descendant(of: column, matching: arrows).evaluate().isNotEmpty) {
        return (name, icons.single.icon!);
      }
    }
    return null;
  }

  testWidgets('the arrow is on the column the table is sorted by, and points '
      'the way it sorts', (tester) async {
    final analysis = w.parts.players.analysis..evals['x'] = 0;
    for (final (order, expected) in [
      (PositionOrder.frequent, ('Games', AppIcons.sortDescending)),
      (PositionOrder.lowScore, ('Score', AppIcons.sortAscending)),
      (PositionOrder.highScore, ('Score', AppIcons.sortDescending)),
      (PositionOrder.badEval, ('Eval', AppIcons.sortDescending)),
    ]) {
      analysis.order = order;
      await show(tester, PositionsHeader(analysis: analysis));
      expect(sorted(tester), expected, reason: '$order');
    }
  });

  testWidgets('a position names its unfinished games, one or more, and its '
      'engine score', (tester) async {
    final position = PlayerPosition(
      fen: Fen.initial,
      side: Side.white,
      line: const ['e4'],
      ply: 1,
    )..addGame(0, '*');
    await show(
      tester,
      PositionRow(position: position, evals: const {}, onOpen: () {}),
    );
    expect(find.byTooltip('1.e4\n+0 =0 −0 · 1 unfinished'), findsOneWidget);
    expect(find.text('–'), findsOneWidget);
    position
      ..addGame(1, '1-0')
      ..addGame(2, '*');
    await show(
      tester,
      PositionRow(position: position, evals: {position.key: 35}, onOpen: () {}),
    );
    expect(find.byTooltip('1.e4\n+1 =0 −0 · 2 unfinished'), findsOneWidget);
    expect(find.text('+0.35'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('with larger text in a narrow column the evaluation takes the '
      'place of the score, so the moves can be read', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final position = PlayerPosition(
      fen: Fen.initial,
      side: Side.white,
      line: const ['e4'],
      ply: 1,
    )..addGame(0, '1-0');
    final analysis = w.parts.players.analysis..evals[position.key] = 35;
    for (final (width, scored) in [(300.0, false), (500.0, true)]) {
      await show(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: Column(
              children: [
                PositionsHeader(analysis: analysis),
                PositionRow(
                  position: position,
                  evals: analysis.evals,
                  onOpen: () {},
                ),
              ],
            ),
          ),
        ),
        width: width,
      );
      final there = scored ? findsOneWidget : findsNothing;
      expect(find.text('Score'), there, reason: '$width');
      expect(find.text('100%'), there, reason: '$width');
      expect(find.text('+0.35'), findsOneWidget);
      if (!scored) {
        expect(find.byTooltip('1.e4\n+1 =0 −0 · 100%'), findsOneWidget);
      }
    }
  });

  testWidgets('a game names the opponent by surname, with the whole name on '
      'hover and a draw as it is written elsewhere', (tester) async {
    AnalyzedGame against(String name) => AnalyzedGame(
      const PlayerGame(file: DocumentRef('/games.pgn'), index: 0, text: ''),
      [PgnTag('White', name), const PgnTag('Black', 'Me')],
      Side.black,
      '1/2-1/2',
    );
    final games = [
      against('Polgar,Judit'),
      against('Polgar,Susan'),
      against('Carlsen,Magnus'),
      against('some_handle'),
    ];
    final corpus = PlayerCorpus(
      games,
      const [],
      OpeningIndex.of(const []),
      unmatched: 0,
      unread: 0,
    );
    await show(
      tester,
      Column(
        children: [
          for (final game in games)
            PlayerGameRow(game: game, names: corpus.names, onOpen: () {}),
        ],
      ),
    );
    for (final name in ['Polgar J', 'Polgar S', 'Carlsen', 'some_handle']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.byTooltip('Magnus Carlsen'), findsOneWidget);
    expect(find.text('½-½'), findsNWidgets(4));
  });
}
