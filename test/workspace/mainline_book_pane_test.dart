import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/generation/mainline_book.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/on_demand_evaluator.dart';
import 'package:chess_auto_prep/net/chessdb_moves.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/search_pane.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:dartchess/dartchess.dart' show Position, Role, Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../chess/generation/scripted_sources.dart' show positionOf;
import '../support/scripted_engine.dart';
import '../support/session_fixture.dart';

/// White king and pawn against a bare king: few moves, so a book is small.
const kingAndPawn = '4k3/8/8/8/8/8/4P3/4K3 w - - 0 1';

/// The ends of [node]'s lines that come before [plies] half-moves with the
/// game not over.
List<SearchNode> _endsBefore(int plies, SearchNode node) => switch (node) {
  OurNode(:final candidates) => [
    for (final c in candidates) ..._endsBefore(plies - 1, c.child),
  ],
  OpponentNode(:final replies) => [
    for (final r in replies) ..._endsBefore(plies - 1, r.child),
  ],
  TerminalNode() => const [],
  _ => plies > 0 ? [node] : const [],
};

/// The longest of [node]'s lines, as UCI.
List<String> _longest(SearchNode node) => [
  for (final (uci, child) in switch (node) {
    OurNode(:final candidates) => [
      for (final c in candidates) (c.move.uci, c.child),
    ],
    OpponentNode(:final replies) => [
      for (final r in replies) (r.move.uci, r.child),
    ],
    _ => const <(String, SearchNode)>[],
  })
    [uci, ..._longest(child)],
].fold(const [], (a, b) => b.length > a.length ? b : a);

