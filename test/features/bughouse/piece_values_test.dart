// What one more piece in hand is worth, under the Bughouse engine lines:
// every state a cell can be in, what it says on hover, and where the table
// stands with one board and with two.
import 'package:chess_auto_prep/chess/bughouse/hypebeast.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/engines/hypebeast_engine.dart';
import 'package:chess_auto_prep/features/bughouse/board_moves.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_screen.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';
import 'package:chess_auto_prep/features/bughouse/lab_lines.dart';
import 'package:chess_auto_prep/features/bughouse/piece_values.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:dartchess/dartchess.dart' show Role, Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_bughouse.dart';

void main() {
  group('the table alone', () {
    Future<void> pumpTable(
      WidgetTester tester, {
      PieceValues? values,
      bool awaiting = false,
      double width = 300,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: PieceValuesTable(
                  board: BoardNumber.two,
                  values: values,
                  awaiting: awaiting,
                ),
              ),
            ),
          ),
        ),
      );
    }

    const measured = PieceValues(
      board: BoardNumber.two,
      onBoard: true,
      depth: 12,
      gains: {
        (Side.white, Role.pawn): PieceGain(4),
        (Side.white, Role.knight): PieceGain(163),
        (Side.white, Role.bishop): PieceGain(100),
        (Side.white, Role.rook): PieceGain(1318),
        (Side.white, Role.queen): PieceGain(-89),
        (Side.black, Role.pawn): PieceGain(-3),
        (Side.black, Role.knight): PieceGain(948),
        (Side.black, Role.bishop): PieceGain(368),
        (Side.black, Role.queen): PieceGain.mate(),
      },
    );

    testWidgets('pawns with a sign and one decimal, Mate, and a dash for a '
        'piece not measured', (tester) async {
      await pumpTable(tester, values: measured);
      expect(find.text('One more piece in hand'), findsOneWidget);
      for (final text in ['+1.6', '+1.0', '+13.2', '-0.9', '+9.5', '+3.7']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      // A gain that rounds to nothing is 0.0 either way.
      expect(find.text('0.0'), findsNWidgets(2));
      expect(find.text('Mate'), findsOneWidget);
      expect(find.text('—'), findsOneWidget, reason: 'Black\'s rook');
      expect(find.text('White'), findsOneWidget);
      expect(find.text('Black'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('too narrow for the colours\' names, the rows name them by '
        'their dots', (tester) async {
      // Two boards in the narrowest panel: half of 440 less the gap.
      await pumpTable(tester, values: measured, width: 212);
      expect(find.text('White'), findsNothing);
      expect(find.bySemanticsLabel('White'), findsOneWidget);
      expect(find.bySemanticsLabel('Black'), findsOneWidget);
      expect(find.text('+13.2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('each cell says it in words on hover', (tester) async {
      await pumpTable(tester, values: measured);
      for (final hint in [
        'White stands 1.6 pawns better on board 2 with one more knight in '
            'hand. Measured to depth 12.',
        'White stands 1.0 pawn better on board 2 with one more bishop in '
            'hand. Measured to depth 12.',
        'White stands 0.9 pawns worse on board 2 with one more queen in '
            'hand. Measured to depth 12.',
        'White stands no better on board 2 with one more pawn in hand. '
            'Measured to depth 12.',
        'Black can mate on board 2 with one more queen in hand. Measured to '
            'depth 12.',
        'HypeBeast gave no value for one more rook for Black.',
      ]) {
        expect(find.byTooltip(hint), findsOneWidget, reason: hint);
      }
    });

    testWidgets('awaited: an ellipsis in every cell, without a hint', (
      tester,
    ) async {
      await pumpTable(tester, awaiting: true);
      expect(find.text('…'), findsNWidgets(10));
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('none coming: a dash in every cell', (tester) async {
      await pumpTable(tester);
      expect(find.text('—'), findsNWidgets(10));
      expect(find.text('…'), findsNothing);
    });

    testWidgets('as tall awaited as filled', (tester) async {
      await pumpTable(tester, awaiting: true);
      final awaited = tester.getSize(find.byType(PieceValuesTable));
      await pumpTable(tester, values: measured);
      expect(tester.getSize(find.byType(PieceValuesTable)), awaited);
      expect(awaited.height, labValuesHeight);
    });

    test('words for numbers', () {
      expect(pawnsText(163), '+1.6');
      expect(pawnsText(-89), '-0.9');
      expect(pawnsText(4), '0.0');
      expect(pawnsText(-4), '0.0');
      expect(pawnsText(-5), '-0.1');
      expect(pawnsText(4000), '+40.0');
      expect(
        valueHint(Side.black, Role.pawn, BoardNumber.one, null, null),
        'HypeBeast gave no value for one more pawn for Black.',
      );
    });
  });

  group('in the mode', () {
    late BughouseLab lab;
    late ScriptedHypeBeast hypebeast;
    late LabEngine engine;

    Future<void> pump(WidgetTester tester) async {
      lab = BughouseLab();
      hypebeast = ScriptedHypeBeast();
      engine = LabEngine(
        lab: lab,
        cores: 4,
        startEngine: () async => HypeBeastStarted(hypebeast),
      );
      addTearDown(() {
        engine.dispose();
        lab.dispose();
      });
      await tester.binding.setSurfaceSize(const Size(1500, 900));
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

    testWidgets('one board: under the lines while the engine is on, at its '
        'full height before the values come; off, not there', (tester) async {
      await pump(tester);
      expect(find.byType(PieceValuesTable), findsNothing);
      hypebeast.hold = true;
      engine
        ..open()
        ..toggle();
      await tester.pumpAndSettle();
      expect(find.byType(PieceValuesTable), findsOneWidget);
      expect(find.text('…'), findsNWidgets(10));
      final waiting = tester.getRect(find.byType(PieceValuesTable));
      final lines = tester.getRect(find.byType(BoardLineRows));
      expect(waiting.top, greaterThanOrEqualTo(lines.bottom));
      final moves = tester.getRect(find.byType(BoardMoves));
      hypebeast.release();
      await tester.pumpAndSettle();
      expect(find.text('…'), findsNothing);
      expect(find.text('Mate'), findsOneWidget);
      // Nothing moved when the values came.
      expect(tester.getRect(find.byType(PieceValuesTable)), waiting);
      expect(tester.getRect(find.byType(BoardMoves)), moves);
      engine.toggle();
      await tester.pumpAndSettle();
      expect(find.byType(PieceValuesTable), findsNothing);
    });

    testWidgets('two boards: one table under each board\'s name in the '
        'panel, each its own board\'s', (tester) async {
      await pump(tester);
      lab.showBoards(LabBoards.two);
      engine
        ..open()
        ..toggle();
      await tester.pumpAndSettle();
      final tables = find.byType(PieceValuesTable);
      expect(tables, findsNWidgets(2));
      final first = tester.widget<PieceValuesTable>(tables.at(0));
      final second = tester.widget<PieceValuesTable>(tables.at(1));
      expect((first.board, second.board), (BoardNumber.one, BoardNumber.two));
      expect(first.values?.board, BoardNumber.one);
      expect(second.values?.board, BoardNumber.two);
      final left = tester.getRect(tables.at(0));
      final right = tester.getRect(tables.at(1));
      expect(left.right, lessThanOrEqualTo(right.left));
      expect(left.top, right.top);
      // Under the panel's "Board 1", not under the board itself.
      final names = find.text('Board 1');
      final panelName = tester.getRect(names.last).center;
      expect(left.top, greaterThan(panelName.dy));
      expect((left.left - tester.getRect(names.last).left).abs(), lessThan(1));
      expect(tester.takeException(), isNull);
    });
  });
}
