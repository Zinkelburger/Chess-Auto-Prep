import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/tournaments/history_list.dart';
import 'package:chess_auto_prep/features/tournaments/tournament_run.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/progress_line.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/engine_jobs_fixture.dart';
import '../../support/scripted_tournaments.dart';

Tournament _run(
  String id, {
  required DateTime? created,
  String status = 'completed',
  List<String> engines = const ['Alpha', 'Beta'],
  String? opening,
  int played = 2,
  bool live = false,
}) => Tournament(live: live, {
  'id': id,
  'createdAt': ?created?.toUtc().toIso8601String(),
  'status': status,
  'config': {
    'name': id,
    'openingLabel': ?opening,
    'gamesPerPairing': 2,
    'engines': [
      for (final name in engines) TournamentEngine.bundled(name).json,
    ],
  },
  'games': [
    for (var i = 0; i < played; i++)
      {
        'gameIndex': i,
        'whiteIndex': i % 2,
        'blackIndex': 1 - i % 2,
        'result': i == 0 ? 'whiteWins' : 'draw',
      },
  ],
});

void main() {
  late ScriptedTournaments store;
  late TournamentRun run;
  setUp(() async {
    store = ScriptedTournaments();
    run = TournamentRun(
      store: store,
      pending: PendingWrites(),
      jobs: await engineJobsFixture(),
      launch: (_, _) async => const StartFailed('not launched'),
    );
  });
  tearDown(() async {
    run.dispose();
    await store.dispose();
  });

  Future<void> show(WidgetTester tester) {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(body: TournamentHistory(run: run)),
      ),
    );
  }

  testWidgets('a search longer than the column scrolls and overflows nothing', (
    tester,
  ) async {
    run.history = const [];
    tester.view.physicalSize = const Size(200, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(body: TournamentHistory(run: run)),
      ),
    );
    expect(find.text('No tournaments yet.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'long name ' * 60);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Nothing matches'), findsOneWidget);
  });

  testWidgets('runs are grouped under the day or month they were made, '
      'each heading once, with their status, count and scores', (tester) async {
    final now = DateTime.now();
    run.history = [
      _run('Today one', created: now),
      _run('Today two', created: now),
      _run(
        'Yesterday one',
        created: DateTime(now.year, now.month, now.day - 1, 12),
      ),
      _run('Old one', created: DateTime(2025, 3, 5, 12)),
      _run('Undated', created: null, status: 'running', played: 1, live: true),
    ];
    run.selected = run.history[2];
    await show(tester);
    bool lit(String name) =>
        tester.widget<ListRow>(find.widgetWithText(ListRow, name)).selected;
    expect(lit('Yesterday one'), isTrue);
    expect(lit('Today one'), isFalse);
    for (final heading in [
      'Today',
      'Yesterday',
      'March 2025',
      'Unknown date',
    ]) {
      expect(find.text(heading), findsOneWidget, reason: heading);
    }
    expect(
      find.text('Alpha 1.5 · Beta 0.5'),
      findsNWidgets(4),
      reason: 'what came of it, once it is over',
    );
    expect(find.text('Running · 1/2 games'), findsOneWidget);
    final progress = tester.widget<ProgressLine>(find.byType(ProgressLine));
    expect(progress.value, 0.5);

    await tester.tap(find.text('Old one'));
    expect(run.selected?.id, 'Old one');
  });

  testWidgets('a run nobody plays any more is unfinished, its games kept', (
    tester,
  ) async {
    run.history = [
      _run('Killed', created: null, status: 'running', played: 1),
      _run('Killed early', created: null, status: 'pending', played: 0),
    ];
    await show(tester);
    expect(find.text('Unfinished · 1/2 games'), findsOneWidget);
    expect(find.text('Unfinished · 0/2 games'), findsOneWidget);
    expect(find.byType(ProgressLine), findsNothing);
  });

  testWidgets('a run an older copy filed as cancelled reads as stopped', (
    tester,
  ) async {
    run.history = [
      _run(
        'Old',
        created: DateTime(2025, 3, 5),
        status: 'cancelled',
        played: 1,
      ),
    ];
    await show(tester);
    expect(find.text('Stopped · 1/2 games'), findsOneWidget);
    expect(find.textContaining('ancelled'), findsNothing);
  });

  testWidgets('the search finds a run by its name, an engine or its opening', (
    tester,
  ) async {
    final now = DateTime.now();
    run.history = [
      _run('Club match', created: now),
      _run('Gauntlet', created: now, engines: ['Stockfish', 'Berserk']),
      _run('Opening test', created: now, opening: 'Benko Gambit'),
    ];
    await show(tester);
    final search = find.byType(TextField);
    Future<List<String>> found(String query) async {
      await tester.enterText(search, query);
      await tester.pump();
      return [
        for (final name in ['Club match', 'Gauntlet', 'Opening test'])
          if (find.text(name).evaluate().isNotEmpty) name,
      ];
    }

    expect(await found('CLUB'), ['Club match']);
    expect(await found('berserk'), ['Gauntlet']);
    expect(await found('benko'), ['Opening test']);
    expect(await found('alpha'), ['Club match', 'Opening test']);
    expect(await found('nothing'), isEmpty);
    expect(find.text('Nothing matches "nothing".'), findsOneWidget);
  });

  testWidgets('an empty history says there are no tournaments yet', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('No tournaments yet.'), findsOneWidget);
  });
}
