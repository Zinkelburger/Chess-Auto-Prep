import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/evaluation_source.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart' show NodePath;
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/board/preview_target.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/chessdb_scores.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:chess_auto_prep/workspace/search/search_line.dart';
import 'package:chess_auto_prep/workspace/search/search_pane.dart';
import 'package:chess_auto_prep/workspace/search/search_results.dart';
import 'package:chess_auto_prep/workspace/search/search_settings.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:chess_auto_prep/workspace/search/search_status.dart';
import 'package:chessground/chessground.dart' show StaticChessboard;
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../chess/generation/scripted_sources.dart';
import '../support/scripted_engine.dart';
import '../support/session_fixture.dart';

/// White king and pawn against a bare king: few moves, so a run is small.
const kingAndPawn = '4k3/8/8/8/8/8/4P3/4K3 w - - 0 1';

/// The number typed where the setting [name] stands.
Finder typed(String name) => find.descendant(
  of: find.byWidgetPredicate((w) => w is SearchNumberBox && w.name == name),
  matching: find.byType(TextField),
);

/// The box that says where the replies come from.
final typedReplies = find.descendant(
  of: find.byType(ChoiceField),
  matching: find.byType(TextField),
);

String valueIn(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late SettingsStore settings;
  late BoardSearch search;

  setUp(() async {
    fixture = await openSession('[Event "x"]\n[Result "*"]\n\n*\n');
    analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    settings = SettingsStore();
    await fixture.session.showAnalysisBoard(
      analysisBoard(side: Side.white, root: const Fen(kingAndPawn)),
    );
    final root = positionOf(kingAndPawn);
    final afterE4 = afterUci(root, 'e2e4');
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(
          depth: 22,
          scores: {
            // e4 is a pawn better than anything else for White; after it,
            // Kf7 is played three games in ten and gives White two pawns.
            afterE4.fen: -100,
            afterUci(afterE4, 'e8f7').fen: 200,
          },
        ),
        policy: const ScriptedPolicy({'e8d8': 0.7, 'e8f7': 0.3}),
        release: () async {},
      ),
    );
  });

  tearDown(() {
    search.dispose();
    settings.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onShowTraps,
    VoidCallback? onToggleTraps,
    VoidCallback? onSaveBoard,
    DraftOffer? Function()? draftOffer,
    ChessDbScores? chessDb,
    double width = 560,
  }) => tester.pumpWidget(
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
            chessDb: chessDb,
            onShowTraps: onShowTraps,
            onToggleTraps: onToggleTraps,
            onSaveBoard: onSaveBoard,
            draftOffer: draftOffer,
          ),
        ),
      ),
    ),
  );

  /// Presses the button and lets the search it starts end, on real time.
  Future<void> run(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Expectimax'));
      while (!search.running) {
        await Future<void>.delayed(Duration.zero);
      }
      while (search.running) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pumpAndSettle();
  }

  /// Runs a search two plies deep from the board.
  Future<void> searched(WidgetTester tester) async {
    await pump(tester);
    await tester.enterText(typed('Depth'), '2');
    await tester.pumpAndSettle();
    await run(tester);
  }

  /// A chapter of [side] that starts where the analysis board does.
  Future<void> openChapter(String side, {String fen = kingAndPawn}) async {
    fixture.externalEdit(
      '// Color: $side\n[Event "Main"]\n[Result "*"]\n[FEN "$fen"]\n'
      '[SetUp "1"]\n\n*',
    );
    await fixture.session.open(fixture.ref);
  }

  testWidgets('the search\'s line heads the table and a click plays it that '
      'far; our own moves have no Played column', (tester) async {
    await pump(tester);
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    // Our best move, then the reply made most often, as an engine line is
    // written; the value before it is the position's.
    expect(find.text('1. e4', findRichText: true), findsOneWidget);
    final reply = find.descendant(
      of: find.byType(SearchLine),
      matching: find.text('Kd8', findRichText: true),
    );
    expect(reply, findsOneWidget);
    expect(find.byTooltip('Show full line'), findsOneWidget);
    expect(find.text('Your move'), findsOneWidget);
    expect(find.text('Played'), findsNothing, reason: 'no row has a share');
    await tester.tap(reply);
    await tester.pumpAndSettle();
    final session = fixture.session;
    expect(
      [for (final move in session.tree!.lineTo(session.cursor.value)) move.san],
      ['e4', 'Kd8'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChessDB is sent a position only while the table is up to show '
      'its column', (tester) async {
    var asked = 0;
    final scores = ChessDbScores(
      session: fixture.session,
      settings: settings,
      lookups: RemoteQueue(
        MockClient((_) async {
          asked++;
          return http.Response('move:e2e4,score:31', 200);
        }),
      ),
    );
    addTearDown(scores.dispose);
    await pump(tester, chessDb: scores);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 0, reason: 'the settings are up, there is no table');

    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(asked, 1);
    expect(find.text('+0.31'), findsOneWidget);

    // The gear puts the settings where the table was.
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pumpAndSettle();
    fixture.session.playMove('e2e4');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(asked, 1);
  });

  testWidgets('the keys stay with the workspace when the settings are opened, '
      'unfolded and shut with no box typed in', (tester) async {
    final keys = FocusScopeNode(debugLabel: 'keys');
    addTearDown(keys.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: FocusScope(
            node: keys,
            child: SearchPane(
              search: search,
              session: fixture.session,
              settings: settings,
            ),
          ),
        ),
      ),
    );
    keys.requestFocus();
    await tester.pump();
    await tester.tap(find.text('More settings'));
    await tester.pumpAndSettle();
    expect(keys.hasPrimaryFocus, isTrue, reason: 'More settings');

    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pumpAndSettle();
    expect(keys.hasPrimaryFocus, isTrue, reason: 'the gear');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Show moves'));
    await tester.pumpAndSettle();
    expect(keys.hasPrimaryFocus, isTrue, reason: 'Show moves');

    // A box that has the caret gives it up to the same keys.
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pumpAndSettle();
    await tester.enterText(typed('Depth'), '99');
    await tester.pump();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Show moves'));
    await tester.pumpAndSettle();
    expect(keys.hasPrimaryFocus, isTrue, reason: 'from a box');
    expect(find.textContaining('Depth: 1 to 64'), findsNothing);
  });

  testWidgets('a draft chapter offers its lines to the chapter they are for', (
    tester,
  ) async {
    var added = 0;
    await pump(
      tester,
      draftOffer: () => (chapter: 'Main', lines: 3, add: () => added++),
    );
    expect(find.text('3 lines proposed'), findsOneWidget);
    expect(find.text('Make lines'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Add to Main'));
    expect(added, 1);
    // Any other board has no such row.
    await pump(tester, draftOffer: () => null);
    expect(find.text('Add to Main'), findsNothing);
  });

  testWidgets('a pane too narrow for the count says the outcome without it', (
    tester,
  ) async {
    await pump(tester);
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    final whole = tester.widget<Text>(find.textContaining('Finished depth 2'));
    expect(whole.data, matches(r'^Finished depth 2 · \d+ positions$'));
    await pump(tester, width: 250);
    expect(find.text('Finished depth 2'), findsOneWidget);
    // Resting on it says all of it, and how it was searched.
    expect(
      find.byTooltip(
        '${whole.data!}\nCompared the best 4 moves against Maia 2200.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a search of the analysis board offers to save the board, and '
      'its lines are made in the chapter that becomes', (tester) async {
    var saved = 0;
    await pump(tester, onSaveBoard: () => saved++);
    expect(find.text('Save to repertoire'), findsNothing);
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    expect(search.canMakeLines, isFalse);
    expect(find.text('Make lines'), findsNothing);
    await tester.tap(find.text('Save to repertoire'));
    expect(saved, 1);
    // Saved: the same line, now a chapter of the side searched.
    await tester.runAsync(() => openChapter('White'));
    await tester.pump();
    expect(search.canMakeLines, isTrue);
    expect(find.text('Save to repertoire'), findsNothing);
    expect(find.text('Make lines'), findsOneWidget);
  });

  testWidgets('a board search makes no lines in a chapter of the other side '
      'or of another start', (tester) async {
    await pump(tester, onSaveBoard: () {});
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.runAsync(() => openChapter('Black'));
    await tester.pump();
    expect(search.canMakeLines, isFalse);
    await tester.runAsync(
      () => openChapter('White', fen: '4k3/8/8/8/8/8/3P4/4K3 w - - 0 1'),
    );
    await tester.pump();
    expect(search.canMakeLines, isFalse);
    expect(find.text('Make lines'), findsNothing);
    expect(find.text('Save to repertoire'), findsNothing);
  });

  testWidgets('the bar\'s Traps shows what every search found; a row\'s '
      'button lists the traps after its move', (tester) async {
    search.dispose();
    final store = FindsStore.inMemory();
    final finds = Finds(store: () => store);
    addTearDown(finds.dispose);
    addTearDown(store.close);
    final afterE4 = afterUci(positionOf(kingAndPawn), 'e2e4');
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      finds: finds,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(
          scores: {afterE4.fen: -100, afterUci(afterE4, 'e8f7').fen: 200},
        ),
        policy: const ScriptedPolicy({'e8d8': 0.7, 'e8f7': 0.3}),
        release: () async {},
      ),
    );
    var toggled = 0;
    var shown = 0;
    await pump(
      tester,
      onToggleTraps: () => toggled++,
      onShowTraps: () => shown++,
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Traps'));
    expect((toggled, shown), (1, 0));
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '1 trap'));
    expect((toggled, shown), (1, 1));
    expect(finds.focus!.label, '1.e4');
    expect(finds.shown.single.find.sans.take(2), ['e4', 'Kf7']);
    expect(
      fixture.session.cursor.value,
      const NodePath.root(),
      reason: 'the button does not play its row\'s move',
    );
  });

  testWidgets('a failed tree save offers retry and explicit discard', (
    tester,
  ) async {
    search.dispose();
    fixture.externalEdit(
      '// Color: White\n[Event "Main"]\n[Result "*"]\n[FEN "$kingAndPawn"]\n[SetUp "1"]\n\n1. e4 *',
    );
    await fixture.session.open(fixture.ref);
    final published = <String>[];
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
      keepTree: (_, text, {required runId}) async {
        published.add(runId);
        throw StateError('test storage unavailable');
      },
    );
    await pump(tester);
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    expect(search.state, isA<SearchDone>());
    expect(search.canMakeLines, isTrue);
    expect(find.text('Retry save'), findsOneWidget);
    expect(search.canStart, isFalse);
    await tester.tap(find.text('Discard tree save'));
    await tester.pump();
    expect(search.canStart, isTrue);
    expect(published, hasLength(1));
  });

  testWidgets('a run the model stops says so after its depth and positions', (
    tester,
  ) async {
    search.dispose();
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const AbsentPolicy(),
        release: () async {},
      ),
      keepTree: (_, _, {required runId}) async {},
    );
    await pump(tester);
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    // The line says why; resting on it says the rest.
    expect(
      find.textContaining('he opponent model could not answer'),
      findsOneWidget,
    );
    expect(
      find.byTooltip(
        RegExp(
          r'^Stopped at depth \d+ · \d+ positions? · '
          r'the opponent model could not answer\n'
          r'Compared the best 4 moves against Maia 2200\.$',
        ),
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Resume'), findsOne);
  });

  testWidgets('the one button pauses; the status line lets the depth finish', (
    tester,
  ) async {
    search.dispose();
    final tools = Completer<SearchTools>();
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) => tools.future,
    );
    await pump(tester);
    final run = search.start(const SearchRequest(elo: 2200));
    await tester.pump();
    final button = tester.getRect(find.byType(FilledButton));
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await tester.tap(find.text('Finish depth 1'));
    await tester.pump();
    expect((search.state as SearchRunning).lastPly, 1);
    expect(find.text('Finish depth 1'), findsNothing);
    expect(find.textContaining('Pausing after depth 1'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Pause'));
    await tester.pump();
    expect((search.state as SearchRunning).finishing, isTrue);
    tools.complete(
      SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    await tester.runAsync(() => run);
    await tester.pump();
    expect(search.running, isFalse);
    expect(find.textContaining('Stopped at depth'), findsNothing);
    expect(
      tester.getRect(find.byType(FilledButton)),
      button,
      reason: 'the button is where it was, the size it was',
    );
  });

  testWidgets('large text in a narrow pane leaves the status line whole', (
    tester,
  ) async {
    search.dispose();
    final tools = Completer<SearchTools>();
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) => tools.future,
    );
    final run = search.start(const SearchRequest(elo: 2200));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Center(
            child: SizedBox(
              width: 280,
              child: SearchStatusLine(
                search: search,
                session: fixture.session,
                settings: settings,
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Finish depth 1'));
    expect((search.state as SearchRunning).lastPly, 1);
    search.cancel();
    tools.complete(
      SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    await tester.runAsync(() => run);
  });

  testWidgets('large text in a low pane scrolls what it says of no results', (
    tester,
  ) async {
    await tester.runAsync(
      () => search.start(const SearchRequest(elo: 2200, depthPlies: 2)),
    );
    // Off the search: another root.
    await fixture.session.showAnalysisBoard(analysisBoard(side: Side.white));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Center(
            child: SizedBox(
              width: 280,
              height: 90,
              child: SearchResults(
                search: search,
                session: fixture.session,
                book: false,
                onHover: (_, _) {},
                onLeave: () {},
                onPlay: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('before a search the tab is its Settings, in groups, with '
      'nothing to go back to', (tester) async {
    await pump(tester);
    for (final words in [
      'Settings',
      'Score moves',
      'Build lines',
      'You',
      'Side',
      'Moves compared',
      'Opponent',
      'Replies from',
      'Opponent rating',
      'More settings',
    ]) {
      expect(find.text(words), findsOneWidget);
    }
    expect(find.text('Show moves'), findsNothing);
    expect(find.byTooltip('Expectimax settings'), findsNothing);
    expect(find.text('Moves compared later'), findsNothing);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(4));
    expect(valueIn(tester, typed('Moves compared')), '4');
    expect(valueIn(tester, typed('Opponent rating')), '2200');
    expect(valueIn(tester, typedReplies), 'Maia');
    expect(valueIn(tester, typed('Depth')), 'until paused');
    expect(find.textContaining('2200'), findsOneWidget);

    await tester.enterText(typed('Moves compared'), '1');
    await tester.enterText(typed('Opponent rating'), '1800');
    await tester.enterText(typed('Depth'), '6');
    await tester.pump();
    final now = settings.value;
    expect(now.expectimax.rootMoves, 1);
    expect(now.opponentElo, 1800, reason: 'the rating Settings shows');
    expect(now.expectimax.depth, 6);
    // Emptied, there is no depth, and the box says so once it is left.
    await tester.enterText(typed('Depth'), '');
    await tester.pump();
    expect(settings.value.expectimax.depth, isNull);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    expect(valueIn(tester, typed('Depth')), 'until paused');
    // What the model does not know is said, and no search starts on it.
    await tester.enterText(typed('Opponent rating'), '3000');
    await tester.pump();
    expect(find.text('Opponent rating: 1100 to 2900'), findsOneWidget);
    expect(settings.value.opponentElo, 1800);
    await tester.tap(find.widgetWithText(FilledButton, 'Expectimax'));
    await tester.pump();
    expect(search.running, isFalse);
  });

  /// Unfolds what is rarely changed.
  Future<void> showMore(WidgetTester tester) async {
    await tester.ensureVisible(find.text('More settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More settings'));
    await tester.pumpAndSettle();
  }

  testWidgets('More settings unfolds what is rarely changed and writes it', (
    tester,
  ) async {
    await pump(tester);
    await showMore(tester);
    final rows = find
        .descendant(
          of: find.byType(SearchPane),
          matching: find.byType(Scrollable),
        )
        .at(1);
    for (final name in [
      'Moves compared later',
      'Skip replies rarer than 1 in',
      'Engine depth',
      'Evaluation',
      'Other side too',
    ]) {
      await tester.scrollUntilVisible(find.text(name), 100, scrollable: rows);
      expect(find.text(name), findsOneWidget);
    }
    await tester.ensureVisible(find.text('ChessDB'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ChessDB'));
    await tester.scrollUntilVisible(
      find.text('Moves compared later'),
      -100,
      scrollable: rows,
    );
    await tester.enterText(typed('Moves compared later'), '2');
    await tester.enterText(typed('Skip replies rarer than 1 in'), '50');
    await tester.pump();
    expect(settings.value.expectimax.candidateMoves, 2);
    expect(SearchRequest.of(settings.value).replyFloor, 0.02);
    expect(settings.value.expectimax.source, EvaluationSource.chessDb);
    // A number out of range is said, not taken, and nothing starts on it.
    await tester.enterText(typed('Moves compared later'), '0');
    await tester.pump();
    expect(find.text('Moves compared later: 1 to 218'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Expectimax'));
    await tester.pump();
    expect(search.running, isFalse);
    expect(settings.value.expectimax.candidateMoves, 2);
    // Folding them puts the number back.
    await showMore(tester);
    expect(find.text('Moves compared later'), findsNothing);
    expect(find.text('Moves compared later: 1 to 218'), findsNothing);
  });

  testWidgets('results take the settings\' room, the gear brings those back '
      'in their place, and a search started there shows its results', (
    tester,
  ) async {
    await searched(tester);
    expect(find.text('Your move'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.widgetWithText(TextButton, 'White'), findsOneWidget);
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pumpAndSettle();
    expect(find.text('Your move'), findsNothing);
    expect(
      find.text('Settings'),
      findsOneWidget,
      reason: 'where the moves are',
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Show moves'));
    await tester.pumpAndSettle();
    expect(find.text('Your move'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show moves'), findsOneWidget, reason: 'the gear');
    await tester.enterText(typed('Opponent rating'), '1500');
    await tester.pumpAndSettle();
    await run(tester);
    expect(find.text('Your move'), findsOneWidget);
    expect(search.found!.request.elo, 1500);
    expect(find.byTooltip('Expectimax settings'), findsOneWidget);
  });

  testWidgets('building lines keeps only its depth; a running search '
      'shows the settings without letting them change', (tester) async {
    search.dispose();
    final tools = Completer<SearchTools>();
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) => tools.future,
    );
    await pump(tester);
    await tester.tap(find.text('Build lines'));
    await tester.pump();
    expect(settings.value.expectimax.method, SearchMethod.mainline);
    // The rating and the count of moves have no part in it.
    expect(typed('Opponent rating'), findsNothing);
    expect(typed('Moves compared'), findsNothing);
    expect(valueIn(tester, typed('Replies followed for')), '8');
    expect(find.widgetWithText(FilledButton, 'Build'), findsOneWidget);
    await tester.tap(find.text('Score moves'));
    await tester.pump();
    final run = search.start(SearchRequest.of(settings.value));
    await tester.pump();
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pump();
    expect(find.text('Pause the search to change these.'), findsOneWidget);
    expect(tester.widget<TextField>(typed('Opponent rating')).enabled, isFalse);
    await tester.tap(find.text('Build lines'));
    await tester.pump();
    expect(settings.value.expectimax.method, SearchMethod.practical);
    search.finish();
    tools.complete(
      SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    await tester.runAsync(() => run);
    await tester.pump();
    expect(find.text('Pause the search to change these.'), findsNothing);
  });

  testWidgets('where replies come from is typed; a database falls back to '
      'the model, at its rating', (tester) async {
    await pump(tester);
    await tester.enterText(typedReplies, 'twic');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.expectimax.replies, ReplySource.twic);
    expect(SearchRequest.of(settings.value).replyKey, 'twic+maia<10');
    expect(valueIn(tester, typedReplies), 'TWIC games');
    expect(
      searchPlan(SearchRequest.of(settings.value)),
      'Compared the best 4 moves against TWIC games, or Maia 2200 where '
      'those have under 10.',
    );
    expect(find.textContaining('Fall back to Maia under'), findsOneWidget);
    expect(typed('Opponent rating'), findsOneWidget);
    await tester.enterText(typed('Fall back to Maia under'), '25');
    await tester.pump();
    expect(SearchRequest.of(settings.value).fallbackUnder, 25);
    final fallback = find.byWidgetPredicate(
      (w) => w is Checkbox && w.semanticLabel == 'Fall back to Maia',
    );
    await tester.ensureVisible(fallback);
    await tester.pumpAndSettle();
    await tester.tap(fallback);
    await tester.pump();
    expect(settings.value.expectimax.maiaFallback, isFalse);
    expect(SearchRequest.of(settings.value).fallbackUnder, isNull);
    expect(SearchRequest.of(settings.value).replyKey, 'twic');
    expect(typed('Opponent rating'), findsNothing, reason: 'nobody to rate');
  });

  testWidgets('DSC is a choice of its own: picking it makes it the opponent '
      'model, which a database keeps to fall back to', (tester) async {
    await pump(tester);
    await tester.enterText(typedReplies, 'dsc');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.opponentModel, OpponentModel.dsc);
    expect(settings.value.expectimax.replies, ReplySource.maia);
    expect(valueIn(tester, typedReplies), 'DSC');
    expect(typed('Opponent rating'), findsOneWidget);
    final request = SearchRequest.of(settings.value);
    expect(request.model, OpponentModel.dsc);
    expect(request.replyKey, 'dsc');
    expect(searchPlan(request), 'Compared the best 4 moves against DSC 2200.');

    expect(
      find.text('Opponent model'),
      findsNothing,
      reason: 'Replies from already chooses it',
    );

    // Behind a database the model is a setting of its own.
    await tester.enterText(typedReplies, 'twic');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.opponentModel, OpponentModel.dsc, reason: 'kept');
    expect(SearchRequest.of(settings.value).replyKey, 'twic+dsc<10');
    expect(find.textContaining('Fall back to DSC under'), findsOneWidget);
    expect(find.text('Opponent model'), findsOneWidget);
    await tester.ensureVisible(find.text('Maia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maia'));
    await tester.pump();
    expect(settings.value.opponentModel, OpponentModel.maia);
    expect(settings.value.expectimax.replies, ReplySource.twic);
    expect(find.textContaining('Fall back to Maia under'), findsOneWidget);
  });

  testWidgets('the bar fits a pane at its narrowest', (tester) async {
    await pump(tester, width: 240);
    expect(tester.takeException(), isNull);
    await showMore(tester);
    expect(tester.takeException(), isNull);
  });

  for (final width in [275.1, 320.0, 480.0]) {
    testWidgets('the bar fits ${width}px at 130% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, width: width);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(typed('Depth'), '4');
      await tester.pumpAndSettle();
      expect(settings.value.expectimax.depth, 4);
      await showMore(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the arrow of the move pointed at goes when the board moves on '
      'under the still pointer', (tester) async {
    await searched(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('e4')));
    expect(fixture.session.cursor.pointed.value?.uci, 'e2e4');
    await tester.pump(previewDelay);
    expect(find.byType(StaticChessboard), findsNothing, reason: 'a move away');
    fixture.session.playMove('e2e4');
    await tester.pump();
    expect(find.text('Their reply'), findsOneWidget, reason: 'other rows');
    expect(fixture.session.cursor.pointed.value, isNull);
  });

  testWidgets('the rows a click brings up under the still pointer are not '
      'pointed at until it moves', (tester) async {
    await searched(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final at = tester.getCenter(find.byType(PreviewTarget).first);
    await mouse.moveTo(at);
    final pointed = fixture.session.cursor.pointed;
    expect(pointed.value, isNotNull);
    await mouse.down(at);
    await mouse.up();
    await tester.pump();
    expect(find.text('Their reply'), findsOneWidget, reason: 'the move played');
    await tester.pump(previewDelay);
    expect(pointed.value, isNull);
    await mouse.moveTo(at + const Offset(3, 0));
    expect(pointed.value?.from, fixture.session.cursor.fen);
  });

  testWidgets('a board another search covered with other settings says so '
      'rather than that nothing is saved', (tester) async {
    await searched(tester);
    await settings.update(settings.value.copyWith(opponentElo: 1500));
    fixture.session.playMove('e2e4');
    await tester.pumpAndSettle();
    await run(tester);
    fixture.session.cursor.back();
    await tester.pumpAndSettle();
    expect(find.textContaining('earched with other settings'), findsOne);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('picking the other side turns the board, and the next search '
      'is for it', (tester) async {
    await pump(tester);
    expect(fixture.session.orientation, Side.white);
    await tester.tap(find.text('Black'));
    await tester.pump();
    expect(fixture.session.orientation, Side.black);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Expectimax'));
      while (!search.running) {
        await Future<void>.delayed(Duration.zero);
      }
      // A search keeps the side it started with.
      await tester.pump();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Black'))
            .onPressed,
        isNull,
      );
      search.finish();
      while (search.running) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pumpAndSettle();
    expect(search.found!.side, Side.black);
    await tester.tap(find.widgetWithText(TextButton, 'Black'));
    await tester.pump();
    expect(fixture.session.orientation, Side.white);
  });

  testWidgets('the values at the board, following it: every move of ours, '
      'then their replies most played first with the trap marked', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(typed('Depth'), '2');
    await settings.update(
      settings.value.copyWith(
        expectimax: settings.value.expectimax.copyWith(rootMoves: 6),
      ),
    );
    await tester.pumpAndSettle();
    await run(tester);
    expect(settings.value.expectimax.depth, 2);
    expect(find.text('Your move'), findsOneWidget);
    // Depth is on the Engine value's hover, not a column of its own.
    expect(find.byTooltip(RegExp(r'Depth 22$')), findsWidgets);
    expect(find.text('22'), findsNothing);
    // One side was searched, so one score column beside the engine's; the
    // side is named on its button alone.
    expect(find.text('Expected'), findsOneWidget);
    expect(find.text('They play'), findsOneWidget);
    expect(find.byTooltip('Kd8 70%'), findsNWidgets(6));
    expect(find.text('White'), findsOneWidget, reason: 'the side\'s button');
    expect(find.text('Black'), findsNothing);
    // The search covers the board to the depth asked for: going on would
    // add nothing, so the button offers one half-move more.
    expect(find.widgetWithText(FilledButton, 'Resume'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Deeper'), findsOneWidget);
    expect(
      find.byTooltip('Searched 2 half-moves deep here; search 3'),
      findsOneWidget,
    );
    // Six root moves keep every legal move, weak ones included.
    expect(find.text('e4'), findsOneWidget);
    expect(find.text('e3'), findsOneWidget);
    await tester.tap(find.text('e4'));
    await tester.pumpAndSettle();
    expect(fixture.session.cursor.currentMove?.san, 'e4');
    expect(find.text('Their reply'), findsOneWidget);
    expect(find.text('Played'), findsOneWidget);
    expect(find.text('Kd8'), findsOneWidget);
    expect(find.text('Kf7?'), findsOneWidget, reason: 'a trap');
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);
    // Off the search: another root.
    await fixture.session.showAnalysisBoard(analysisBoard(side: Side.white));
    await tester.pumpAndSettle();
    expect(find.text('No results open here'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    // Nothing to make lines of on the analysis board.
    expect(find.text('Make lines'), findsNothing);
  });
}
