import 'dart:math';

import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_pane.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_settings.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chessground/chessground.dart' show StaticChessboard;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/scripted_engine.dart';
import '../support/session_fixture.dart';

void main() {
  late SessionFixture fixture;
  late DocumentSession session;
  late ScriptedEngine engine;
  late EngineAnalysis analysis;
  late SettingsStore settings;
  late ValueNotifier<bool> settingsOpen;

  setUp(() async {
    settings = SettingsStore();
    settingsOpen = ValueNotifier(false);
    fixture = await openSession(blackChapter);
    session = fixture.session;
    engine = ScriptedEngine();
    analysis = EngineAnalysis(session, () async => Started(engine));
  });

  tearDown(() {
    settingsOpen.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: Column(
          children: [
            EnginePane(
              session: session,
              analysis: analysis,
              settings: settings,
              settingsOpen: settingsOpen,
              coresAvailable: 4,
            ),
          ],
        ),
      ),
    ),
  );

  /// Switches the engine on and gives it the Sicilian as its best line.
  Future<void> analyse(WidgetTester tester) async {
    await pump(tester);
    await analysis.enable();
    await tester.pump();
    engine.current.emit(
      line(score: const Centipawns(-35), depth: 18, pv: ['c7c5', 'g1f3']),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('starting the engine reveals the compact header and lines', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Engine'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(find.text('Scripted 1'), findsOneWidget);
    engine.current.emit(
      line(score: const Centipawns(-35), depth: 18, pv: ['c7c5', 'g1f3']),
    );
    engine.current.emit(
      line(multiPv: 2, score: const MateIn(-2), pv: ['e7e5']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    // Black to move, so the engine's -0.35 is +0.35 for White. The score
    // is read in the row's gutter and nowhere larger.
    expect(find.text('+0.35'), findsOneWidget);
    expect(find.text('Depth 18 · Scripted 1'), findsOneWidget);
    expect(find.text('1... c5'), findsOneWidget);
    expect(find.text('2. Nf3'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(find.text('1... e5'), findsOneWidget);
  });

  testWidgets('off, the switch stays; on, every row keeps its height '
      'before and after it has a line', (tester) async {
    await pump(tester);
    expect(tester.getSize(find.byType(EnginePane)).height, engineBarHeight);
    await analysis.enable();
    await tester.pump();
    final before = tester.getSize(find.byType(EnginePane));
    expect(before.height, engineBarHeight + engineRowHeight * 3);
    engine.current.emit(
      line(score: const Centipawns(-35), depth: 18, pv: ['c7c5', 'g1f3']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getSize(find.byType(EnginePane)), before);
    await tester.tap(find.byTooltip('Turn engine off'));
    await tester.pump();
    expect(tester.getSize(find.byType(EnginePane)).height, engineBarHeight);
    expect(analysis.enabled, isFalse);
  });

  testWidgets('a tick without the best line promotes no other line', (
    tester,
  ) async {
    await pump(tester);
    await analysis.enable();
    await tester.pump();
    engine.current.emit(
      line(multiPv: 2, score: const Centipawns(-35), depth: 18, pv: ['e7e5']),
    );
    engine.current.emit(
      line(multiPv: 3, score: const Centipawns(-50), depth: 18, pv: ['g8f6']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Scripted 1'), findsOneWidget, reason: 'no depth yet');
    expect(find.text('+0.35'), findsOneWidget);
    expect(find.text('1... e5'), findsOneWidget);
    expect(find.text('1... Nf6'), findsOneWidget);
    engine.current.emit(
      line(score: const Centipawns(-20), depth: 18, pv: ['c7c5']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Depth 18 · Scripted 1'), findsOneWidget);
    expect(find.text('+0.20'), findsOneWidget);
  });

  testWidgets('the depth is said once, in the status, for the best line; '
      'each score keeps its row until the position changes', (tester) async {
    await analyse(tester);
    final height = tester.getSize(find.byType(EnginePane)).height;
    engine.current.emit(
      line(multiPv: 2, depth: 17, score: const MateIn(-2), pv: ['e7e5']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('Depth'), findsOneWidget, reason: 'not a row');
    expect(find.text('Depth 18 · Scripted 1'), findsOneWidget);
    engine.current.emit(
      line(depth: 35, score: const Centipawns(-20), pv: ['c7c5']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Depth 35 · Scripted 1'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget, reason: 'the second line stays');
    engine.current.end();
    await tester.pumpAndSettle();
    expect(find.text('Depth 35 · Scripted 1'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(tester.getSize(find.byType(EnginePane)).height, height);
    session.cursor.forward();
    await tester.pump();
    expect(find.text('Scripted 1'), findsOneWidget);
    expect(find.text('#2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the status says how fast and how far the engine has searched, '
      'and leaves out the depth a found mate runs out to', (tester) async {
    await pump(tester);
    await analysis.enable();
    await tester.pump();
    engine.current.emit(
      const EngineLine(
        multiPv: 1,
        depth: 24,
        score: Centipawns(-35),
        pv: ['c7c5'],
        nodes: 345000000,
        nps: 12400000,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.text('Depth 24 · 12 MN/s · 345M nodes · Scripted 1'),
      findsOneWidget,
    );
    engine.current.emit(
      const EngineLine(
        multiPv: 1,
        depth: 245,
        score: MateIn(3),
        pv: ['c7c5'],
        nodes: 2100000000,
        nps: 850000,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('850 kN/s · 2.1G nodes · Scripted 1'), findsOneWidget);
  });

  testWidgets('a narrow pane says the depth and speed rather than half a '
      'name; the tooltip says it all', (tester) async {
    await tester.binding.setSurfaceSize(const Size(520, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester);
    await analysis.enable();
    await tester.pump();
    engine.current.emit(
      const EngineLine(
        multiPv: 1,
        depth: 24,
        score: Centipawns(-35),
        pv: ['c7c5'],
        nodes: 345000000,
        nps: 12400000,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Depth 24 · 12 MN/s'), findsOneWidget);
    expect(
      find.byTooltip('Depth 24 · 12 MN/s · 345M nodes · Scripted 1'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('an engine standing in for the chosen one says why, after its '
      'own name', (tester) async {
    analysis.dispose();
    analysis = EngineAnalysis(
      session,
      () async => Started(engine, notice: 'Komodo did not start'),
    );
    await pump(tester);
    await analysis.enable();
    await tester.pump();
    expect(find.text('Scripted 1 · Komodo did not start'), findsOneWidget);
  });

  testWidgets(
    'resting on a move draws the line\'s first move on the board, and '
    'floats the position of one further in',
    (tester) async {
      await analyse(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      final pointed = session.cursor.pointed;
      final first = (from: session.cursor.fen, uci: 'c7c5');
      await mouse.moveTo(tester.getCenter(find.text('1... c5')));
      await tester.pump(previewDelay);
      expect(pointed.value, first);
      expect(
        find.byType(StaticChessboard),
        findsNothing,
        reason: 'a move away',
      );
      await mouse.moveTo(tester.getCenter(find.text('2. Nf3')));
      await tester.pump();
      expect(pointed.value, first);
      expect(find.byType(StaticChessboard), findsNothing, reason: 'not yet');
      await tester.pump(previewDelay);
      final board = tester.widget<StaticChessboard>(
        find.byType(StaticChessboard),
      );
      expect(board.fen, startsWith('rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/'));
      expect(board.lastMove?.uci, 'g1f3');
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(find.byType(StaticChessboard), findsNothing);
      expect(pointed.value, isNull);
    },
  );

  testWidgets('another best move under the still pointer is not the one it '
      'was pointed at', (tester) async {
    await analyse(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('1... c5')));
    engine.current.emit(
      line(score: const Centipawns(-30), depth: 19, pv: ['e7e5', 'g1f3']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('1... e5'), findsOneWidget);
    await tester.pump();
    expect(session.cursor.pointed.value, isNull);
  });

  testWidgets('the floated board goes with its row: a deeper line keeps it, '
      'a move on the board under the still pointer takes it away', (
    tester,
  ) async {
    await analyse(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('2. Nf3')));
    await tester.pump(previewDelay);
    expect(find.byType(StaticChessboard), findsOneWidget);
    engine.current.emit(
      line(score: const Centipawns(-30), depth: 19, pv: ['c7c5', 'g1f3']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(StaticChessboard), findsOneWidget, reason: 'deeper');
    session.cursor.forward();
    await tester.pump();
    expect(find.byType(StaticChessboard), findsNothing);
  });

  testWidgets('clicking a move plays the line up to it', (tester) async {
    await analyse(tester);
    await tester.tap(find.text('2. Nf3'));
    await tester.pump();
    expect(session.cursor.currentMove?.uci, 'g1f3');
    expect(session.cursor.value.parent, isNot(session.cursor.value));
    // 1... c5 2. Nf3 is the chapter's own line, so following it wrote
    // nothing.
    expect(fixture.onDisk, blackChapter);
  });

  testWidgets('a failure is written where the name was', (tester) async {
    analysis.dispose();
    analysis = EngineAnalysis(
      session,
      () async => const StartFailed('No Stockfish in this build'),
    );
    await pump(tester);
    await analysis.enable();
    await tester.pump();
    expect(find.text('No Stockfish in this build'), findsOneWidget);
    expect(find.byTooltip('Turn engine on'), findsOneWidget);
  });

  testWidgets('the crosshair keeps the threat choice, which the analysis '
      'follows; it waits for the engine', (tester) async {
    // The window's wiring: the analysis follows the setting.
    settings.addListener(
      () => analysis.showThreat(settings.value.engineThreat),
    );
    await pump(tester);
    final crosshair = find.byTooltip('Show threat');
    final button = find.widgetWithIcon(IconButton, Icons.gps_fixed);
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    await analysis.enable();
    await tester.pump();
    await tester.tap(crosshair);
    await tester.pump();
    expect(settings.value.engineThreat, isTrue);
    expect(analysis.threatShown, isTrue);
    expect(
      engine.searches.where((search) => search.depth != null),
      hasLength(1),
    );
    await tester.tap(find.byTooltip('Hide threat'));
    await tester.pump();
    expect(settings.value.engineThreat, isFalse);
    expect(analysis.threatShown, isFalse);
  });

  /// The number box in the settings row named [label].
  Finder box(String label) => find.descendant(
    of: find.widgetWithText(Row, label),
    matching: find.byType(TextField),
  );

  testWidgets('the gear turns the lines into the engine settings, typed or '
      'stepped into the shared settings, and back', (tester) async {
    // The window's wiring: the analysis follows the setting.
    settings.addListener(() => analysis.setLines(settings.value.engineLines));
    await analyse(tester);
    expect(find.text('1... c5'), findsOneWidget);
    await tester.tap(find.byTooltip('Engine settings'));
    await tester.pump();
    expect(settingsOpen.value, isTrue);
    expect(find.text('1... c5'), findsNothing, reason: 'in place of lines');
    expect(find.text('Lines shown'), findsOneWidget);
    expect(find.text('of 4'), findsOneWidget);
    expect(
      tester.widget<TextField>(box('CPU cores')).controller!.text,
      '2',
      reason: 'half of the computer until chosen',
    );
    expect(
      tester.widget<TextField>(box('Memory')).controller!.text,
      '${Settings.defaultMemoryMb}',
    );
    expect(
      tester.getSize(find.byType(EnginePane)).height,
      engineBarHeight + engineRowHeight * 3,
      reason: 'three lines leave room for the settings: nothing moves',
    );

    await tester.tap(find.byTooltip('Increase CPU cores'));
    await tester.pump();
    expect(settings.value.engineCores, 3);
    await tester.enterText(box('CPU cores'), '64');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.engineCores, 4, reason: 'kept inside the machine');
    await tester.enterText(box('Lines shown'), '1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.engineLines, 1);
    expect(analysis.multiPv, 1);
    await tester.enterText(box('Memory'), '9999');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.value.engineMemoryMb, Settings.maxMemoryMb);
    expect(
      tester.getSize(find.byType(EnginePane)).height,
      engineBarHeight + engineRowHeight * 3,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Show lines'));
    await tester.pump();
    expect(settingsOpen.value, isFalse);
    expect(find.text('CPU cores'), findsNothing);
    engine.current.emit(
      line(score: const Centipawns(-35), depth: 18, pv: ['c7c5', 'g1f3']),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('1... c5'), findsOneWidget);
    expect(
      tester.getSize(find.byType(EnginePane)).height,
      engineBarHeight + engineRowHeight,
    );
  });

  test('the room kept is the lines\' or the settings\', whichever is more, '
      'on or off', () {
    final rows = max(analysis.multiPv, engineSettingRows);
    expect(
      enginePaneHeight(analysis),
      engineBarHeight + engineRowHeight * rows,
    );
    analysis.setLines(6);
    expect(enginePaneHeight(analysis), engineBarHeight + engineRowHeight * 6);
    analysis.setLines(1);
    expect(
      enginePaneHeight(analysis),
      engineBarHeight + engineRowHeight * engineSettingRows,
    );
  });
}
