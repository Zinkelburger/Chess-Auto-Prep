// The engine's lines under a Bughouse board: a row where the team would
// wait says so, scores read as A + B's chance, a row without a score reads
// a dash, and a floated board goes when the rows are for another table.
import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_screen.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';
import 'package:chess_auto_prep/features/bughouse/lab_lines.dart';
import 'package:chess_auto_prep/features/bughouse/pocket.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_bughouse.dart';

void main() {
  late BughouseLab lab;
  late ScriptedHivemind hivemind;
  late LabEngine engine;

  void build() {
    lab = BughouseLab();
    hivemind = ScriptedHivemind();
    engine = scriptedLabEngine(lab, hivemind: hivemind);
    addTearDown(() {
      engine.dispose();
      lab.dispose();
    });
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: BughouseScreen(lab: lab, engine: engine),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The search for the team on move on [board] answers [lines], each the
  /// joint actions of one line; the other team's as [firstMoves] has it.
  Future<void> engineSays(
    WidgetTester tester,
    List<JointLine> lines, {
    BoardNumber board = BoardNumber.one,
  }) async {
    hivemind.answer = (question) =>
        question.team == question.position.mover(board).team
        ? searched(lines)
        : firstMoves(question);
    engine
      ..open()
      ..toggle();
    await tester.pumpAndSettle();
  }

  test('why a row waits, in a sentence about the player on move', () {
    expect(
      sitHint(Seat.a),
      'Hivemind 3 would have A wait here rather than move.',
    );
    expect(
      sitHint(Seat.d),
      'Hivemind 3 would have D wait here rather than move.',
    );
  });

  testWidgets('a row that moves does not say sit', (tester) async {
    build();
    await pump(tester);
    await engineSays(tester, [
      jointLine(1, const [(one: 'e2e4', two: null), (one: 'e7e5', two: null)]),
    ]);
    expect(find.text('1. e4'), findsOneWidget);
    expect(find.text('sit'), findsNothing);
  });

  testWidgets('a row where the team would wait on its board says so first', (
    tester,
  ) async {
    build();
    // A on move on board 1, B on board 2: A + B may wait on board 1.
    lab
      ..showBoards(LabBoards.two)
      ..loadDualFen(
        'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1|'
        'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR[] b KQkq - 0 1',
      );
    await pump(tester);
    await engineSays(tester, [
      jointLine(1, const [(one: null, two: 'e7e5')]),
      jointLine(2, const [(one: 'e2e4', two: 'e7e5')], cp: -230),
    ]);
    final board2 = tester.getRect(find.byType(BoardLineRows).at(1));
    final said = tester.getRect(find.byTooltip(sitHint(Seat.a)));
    expect(said.right, lessThan(board2.left), reason: 'under board 1');
    expect(find.text('sit'), findsOneWidget);
    // The wait comes first, the move it was weighed against after it.
    final row = tester.getRect(find.text('sit'));
    expect(row.top, lessThan(tester.getRect(find.text('1. e4').first).top));
    // Board 2 has the one move both lines play there, once.
    expect(find.text('1... e5'), findsOneWidget);
  });

  testWidgets('a score is A + B’s in pawns, and a line without one '
      'reads a dash', (tester) async {
    build();
    await pump(tester);
    await engineSays(tester, [
      // cp 200 for A + B, as Hivemind maps its value, is a 77% chance,
      // which Lichess gives 3.26 pawns.
      jointLine(1, const [(one: 'e2e4', two: null)], cp: 200),
      (
        rank: 2,
        depth: 12,
        nodes: 200,
        cp: null,
        mate: null,
        pv: const [(one: 'd2d4', two: null)],
      ),
    ]);
    expect(find.text('+3.26'), findsAtLeastNWidgets(1));
    expect(
      find.textContaining('+2.00'),
      findsNothing,
      reason: 'its own centipawns are not pawns',
    );
    final dash = tester.widget<Text>(find.text('—'));
    expect(dash.style?.color, isNotNull, reason: 'muted');
    expect(find.text('1. d4'), findsOneWidget);
    expect(find.byTooltip(rowScoreHint), findsAtLeastNWidgets(2));
  });

  testWidgets('a floated board goes when the table changes under it', (
    tester,
  ) async {
    build();
    await pump(tester);
    await engineSays(tester, [
      jointLine(1, const [(one: 'e2e4', two: null), (one: 'e7e5', two: null)]),
    ]);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(find.text('e5')));
    await tester.pump(previewDelay * 2);
    expect(find.byType(BughousePreviewBoard), findsOneWidget);
    lab.play(BoardNumber.one, 'd2d4');
    // The frame the new rows are built in takes the board down; the next
    // one draws it gone.
    await tester.pump();
    await tester.pump();
    expect(find.byType(BughousePreviewBoard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
