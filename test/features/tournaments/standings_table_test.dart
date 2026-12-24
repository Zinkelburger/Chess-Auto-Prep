import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/features/tournaments/standings_table.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A, B and C, where A beat B and drew with B, and C has not played.
Tournament _match({
  bool played = true,
  List<String> engines = const ['A', 'B', 'C'],
}) => Tournament({
  'id': 'club',
  'config': {
    'name': 'Club match',
    'engines': [
      for (final name in engines) TournamentEngine.bundled(name).json,
    ],
  },
  'games': [
    if (played) ...[
      {'whiteIndex': 0, 'blackIndex': 1, 'result': 'whiteWins'},
      {'whiteIndex': 1, 'blackIndex': 0, 'result': 'draw'},
    ],
  ],
});

/// Each row of the table as the player reads it; a head-to-head cell by its
/// score.
List<List<String?>> _rows(WidgetTester tester) => [
  for (final row in tester.widget<DataTable>(find.byType(DataTable)).rows)
    [
      for (final cell in row.cells)
        switch (cell.child) {
          Text(:final data) => data,
          Column(:final children) => (children.first as Text).data,
          _ => null,
        },
    ],
];

Future<void> _show(
  WidgetTester tester,
  Tournament tournament, {
  bool statistics = false,
  double width = 1600,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: TournamentStandingsTable(
          tournament: tournament,
          statistics: statistics,
        ),
      ),
    ),
  );
}

/// The table's headings, left to right.
List<String?> _headings(WidgetTester tester) => [
  for (final column in tester.widget<DataTable>(find.byType(DataTable)).columns)
    switch (column.label) {
      Text(:final data) => data,
      Tooltip(child: Text(:final data)) => data,
      _ => null,
    },
];

void main() {
  testWidgets('the table ranks the engines, with a numbered column for each '
      'opponent, and the rating statistics only when asked for', (
    tester,
  ) async {
    await _show(tester, _match());
    expect(_headings(tester), [
      ...['#', 'Engine', 'Score', 'W', 'D', 'L'],
      ...['1', '2', '3'],
    ]);
    expect(find.byTooltip('Against B'), findsOneWidget);
    expect(_rows(tester), [
      ['1', 'A', '1.5/2', '1', '1', '0', '–', '1.5/2', '0/0'],
      ['2', 'B', '0.5/2', '0', '1', '1', '0.5/2', '–', '0/0'],
      ['3', 'C', '0/0', '0', '0', '0', '0/0', '0/0', '–'],
    ]);

    await _show(tester, _match(), statistics: true);
    expect(find.text('Draw %'), findsOneWidget);
    final rows = _rows(tester);
    // Draw %, Elo ±, LOS and SB follow the W/D/L columns.
    expect(rows[0].sublist(6, 10), [
      '50.0%',
      startsWith('191 ±'),
      '84.1%',
      '0.75',
    ]);
    expect(rows[2].sublist(6, 10), ['–', '–', '50.0%', '0.00']);
  });

  testWidgets('two engines have no head-to-head columns: the score is that', (
    tester,
  ) async {
    await _show(tester, _match(engines: ['A', 'B']));
    expect(_headings(tester), ['#', 'Engine', 'Score', 'W', 'D', 'L']);
    expect(_rows(tester).first, ['1', 'A', '1.5/2', '1', '1', '0']);
  });

  testWidgets('a table wider than the page says there is more of it', (
    tester,
  ) async {
    await _show(tester, _match(), statistics: true, width: 400);
    await tester.pumpAndSettle();
    final bar = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(bar.thumbVisibility, isTrue);
    expect(bar.controller!.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('before any game ends the table says so', (tester) async {
    await _show(tester, _match(played: false));
    expect(find.text('No games finished yet.'), findsOneWidget);
    expect(find.byType(DataTable), findsNothing);
  });
}
