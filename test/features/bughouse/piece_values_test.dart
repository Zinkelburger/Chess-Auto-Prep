// What one more piece in hand is worth, under the Bughouse engine lines:
// every state a cell can be in, what it says on hover, and where the table
// stands with one board and with two.
import 'dart:io';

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
import 'package:chessground/chessground.dart' show PieceWidget;
import 'package:dartchess/dartchess.dart' show Role, Side;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_bughouse.dart';

void main() {
  group('the table alone', () {
    Future<void> pumpTable(
      WidgetTester tester, {
      PieceValues? values,
      bool awaiting = false,
      double width = 300,
      Side? mated,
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
                  mated: mated,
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

    testWidgets('pawns with a sign and one decimal, whole from ten up, Mate, '
        'and a dash for a piece not measured', (tester) async {
      await pumpTable(tester, values: measured);
      expect(find.text('One more piece in hand'), findsOneWidget);
      for (final text in ['+1.6', '+1.0', '+13', '-0.9', '+9.5', '+3.7']) {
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
      expect(find.text('+13'), findsOneWidget);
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
        // The decimal the cell leaves out from ten pawns up.
        'White stands 13.2 pawns better on board 2 with one more rook in '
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

    testWidgets('a checkmated side to move: an en dash in every cell, '
        'whatever the engine sent, and why under the title', (tester) async {
      // What the partner board's search prints for a mated board: zeros.
      final zeros = PieceValues(
        board: BoardNumber.two,
        onBoard: false,
        depth: 3,
        gains: {
          for (final side in Side.values)
            for (final role in handRoles) (side, role): const PieceGain(0),
        },
      );
      for (final (values, awaiting) in [
        (zeros, false),
        (null, true),
        (null, false),
      ]) {
        await pumpTable(
          tester,
          values: values,
          awaiting: awaiting,
          mated: Side.black,
        );
        expect(find.text('–'), findsNWidgets(10));
        expect(find.text('0.0'), findsNothing);
        expect(find.text('…'), findsNothing);
        expect(
          find.text('Black is checkmated, so there is no move to value.'),
          findsOneWidget,
        );
        expect(find.byType(Tooltip), findsNothing);
        // Under the title, over the pieces.
        final title = tester.getRect(find.text('One more piece in hand'));
        final note = tester.getRect(find.textContaining('checkmated'));
        expect(note.top, greaterThanOrEqualTo(title.bottom));
        expect(
          note.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(PieceWidget).first).top),
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('a value measured as exactly nothing on a board in play stays '
        '0.0', (tester) async {
      final nothing = PieceValues(
        board: BoardNumber.two,
        onBoard: true,
        depth: 12,
        gains: {
          for (final side in Side.values)
            for (final role in handRoles) (side, role): const PieceGain(0),
        },
      );
      await pumpTable(tester, values: nothing);
      expect(find.text('0.0'), findsNWidgets(10));
      expect(find.text('–'), findsNothing);
      expect(find.textContaining('checkmated'), findsNothing);
      expect(
        tester.getSize(find.byType(PieceValuesTable)).height,
        labValuesHeight,
      );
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
      expect(pawnsText(0), '0.0');
      expect(pawnsText(994), '+9.9');
      expect(pawnsText(995), '+10');
      expect(pawnsText(1049), '+10');
      expect(pawnsText(1318), '+13');
      expect(pawnsText(-1550), '-16');
      expect(pawnsText(4000), '+40');
      expect(pawnsText(-9990), '-100');
      expect(
        matedNote(Side.white),
        'White is checkmated, so there is no '
        'move to value.',
      );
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

    testWidgets('two boards, the side to move on board 2 checkmated: its '
        'table empty and saying why though board 1\'s search printed zeros '
        'for it; board 1\'s values as before', (tester) async {
      await pump(tester);
      lab
        ..showBoards(LabBoards.two)
        ..playMoves([
          (BoardNumber.two, 'f2f3'),
          (BoardNumber.two, 'e7e5'),
          (BoardNumber.two, 'g2g4'),
          (BoardNumber.two, 'd8h4'),
        ]);
      expect(lab.position.two.isCheckmate, isTrue);
      // As HypeBeast does: every probe of the mated board ends at the mate,
      // so each piece's gain is the cap less the cap.
      hypebeast.answer = (question) => switch (firstMoves(question)) {
        HypeBeastSearched(:final decision, :final report) => HypeBeastSearched(
          decision: decision,
          report: SeatReport(
            lines: report.lines,
            coordination: report.coordination,
            nodes: report.nodes,
            values: PieceValues(
              board: question.board.other,
              onBoard: false,
              depth: 3,
              gains: {
                for (final side in Side.values)
                  for (final role in handRoles)
                    (side, role): const PieceGain(0),
              },
            ),
          ),
        ),
        final other => other,
      };
      engine
        ..open()
        ..toggle();
      await tester.pumpAndSettle();
      // Only board 1 was searched and only board 1 measured.
      expect(hypebeast.asked.map((q) => q.board), [BoardNumber.one]);
      expect(hypebeast.measured.map((q) => q.board), [BoardNumber.one]);
      expect(
        engine.valuesOn(BoardNumber.two).values?.gain(Side.white, Role.pawn),
        const PieceGain(0),
      );
      final tables = find.byType(PieceValuesTable);
      final second = tables.at(1);
      expect(
        find.descendant(of: second, matching: find.text('–')),
        findsNWidgets(10),
      );
      expect(
        find.descendant(of: second, matching: find.text('0.0')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: second,
          matching: find.text(
            'White is checkmated, so there is no move to value.',
          ),
        ),
        findsOneWidget,
      );
      final first = tables.at(0);
      expect(
        find.descendant(of: first, matching: find.text('–')),
        findsNothing,
      );
      expect(
        find.descendant(of: first, matching: find.text('Mate')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  // Last in the file: the faces loaded here stay loaded for what follows.
  group('in the app\'s own faces', () {
    setUpAll(() async {
      // The table's values in Source Code Pro and its words in Inter, as
      // the app draws them, rather than the test font's square glyphs.
      for (final (family, files) in [
        (
          'SourceCodePro',
          ['SourceCodePro-Regular.ttf', 'SourceCodePro-Semibold.ttf'],
        ),
        ('Inter', ['Inter-Regular.ttf', 'Inter-SemiBold.ttf']),
      ]) {
        final loader = FontLoader(family);
        for (final file in files) {
          final bytes = File('assets/fonts/$file').readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
      }
    });

    Future<void> pumpNarrow(
      WidgetTester tester,
      PieceValues? values, {
      Side? mated,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              // Two boards in the narrowest panel: half of 440 less
              // the gap between the halves.
              width: (labPanelMinWidth - Space.l) / 2,
              child: PieceValuesTable(
                board: BoardNumber.one,
                values: values,
                awaiting: false,
                mated: mated,
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('two boards at their narrowest: every value from -99.9 to '
        '+99.9 and Mate keeps a gap to its neighbours, at full size', (
      tester,
    ) async {
      // Each row the widest values a cell can hold beside each other.
      const rows = [
        [1004, 1318, -1549, 3999, -3999],
        [9990, -9994, 999, -999, null],
        [-95, 3, 1049, -5, 9949],
      ];
      for (final row in rows) {
        await pumpNarrow(
          tester,
          PieceValues(
            board: BoardNumber.one,
            onBoard: true,
            depth: 9,
            gains: {
              for (final (i, role) in handRoles.indexed) ...{
                (Side.white, role): row[i] == null
                    ? const PieceGain.mate()
                    : PieceGain(row[i]!),
                (Side.black, role): PieceGain(30 * (i + 1)),
              },
            },
          ),
        );
        final texts = [
          for (final cp in row) cp == null ? 'Mate' : pawnsText(cp),
        ];
        // An ordinary value's height: a value drawn smaller was shrunk.
        final full = tester.getSize(find.text('+0.3')).height;
        Rect at(int i) => tester.getRect(find.text(texts[i]).first);
        for (var i = 0; i < texts.length; i++) {
          expect(at(i).height, moreOrLessEquals(full), reason: texts[i]);
          if (i == 0) continue;
          expect(
            at(i).left - at(i - 1).right,
            greaterThanOrEqualTo(Space.xs),
            reason: '${texts[i - 1]} beside ${texts[i]}',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('two boards at their narrowest, the side to move checkmated: '
        'the line under the title whole, nothing cut', (tester) async {
      await pumpNarrow(tester, null, mated: Side.black);
      final note = find.text(
        'Black is checkmated, so there is no move to value.',
      );
      expect(note, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(note).didExceedMaxLines,
        isFalse,
      );
      expect(find.text('–'), findsNWidgets(10));
      expect(tester.takeException(), isNull);
    });
  });
}
