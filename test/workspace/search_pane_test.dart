import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/evaluation_source.dart';
import 'package:chess_auto_prep/chess/generation/expectimax_options.dart';
import 'package:chess_auto_prep/chess/generation/finds.dart';
import 'package:chess_auto_prep/chess/opponent_model.dart';
import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/board/preview_target.dart';
import 'package:chess_auto_prep/workspace/search/fill_gaps.dart';
import 'package:chess_auto_prep/workspace/search/fill_states.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:chess_auto_prep/workspace/search/search_line.dart';
import 'package:chess_auto_prep/workspace/search/search_pane.dart';
import 'package:chess_auto_prep/workspace/search/search_results.dart';
import 'package:chess_auto_prep/workspace/search/search_settings.dart';
import 'package:chess_auto_prep/workspace/search/search_status.dart';
import 'package:chessground/chessground.dart' show StaticChessboard;
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chess/generation/scripted_sources.dart';
import '../support/app_fonts.dart';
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
  late FillGaps fill;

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
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => FillReady(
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
    fill.dispose();
    settings.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onShowPositions,
    ValueChanged<KeptFind>? onOpenTrap,
    VoidCallback? onSaveBoard,
    DraftOffer? Function()? draftOffer,
    double width = 560,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: SizedBox(
          width: width,
          height: 480,
          child: SearchPane(
            fill: fill,
            session: fixture.session,
            settings: settings,
            onShowPositions: onShowPositions,
            onOpenTrap: onOpenTrap,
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
      while (!fill.running) {
        await Future<void>.delayed(Duration.zero);
      }
      while (fill.running) {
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
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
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
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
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
    expect(find.text('Save to repertoire…'), findsNothing);
    await tester.runAsync(
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    expect(fill.canMakeLines, isFalse);
    expect(find.text('Make lines'), findsNothing);
    await tester.tap(find.text('Save to repertoire…'));
    expect(saved, 1);
    // Saved: the same line, now a chapter of the side searched.
    await tester.runAsync(() => openChapter('White'));
    await tester.pump();
    expect(fill.canMakeLines, isTrue);
    expect(find.text('Save to repertoire…'), findsNothing);
    expect(find.text('Make lines'), findsOneWidget);
  });

  testWidgets('a board search makes no lines in a chapter of the other side '
      'or of another start', (tester) async {
    await pump(tester, onSaveBoard: () {});
    await tester.runAsync(
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.runAsync(() => openChapter('Black'));
    await tester.pump();
    expect(fill.canMakeLines, isFalse);
    await tester.runAsync(
      () => openChapter('White', fen: '4k3/8/8/8/8/8/3P4/4K3 w - - 0 1'),
    );
    await tester.pump();
    expect(fill.canMakeLines, isFalse);
    expect(find.text('Make lines'), findsNothing);
    expect(find.text('Save to repertoire…'), findsNothing);
  });

  testWidgets('the bar shows the Positions beside the gear', (tester) async {
    var shown = 0;
    await pump(tester, onShowPositions: () => shown++);
    await tester.tap(find.byTooltip('Positions the searches found'));
    expect(shown, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('after a run that found a trap, Next trap takes the board to '
      'it with the opponent to move', (tester) async {
    fill.dispose();
    final store = FindsStore.inMemory();
    final finds = Finds(store: () => store);
    addTearDown(finds.dispose);
    addTearDown(store.close);
    final afterE4 = afterUci(positionOf(kingAndPawn), 'e2e4');
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      finds: finds,
      tools: (_) async => FillReady(
        evaluator: ScriptedEvaluator(
          scores: {afterE4.fen: -100, afterUci(afterE4, 'e8f7').fen: 200},
        ),
        policy: const ScriptedPolicy({'e8d8': 0.7, 'e8f7': 0.3}),
        release: () async {},
      ),
    );
    // Found by a deeper search, off this one's lines: worth more, and never
    // walked to from here.
    store.keep(
      const [
        Find(
          kind: FindKind.trap,
          sans: ['Kd2', 'Kd8', 'Kc3', 'Kc7'],
          ply: 4,
          keyPly: 3,
          fen: Fen(kingAndPawn),
          evalCp: 900,
          lossCp: 900,
          share: 1,
          reach: 1,
          worth: 1000,
        ),
      ],
      side: Side.white,
      rootFen: const Fen(kingAndPawn),
      elo: 2200,
      at: DateTime(2026),
    );
    KeptFind? opened;
    await pump(tester, onOpenTrap: (trap) => opened = trap);
    expect(find.text('Next trap'), findsNothing);
    await tester.runAsync(() async {
      await fill.start(const FillRequest(elo: 2200, depthPlies: 2));
      while (finds.recorded is! FindsKept) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pump();
    await tester.tap(find.text('Next trap'));
    expect(opened!.find.sans.take(2), ['e4', 'Kf7']);
    expect(opened!.find.keyPly, 1);
    // On another board that plays the line, the way to the next trap stands
    // alone: what a new search would be says nothing of these results.
    final elsewhere = analysisBoard(
      side: Side.white,
      root: const Fen(kingAndPawn),
      sans: const ['e4', 'Kf7'],
    );
    await tester.runAsync(
      () => fixture.session.showAnalysisBoard(elsewhere, null, true),
    );
    fixture.session.cursor.back();
    await tester.pump();
    expect(find.text('Next trap'), findsOneWidget);
    expect(find.textContaining('Maia 2200'), findsNothing);
    // Searched on, the board is kept: the next line gets another.
    final searched = fixture.session.analysisPage;
    await tester.runAsync(
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 1)),
    );
    await tester.runAsync(
      () => fixture.session.showAnalysisBoard(elsewhere, null, true),
    );
    expect(fixture.session.analysisPage, isNot(same(searched)));
    // An empty board too, which anything put up takes over otherwise.
    await tester.runAsync(
      () => fixture.session.showAnalysisBoard(analysisBoard(side: Side.white)),
    );
    final empty = fixture.session.analysisPage;
    await tester.runAsync(
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 1)),
    );
    await tester.runAsync(
      () => fixture.session.showAnalysisBoard(elsewhere, null, true),
    );
    expect(fixture.session.analysisPage, isNot(same(empty)));
    await tester.pump();
    // Another board has nothing of the search to walk.
    await tester.runAsync(
      () => fixture.session.showAnalysisBoard(analysisBoard(side: Side.white)),
    );
    await tester.pump();
    expect(find.text('Next trap'), findsNothing);
  });

  testWidgets('a failed tree save offers retry and explicit discard', (
    tester,
  ) async {
    fill.dispose();
    fixture.externalEdit(
      '// Color: White\n[Event "Main"]\n[Result "*"]\n[FEN "$kingAndPawn"]\n[SetUp "1"]\n\n1. e4 *',
    );
    await fixture.session.open(fixture.ref);
    final published = <String>[];
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => FillReady(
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
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
    );
    await tester.pump();
    expect(fill.state, isA<FillDone>());
    expect(fill.canMakeLines, isTrue);
    expect(find.text('Retry save'), findsOneWidget);
    expect(fill.canStart, isFalse);
    await tester.tap(find.text('Discard tree save'));
    await tester.pump();
    expect(fill.canStart, isTrue);
    expect(published, hasLength(1));
  });

  testWidgets('a run the model stops says so after its depth and positions', (
    tester,
  ) async {
    fill.dispose();
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => FillReady(
        evaluator: ScriptedEvaluator(),
        policy: const AbsentPolicy(),
        release: () async {},
      ),
      keepTree: (_, _, {required runId}) async {},
    );
    await pump(tester);
    await tester.runAsync(
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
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
    fill.dispose();
    final tools = Completer<FillToolsResult>();
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) => tools.future,
    );
    await pump(tester);
    final run = fill.start(const FillRequest(elo: 2200));
    await tester.pump();
    final button = tester.getRect(find.byType(FilledButton));
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await tester.tap(find.text('Finish depth 1'));
    await tester.pump();
    expect((fill.state as FillRunning).lastPly, 1);
    expect(find.text('Finish depth 1'), findsNothing);
    expect(find.textContaining('Pausing after depth 1'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Pause'));
    await tester.pump();
    expect((fill.state as FillRunning).finishing, isTrue);
    tools.complete(
      FillReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    await tester.runAsync(() => run);
    await tester.pump();
    expect(fill.running, isFalse);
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
    fill.dispose();
    final tools = Completer<FillToolsResult>();
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) => tools.future,
    );
    final run = fill.start(const FillRequest(elo: 2200));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Center(
            child: SizedBox(
              width: 280,
              child: SearchStatusLine(
                fill: fill,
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
    expect((fill.state as FillRunning).lastPly, 1);
    fill.cancel();
    tools.complete(
      FillReady(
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
      () => fill.start(const FillRequest(elo: 2200, depthPlies: 2)),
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
                fill: fill,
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

  testWidgets('before a search the tab is one sentence whose values are '
      'typed where they stand, and nothing is said twice', (tester) async {
    await pump(tester);
    for (final words in [
      'For',
      'compare the best',
      'moves',
      'against players rated',
      'as',
      'predicts them',
      'looking ahead',
    ]) {
      expect(find.text(words), findsOneWidget);
    }
    expect(find.widgetWithText(TextButton, 'White'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(4));
    expect(valueIn(tester, typed('Moves compared')), '4');
    expect(valueIn(tester, typed('Opponent rating')), '2200');
    expect(valueIn(tester, typedReplies), 'Maia');
    expect(valueIn(tester, typed('Depth')), 'until paused');
    expect(find.textContaining('2200'), findsOneWidget);
    expect(find.text('half-moves'), findsNothing, reason: 'no number yet');

    await tester.enterText(typed('Moves compared'), '1');
    await tester.enterText(typed('Opponent rating'), '1800');
    await tester.enterText(typed('Depth'), '6');
    await tester.pump();
    expect(find.text('move'), findsOneWidget);
    expect(find.text('half-moves'), findsOneWidget);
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
    expect(fill.running, isFalse);
  });

  testWidgets('the gear adds the settings rarely changed under the sentence '
      'and writes them', (tester) async {
    await pump(tester);
    expect(find.text('Method'), findsNothing);
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pump();
    expect(find.text('compare the best'), findsOneWidget);
    expect(find.text('Maia rating'), findsNothing, reason: 'in the sentence');
    final rows = find
        .descendant(
          of: find.byType(SearchPane),
          matching: find.byType(Scrollable),
        )
        .at(1);
    for (final name in [
      'Method',
      'Moves compared later',
      'Other side too',
      'Search replies met once in',
      'Engine depth',
      'Evaluation',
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
    await tester.enterText(typed('Search replies met once in'), '50');
    await tester.pump();
    expect(settings.value.expectimax.candidateMoves, 2);
    expect(FillRequest.of(settings.value).replyFloor, 0.02);
    expect(settings.value.expectimax.source, EvaluationSource.chessDb);
    // A number out of range is said, not taken, and nothing starts on it.
    await tester.enterText(typed('Moves compared later'), '0');
    await tester.pump();
    expect(find.text('Moves compared later: 1 to 218'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Expectimax'));
    await tester.pump();
    expect(fill.running, isFalse);
    expect(settings.value.expectimax.candidateMoves, 2);
    // Closing the gear puts the number back and leaves the sentence.
    await tester.tap(find.byTooltip('Fewer settings'));
    await tester.pump();
    expect(find.text('Moves compared later'), findsNothing);
    expect(find.text('Moves compared later: 1 to 218'), findsNothing);
    expect(find.text('compare the best'), findsOneWidget);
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
      find.widgetWithText(TextButton, 'White'),
      findsOneWidget,
      reason: 'the side is in the sentence alone then',
    );
    expect(find.byTooltip('Show results'), findsOneWidget);
    await tester.enterText(typed('Opponent rating'), '1500');
    await tester.pumpAndSettle();
    await run(tester);
    expect(find.text('Your move'), findsOneWidget);
    expect(fill.found!.request.elo, 1500);
    expect(find.byTooltip('Expectimax settings'), findsOneWidget);
  });

  testWidgets('the ChessDB mainline keeps only its depth; a running search '
      'shows the settings without letting them change', (tester) async {
    fill.dispose();
    final tools = Completer<FillToolsResult>();
    fill = FillGaps(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) => tools.future,
    );
    await pump(tester);
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pump();
    await tester.tap(find.text('ChessDB mainline'));
    await tester.pump();
    expect(settings.value.expectimax.method, SearchMethod.mainline);
    // The rating and the count of moves have no part in it.
    expect(find.text('play ChessDB\'s best moves'), findsOneWidget);
    expect(typed('Opponent rating'), findsNothing);
    expect(typed('Moves compared'), findsNothing);
    expect(valueIn(tester, typed('Half-moves')), '8');
    expect(find.widgetWithText(FilledButton, 'Build'), findsOneWidget);
    await tester.tap(find.text('Against players'));
    await tester.pump();
    final run = fill.start(FillRequest.of(settings.value));
    await tester.pump();
    expect(find.text('Pause the search to change these.'), findsOneWidget);
    expect(tester.widget<TextField>(typed('Opponent rating')).enabled, isFalse);
    await tester.tap(find.text('ChessDB mainline'));
    await tester.pump();
    expect(settings.value.expectimax.method, SearchMethod.practical);
    fill.finish();
    tools.complete(
      FillReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    await tester.runAsync(() => run);
    await tester.pump();
    expect(find.text('Pause the search to change these.'), findsNothing);
  });

  testWidgets('where replies come from is typed in the sentence; a database '
      'has no rating there, and the gear has its fallback', (tester) async {
    await pump(tester);
    await tester.enterText(typedReplies, 'twic');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.expectimax.replies, ReplySource.twic);
    expect(FillRequest.of(settings.value).replyKey, 'twic+maia<10');
    expect(find.text('against replies from'), findsOneWidget);
    expect(valueIn(tester, typedReplies), 'TWIC games');
    expect(typed('Opponent rating'), findsNothing);
    expect(
      searchPlan(FillRequest.of(settings.value)),
      'Compared the best 4 moves against TWIC games, or Maia 2200 where '
      'those have under 10.',
    );
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pump();
    expect(find.text('Fall back to Maia under'), findsOneWidget);
    expect(find.text('Maia rating'), findsOneWidget);
    await tester.enterText(typed('Fall back to Maia under'), '25');
    await tester.pump();
    expect(FillRequest.of(settings.value).fallbackUnder, 25);
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Checkbox && w.semanticLabel == 'Fall back to Maia',
      ),
    );
    await tester.pump();
    expect(settings.value.expectimax.maiaFallback, isFalse);
    expect(FillRequest.of(settings.value).fallbackUnder, isNull);
    expect(FillRequest.of(settings.value).replyKey, 'twic');
    expect(find.text('Maia rating'), findsNothing);
  });

  testWidgets('DSC is a choice of its own in the sentence: picking it makes '
      'it the opponent model, and the gear names it', (tester) async {
    await pump(tester);
    await tester.enterText(typedReplies, 'dsc');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.opponentModel, OpponentModel.dsc);
    expect(settings.value.expectimax.replies, ReplySource.maia);
    expect(valueIn(tester, typedReplies), 'DSC');
    expect(typed('Opponent rating'), findsOneWidget);
    final request = FillRequest.of(settings.value);
    expect(request.model, OpponentModel.dsc);
    expect(request.replyKey, 'dsc');
    expect(searchPlan(request), 'Compared the best 4 moves against DSC 2200.');

    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pump();
    expect(
      find.text('Opponent model'),
      findsNothing,
      reason: 'the sentence already chooses it',
    );

    // Behind a database the model has no place in the sentence, so the gear
    // chooses it.
    await tester.enterText(typedReplies, 'twic');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.opponentModel, OpponentModel.dsc, reason: 'kept');
    expect(FillRequest.of(settings.value).replyKey, 'twic+dsc<10');
    expect(find.text('Fall back to DSC under'), findsOneWidget);
    expect(find.text('Opponent model'), findsOneWidget);
    await tester.ensureVisible(find.text('Maia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maia'));
    await tester.pump();
    expect(settings.value.opponentModel, OpponentModel.maia);
    expect(settings.value.expectimax.replies, ReplySource.twic);
    expect(find.text('Fall back to Maia under'), findsOneWidget);
    expect(find.text('Maia rating'), findsOneWidget);
  });

  testWidgets('the bar fits a pane at its narrowest', (tester) async {
    await pump(tester, width: 240);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Expectimax settings'));
    await tester.pump();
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
      await tester.tap(find.byTooltip('Expectimax settings'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Fewer settings'), findsOneWidget);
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
    expect(find.text('compare the best'), findsOneWidget);
  });

  testWidgets('the side\'s button turns the board, and the next search is '
      'for the side it then names', (tester) async {
    await pump(tester);
    expect(fixture.session.orientation, Side.white);
    await tester.tap(find.byTooltip('Search for Black and turn the board (F)'));
    await tester.pump();
    expect(fixture.session.orientation, Side.black);
    expect(find.widgetWithText(TextButton, 'Black'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Expectimax'));
      while (!fill.running) {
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
      fill.finish();
      while (fill.running) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pumpAndSettle();
    expect(fill.found!.side, Side.black);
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
    expect(find.text('Score'), findsOneWidget);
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
    expect(find.text('compare the best'), findsOneWidget);
    // Nothing to make lines of on the analysis board.
    expect(find.text('Make lines'), findsNothing);
  });

  // On the desktop a press outside a box leaves it before the button hears
  // of the press.
  testWidgets('a press on the button uses what is typed or says why it '
      'cannot, never what was there before', (tester) async {
    await pump(tester);
    Future<void> press() async {
      await tester.tap(
        find.widgetWithText(FilledButton, 'Expectimax'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump();
    }

    await tester.enterText(typed('Opponent rating'), '3000');
    await press();
    expect(fill.running, isFalse);
    expect(valueIn(tester, typed('Opponent rating')), '3000');
    expect(find.text('Opponent rating: 1100 to 2900'), findsOneWidget);
    // Two sources fit, so neither is searched with; one fits and is taken.
    await tester.enterText(typedReplies, 'lichess');
    await press();
    expect(fill.running, isFalse);
    expect(
      find.text('Replies from: Lichess masters, Lichess players'),
      findsOneWidget,
    );
    await tester.enterText(typedReplies, 'twic');
    await tester.pump();
    await tester.enterText(typed('Depth'), '1');
    await tester.pump();
    await tester.runAsync(() async {
      await press();
      while (fill.running || fill.found == null) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    expect(fill.found!.request.replies, ReplySource.twic);
    expect(fill.found!.request.depthPlies, 1);
    expect(fill.found!.request.elo, 2200);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('a number that grows out of range does not leave the setting at '
      'the digits it began with', (tester) async {
    await pump(tester);
    for (final typing in ['1', '10', '100', '99999999999999999999']) {
      await tester.enterText(typed('Depth'), typing);
      await tester.pump();
    }
    expect(find.text('Depth: 1 to 64, or empty'), findsOneWidget);
    expect(settings.value.expectimax.depth, isNull);
    for (final typing in ['', '0', '2', '21', '219']) {
      await tester.enterText(typed('Moves compared'), typing);
      await tester.pump();
    }
    expect(settings.value.expectimax.rootMoves, 4);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    expect(valueIn(tester, typed('Moves compared')), '4');
    expect(valueIn(tester, typed('Depth')), 'until paused');
    expect(find.textContaining('1 to'), findsNothing);
  });

  testWidgets('a number half typed when the board steps on to results does '
      'not hold the button', (tester) async {
    await searched(tester);
    await fixture.session.showAnalysisBoard(analysisBoard(side: Side.white));
    await tester.pumpAndSettle();
    await tester.enterText(typed('Opponent rating'), '3');
    await tester.pump();
    expect(find.text('Opponent rating: 1100 to 2900'), findsOneWidget);
    await fixture.session.showAnalysisBoard(
      analysisBoard(side: Side.white, root: const Fen(kingAndPawn)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your move'), findsOneWidget);
    expect(find.text('Opponent rating: 1100 to 2900'), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Deeper'));
      while (fill.found!.request.depthPlies != 3 || fill.running) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    await tester.pumpAndSettle();
    expect(settings.value.expectimax.depth, 3);
  });

  testWidgets('with the board turned, the last search is said to be for the '
      'other side, not to be elsewhere', (tester) async {
    await searched(tester);
    fixture.session.flip();
    await tester.pumpAndSettle();
    expect(find.text('The last search was for White'), findsOneWidget);
    expect(find.text('Go back'), findsNothing, reason: 'it is this board');
    fixture.session.flip();
    await tester.pumpAndSettle();
    expect(find.text('Your move'), findsOneWidget);
  });

  testWidgets('Tab goes through the sentence as it is read, and a screen '
      'reader has a name for every box', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, width: 320);
    for (final name in [
      'Moves compared',
      'Opponent rating',
      'Replies from',
      'Depth',
    ]) {
      expect(find.bySemanticsLabel(RegExp(name)), findsWidgets);
    }
    FocusNode focusOf(Finder box) => tester.widget<TextField>(box).focusNode!;
    focusOf(typed('Moves compared')).requestFocus();
    await tester.pump();
    for (final next in [
      typed('Opponent rating'),
      typedReplies,
      typed('Depth'),
    ]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusOf(next).hasFocus, isTrue);
    }
    semantics.dispose();
  });

  for (final method in SearchMethod.values) {
    testWidgets('at 150% text in a 320px card every word and value of '
        '${method.name} is whole', (tester) async {
      await tester.runAsync(loadAppFonts);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final replies in ReplySource.values) {
        await settings.update(
          settings.value.copyWith(
            expectimax: ExpectimaxOptions(method: method, replies: replies),
          ),
        );
        await pump(tester, width: 320);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final box in tester.stateList<EditableTextState>(
          find.byType(EditableText),
        )) {
          expect(
            box.renderEditable.maxScrollExtent,
            0,
            reason: '"${box.textEditingValue.text}" is cut',
          );
        }
      }
    });
  }
}