/// The Expectimax tab while a ChessDB mainline book is built: what its
/// button offers and what its status says.
void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late SettingsStore settings;
  late BoardSearch search;
  late int asked;
  late int limit;

  /// Told each question ChessDB is asked, by its number.
  late void Function(int asked) onAsked;

  /// Whether the pawns furthest back move first, so nothing repeats.
  late bool pawnsFirst;

  /// Whether ChessDB knows no position at all, and the engine then asked.
  late bool unknown;
  late ScriptedEngine engine;

  List<NamedMove> choices(Position board) {
    final legal = legalMovesOf(board);
    bool pawn(NamedMove move) =>
        board.board.roleAt(move.move.from) == Role.pawn;
    return [
      if (pawnsFirst) ...legal.where(pawn),
      if (pawnsFirst) ...legal.where((m) => !pawn(m)) else ...legal,
    ].take(2).toList();
  }

  /// ChessDB scores the first two legal moves everywhere, the first best.
  http.Response chessDb(http.Request request) {
    onAsked(++asked);
    if (unknown) return http.Response('unknown', 200);
    final board = positionOf(request.url.queryParameters['board']!);
    final moves = choices(board);
    return http.Response(
      [
        for (final (i, move) in moves.indexed)
          'move:${move.uci},score:${10 - i}',
      ].join('|'),
      200,
    );
  }

  setUp(() async {
    asked = 0;
    limit = 1000;
    onAsked = (_) {};
    unknown = false;
    pawnsFirst = false;
    engine = ScriptedEngine();
    fixture = await openSession('[Event "x"]\n[Result "*"]\n\n*\n');
    analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    settings = SettingsStore();
    await settings.update(
      settings.value.copyWith(
        expectimax: settings.value.expectimax
            .copyWith(method: SearchMethod.mainline)
            .withDepth(2),
      ),
    );
    await fixture.session.showAnalysisBoard(
      analysisBoard(side: Side.white, root: const Fen(kingAndPawn)),
    );
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => BookReady(
        chessDb: ChessDbMoves(
          RemoteQueue(
            MockClient((request) async => chessDb(request)),
          ).run(limit: limit),
        ),
        // Masters play the first two legal moves everywhere.
        practiceAt: (fen) async => [
          for (final move in choices(positionOf(fen.value)))
            (uci: move.uci, games: 100),
        ],
        engine: OnDemandEvaluator(
          () async =>
              unknown ? Started(engine) : fail('ChessDB knew every position'),
          depth: 30,
        ),
      ),
    );
  });

  tearDown(() {
    search.dispose();
    settings.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  Future<void> pump(WidgetTester tester, {double width = 900}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 480,
              child: SearchPane(
                search: search,
                session: fixture.session,
                settings: settings,
              ),
            ),
          ),
        ),
      );

  Finder button(String label) => find.widgetWithText(FilledButton, label);

  /// Presses [label] and waits for the run it starts to end.
  Future<void> run(WidgetTester tester, String label) async {
    await tester.runAsync(() async {
      final paused = search.running;
      await tester.tap(button(label));
      while (!paused && !search.running) {
        await Future<void>.delayed(Duration.zero);
      }
      while (search.running) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('a book paused past its branching depth offers to go on with '
      'its lines, and a finished one the next reply', (tester) async {
    await pump(tester);
    expect(find.textContaining('Replies followed for'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget, reason: 'its half-moves');
    String? running;
    onAsked = (asked) {
      if (asked != 20) return;
      final state = search.state as SearchRunning;
      running = '${state.depth} of ${state.of}';
      search.finish();
    };
    await run(tester, 'Build');
    expect(running, matches(r'^\d+ of 40$'));
    expect((search.state as SearchDone).depth, greaterThan(2));
    expect(find.textContaining('Paused at depth'), findsOneWidget);
    expect(button('Deeper'), findsNothing);

    onAsked = (_) {};
    await run(tester, 'Resume');
    expect((search.state as SearchDone).complete, isTrue);
    expect(find.textContaining('Finished · '), findsOneWidget);
    expect(find.text('ChessDB'), findsOneWidget, reason: 'who scored it');
    expect(find.text('Engine'), findsNothing);
    // White is to move, so the replies are the odd half-moves: branching
    // three deep would follow nothing two does not.
    expect(
      find.byTooltip('Replies followed 2 half-moves deep here; follow 4'),
      findsOneWidget,
    );
    await run(tester, 'Deeper');
    expect(settings.value.expectimax.depth, 4);
    expect(button('Deeper'), findsOneWidget);
  });

  testWidgets('settings the book does not ask about never cost it, and rarer '
      'replies asked for are more to do', (tester) async {
    await pump(tester);
    await run(tester, 'Build');
    expect(button('Deeper'), findsOneWidget);
    await settings.update(
      settings.value.copyWith(
        opponentElo: 1500,
        expectimax: settings.value.expectimax.copyWith(
          evalDepth: 20,
          replies: ReplySource.twic,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(button('Deeper'), findsOneWidget);
    await settings.update(
      settings.value.copyWith(
        expectimax: settings.value.expectimax.copyWith(rareOnceIn: 500),
      ),
    );
    await tester.pumpAndSettle();
    expect(button('Resume'), findsOneWidget);
  });

  testWidgets('what became of a run is not said over another file', (
    tester,
  ) async {
    fixture.externalEdit(
      '// Color: White\n[Event "Main"]\n[Result "*"]\n[FEN "$kingAndPawn"]\n'
      '[SetUp "1"]\n\n*',
    );
    await fixture.session.open(fixture.ref);
    await pump(tester);
    await run(tester, 'Build');
    expect(find.textContaining('Finished · '), findsOneWidget);
    expect(find.text('Make lines'), findsOneWidget);
    await fixture.session.showAnalysisBoard(analysisBoard(side: Side.white));
    await tester.pumpAndSettle();
    expect(find.textContaining('Finished · '), findsNothing);
    expect(find.text('Make lines'), findsNothing);
    await fixture.session.open(fixture.ref);
    await tester.pumpAndSettle();
    expect(find.textContaining('Finished · '), findsOneWidget);
    expect(find.text('Make lines'), findsOneWidget);
  });

  testWidgets('a book gone on from inside runs its lines to full length '
      'from there', (tester) async {
    // The kings alone would repeat long before a line is full.
    pawnsFirst = true;
    await fixture.session.showAnalysisBoard(analysisBoard(side: Side.white));
    await pump(tester);
    await run(tester, 'Build');
    final line = _longest(search.found!.tree);
    expect(line, hasLength(MainlineConfig.fullLinePlies));
    line.take(6).forEach(fixture.session.playMove);
    await tester.pumpAndSettle();
    await run(tester, 'Resume');
    expect((search.state as SearchDone).complete, isTrue);
    // ChessDB knows every position here, so only its length ends a line.
    final short = _endsBefore(MainlineConfig.fullLinePlies, search.found!.tree);
    expect(short, isEmpty);
  });

  testWidgets('what became of an analysis board\'s run is not said over a '
      'chapter, but is over the chapter it was saved as', (tester) async {
    await pump(tester);
    await run(tester, 'Build');
    expect(find.textContaining('Finished · '), findsOneWidget);
    await fixture.session.open(fixture.ref);
    await tester.pumpAndSettle();
    expect(find.textContaining('Finished · '), findsNothing);
    fixture.externalEdit(
      '// Color: White\n[Event "Main"]\n[Result "*"]\n[FEN "$kingAndPawn"]\n'
      '[SetUp "1"]\n\n*',
    );
    await fixture.session.reloadFromDisk();
    await tester.pumpAndSettle();
    expect(find.textContaining('Finished · '), findsOneWidget);
    expect(find.text('Make lines'), findsOneWidget);
  });

  testWidgets('a book that used its questions says so, and Resume goes on', (
    tester,
  ) async {
    limit = 10;
    await pump(tester);
    await run(tester, 'Build');
    expect(
      find.byTooltip(RegExp('asked ChessDB all one build may; Resume goes on')),
      findsOneWidget,
    );
    expect(find.text('Stopped at its limit'), findsOneWidget);
    expect(button('Resume'), findsOneWidget);
  });

  testWidgets('the wait for Stockfish at a position new to ChessDB is said, '
      'and Pause ends it', (tester) async {
    unknown = true;
    await pump(tester);
    await tester.runAsync(() async {
      await tester.tap(button('Build'));
      while (engine.searches.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pump();
    expect(find.textContaining('asking Stockfish'), findsOneWidget);
    await run(tester, 'Pause');
    expect(search.running, isFalse);
    expect(engine.quitCalled, isTrue);
    expect(find.textContaining('Stockfish'), findsNothing);
  });

  testWidgets('a narrow pane says why a book stopped before anything else', (
    tester,
  ) async {
    await pump(tester, width: 420);
    await run(tester, 'Build');
    await settings.update(
      settings.value.copyWith(
        expectimax: settings.value.expectimax.withDepth(4),
      ),
    );
    await tester.pumpAndSettle();
    onAsked = (_) => throw http.ClientException('no network');
    await run(tester, 'Resume');
    expect(find.text('ChessDB stopped answering'), findsOneWidget);
    expect(find.byTooltip(RegExp('^Stopped · ')), findsOneWidget);
    expect(search.canMakeLines, isFalse, reason: 'no chapter to draft beside');
    expect(button('Resume'), findsOneWidget);
  });

  testWidgets('ChessDB out of reach from the start is said in plain words', (
    tester,
  ) async {
    onAsked = (_) => throw http.ClientException('no network');
    await pump(tester);
    await run(tester, 'Build');
    expect(find.text('ChessDB did not answer.'), findsOneWidget);
    expect(asked, 3, reason: 'a slow answer is asked for again, then no more');
    expect(button('Build'), findsOneWidget);
  });

  test('the next depth worth asking for is where they next choose', () {
    int next(int plies, {required bool oursToMove}) =>
        MainlineConfig.nextBranch(plies, oursToMove: oursToMove);
    expect(
      [
        for (final p in [0, 1, 7, 8]) next(p, oursToMove: true),
      ],
      [2, 2, 8, 10],
    );
    expect(
      [
        for (final p in [0, 1, 7, 8]) next(p, oursToMove: false),
      ],
      [1, 3, 9, 9],
    );
  });
}
