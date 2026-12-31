import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/expectimax_options.dart';
import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/search_pane.dart';
import 'package:chess_auto_prep/workspace/search/search_settings.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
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

/// What is typed into the Expectimax tab's Settings, and what a search is
/// then started with.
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
    search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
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

  Future<void> pump(WidgetTester tester, {double width = 560}) =>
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

  /// Results two half-moves deep from the board, with those settings.
  Future<void> searched(WidgetTester tester) async {
    await settings.update(
      settings.value.copyWith(
        expectimax: settings.value.expectimax.withDepth(2),
      ),
    );
    await pump(tester);
    await tester.runAsync(() => search.start(SearchRequest.of(settings.value)));
    await tester.pumpAndSettle();
  }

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
    expect(search.running, isFalse);
    expect(valueIn(tester, typed('Opponent rating')), '3000');
    expect(find.text('Opponent rating: 1100 to 2900'), findsOneWidget);
    // Two sources fit, so neither is searched with; one fits and is taken.
    await tester.enterText(typedReplies, 'lichess');
    await press();
    expect(search.running, isFalse);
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
      while (search.running || search.found == null) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    expect(search.found!.request.replies, ReplySource.twic);
    expect(search.found!.request.depthPlies, 1);
    expect(search.found!.request.elo, 2200);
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
      while (search.found!.request.depthPlies != 3 || search.running) {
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

  testWidgets('Tab goes through the settings as they are read, and a screen '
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
      typed('Depth'),
      typedReplies,
      typed('Opponent rating'),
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
