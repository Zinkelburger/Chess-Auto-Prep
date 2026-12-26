import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/features/bughouse/board_moves.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_screen.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';
import 'package:chess_auto_prep/features/bughouse/lab_lines.dart';
import 'package:chess_auto_prep/features/bughouse/lab_panel.dart';
import 'package:chess_auto_prep/features/bughouse/pocket.dart';
import 'package:chess_auto_prep/ui/board_marks.dart';
import 'package:chess_auto_prep/ui/bughouse_sizes.dart';
import 'package:chess_auto_prep/ui/game_stepper.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Role, Side, Square;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_fonts.dart';
import '../../support/scripted_bughouse.dart';

/// The Bughouse screen over a scripted engine: promotion, the engine lines'
/// move tokens with their floating boards, and the right-button menus.
void main() {
  late BughouseLab lab;
  late ScriptedHivemind hivemind;
  late LabEngine engine;

  // Made inside each test, in its fake time: a future made outside it
  // would complete where the test's pumps never reach.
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

  /// [board]'s search answers with [pv]; the other board as the script
  /// does.
  Future<void> engineSays(
    WidgetTester tester,
    List<String> pv, {
    BoardNumber board = BoardNumber.one,
  }) async {
    hivemind.answer = (question) =>
        question.team == question.position.mover(board).team
        ? searched([
            jointLine(1, [
              for (final move in pv)
                board == BoardNumber.one
                    ? (one: move, two: null)
                    : (one: null, two: move),
            ], nodes: 800),
          ])
        : firstMoves(question);
    engine
      ..open()
      ..toggle();
    await tester.pumpAndSettle();
  }

  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    return mouse;
  }

  List<String> copies(WidgetTester tester) {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return copied;
  }

  Future<void> rightClick(WidgetTester tester, Finder finder) async {
    await tester.tap(finder, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  group('a game from a BPGN', () {
    const file =
        '[Event "Club night"]\n[Round "1"]\n'
        '[WhiteA "ann"][WhiteAElo "2100"]\n[BlackA "cat"]\n'
        '[WhiteB "dan"]\n[BlackB "bob"]\n'
        '[TimeControl "180+0"]\n[Result "1-0"]\n\n'
        '1A. e4 {179.0} 1a. d5 {9.4} 1B. d4 {177.0} 1-0\n\n'
        '[Event "Club night"]\n[Round "2"]\n'
        '[WhiteA "eve"]\n[BlackA "cat"]\n'
        '[WhiteB "dan"]\n[BlackB "bob"]\n'
        '[Result "0-1"]\n\n'
        '1A. d4 1B. e4 0-1\n';

    testWidgets('names each seat and shows its clock as the boards stand', (
      tester,
    ) async {
      build();
      await pump(tester);
      expect(find.text('3:00'), findsNothing);
      lab.pasteMoves(file, file: 'night.bpgn');
      await tester.pumpAndSettle();
      for (final name in ['ann 2100', 'cat', 'dan', 'bob']) {
        expect(find.text(name, findRichText: true), findsOneWidget);
      }
      expect(find.text('3:00'), findsNWidgets(4));
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(find.text('2:59'), findsOneWidget);
      expect(find.text('0:09.4'), findsOneWidget);
      expect(find.text('2:57'), findsOneWidget);
      expect(find.text('3:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a move names its player on hover only when the file names '
        'one', (tester) async {
      build();
      lab.play(BoardNumber.one, 'e2e4');
      await pump(tester);
      // Nothing to say: no seat letter as a tooltip.
      expect(find.byTooltip('Player A'), findsNothing);
      lab.pasteMoves(file, file: 'night.bpgn');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(BoardMoves),
          matching: find.byTooltip('ann'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Player A'), findsNothing);
    });

    testWidgets('at the smallest boards a seat keeps its hand\'s height and '
        'its whole clock', (tester) async {
      build();
      await pump(tester);
      lab.pasteMoves(
        file.replaceAll('"ann"', '"a-very-long-engine-name-v4"'),
        file: 'night.bpgn',
      );
      await tester.binding.setSurfaceSize(const Size(900, 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      final board = tester.getRect(find.byType(Chessboard).first);
      expect(board.width, labBoardMin);
      final square = board.width / 8;
      for (final clock in ['2:59', '0:09.4', '2:57', '3:00']) {
        final shown = tester.getRect(find.text(clock));
        expect(shown.height, lessThanOrEqualTo(square), reason: clock);
        expect(shown.width, greaterThan(0), reason: clock);
      }
      // Each hand's row is a square tall, so the column fits as sized.
      for (final well in tester.widgetList<PocketWell>(
        find.byType(PocketWell),
      )) {
        final row = find.ancestor(
          of: find.byWidget(well),
          matching: find.byType(Row),
        );
        expect(tester.getSize(row.first).height, square);
      }
      // A clock is never past its board's edge.
      for (final clock in tester.widgetList<Text>(
        find.textContaining(RegExp(r'^\d+:\d\d')),
      )) {
        final shown = tester.getRect(find.byWidget(clock));
        final boards = tester.getRect(
          find.byType(Chessboard).at(shown.left < board.right ? 0 : 1),
        );
        expect(shown.right, lessThanOrEqualTo(boards.right + 0.5));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('says which game it is and steps through the file', (
      tester,
    ) async {
      // Whether the count fits in whole depends on the app's own letters.
      await tester.runAsync(loadAppFonts);
      build();
      await pump(tester);
      expect(find.byType(GameStepper), findsNothing);
      lab.pasteMoves(file, file: 'night.bpgn');
      await tester.pumpAndSettle();
      expect(find.text('A + B won · Club night · Round 1'), findsOneWidget);
      expect(find.text('of 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Next game (↓)'));
      await tester.pumpAndSettle();
      expect(lab.gameAt, 1);
      expect(find.text('C + D won · Club night · Round 2'), findsOneWidget);
      expect(find.text('eve', findRichText: true), findsOneWidget);
      // The second game notes no clocks, so none are shown.
      expect(find.text('3:00'), findsNothing);
      await tester.enterText(find.byType(TextField), '1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(lab.gameAt, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one game has its heading and no counter', (tester) async {
      build();
      await pump(tester);
      lab.pasteMoves(file.split('\n\n[Event').first, file: 'one.bpgn');
      await tester.pumpAndSettle();
      expect(find.text('A + B won · Club night · Round 1'), findsOneWidget);
      expect(find.byType(GameStepper), findsNothing);
    });

    testWidgets('fits on the smallest boards', (tester) async {
      build();
      await tester.binding.setSurfaceSize(const Size(900, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: BughouseScreen(lab: lab, engine: engine),
          ),
        ),
      );
      lab.pasteMoves(
        file.replaceFirst('"ann"', '"a-very-long-handle-indeed"'),
        file: 'night.bpgn',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('3:00'), findsNWidgets(4));
    });
  });

  group('promotion', () {
    const promoting = 'k7/4P3/8/8/8/8/8/K7[] w - - 0 1';

    testWidgets('a pawn on the last rank waits for the piece it becomes', (
      tester,
    ) async {
      build();
      lab.loadDualFen(promoting);
      await pump(tester);
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.e7));
      await tester.pump();
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.e8));
      await tester.pump();
      expect(lab.line.moves, isEmpty);
      expect(pending(tester, BoardNumber.one), isNotNull);
      // Down the file from the last rank: queen, knight, rook, bishop.
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.e7));
      await tester.pumpAndSettle();
      expect(lab.line.moves.single.san, 'e8=N');
      expect(lab.position.one.board.pieceAt(Square.e8)?.role, Role.knight);
    });

    testWidgets('a promotion put away plays nothing', (tester) async {
      build();
      lab.loadDualFen(promoting);
      await pump(tester);
      final before = lab.position.dualFen;
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.e7));
      await tester.pump();
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.e8));
      await tester.pump();
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.a4));
      await tester.pumpAndSettle();
      expect(pending(tester, BoardNumber.one), isNull);
      expect(lab.line.moves, isEmpty);
      expect(lab.position.dualFen, before);
    });

    testWidgets('board 2 promotes through the same chooser', (tester) async {
      build();
      lab
        ..showBoards(LabBoards.two)
        ..loadDualFen(
          'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[] w KQkq - 0 1|'
          'k7/8/8/8/8/8/4p3/K7[] b - - 0 1',
        );
      await pump(tester);
      await tester.tapAt(squareCenter(tester, BoardNumber.two, Square.e2));
      await tester.pump();
      await tester.tapAt(squareCenter(tester, BoardNumber.two, Square.e1));
      await tester.pump();
      expect(pending(tester, BoardNumber.two), isNotNull);
      // Black is below on board 2: up the file, queen, knight, rook.
      await tester.tapAt(squareCenter(tester, BoardNumber.two, Square.e3));
      await tester.pumpAndSettle();
      expect(lab.line.of(BoardNumber.two).single.san, 'e1=R+');
    });
  });

  group('hands', () {
    const knights =
        'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[N] w KQkq - 0 1|'
        'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR[N] w KQkq - 0 1';

    Future<void> dragKnight(WidgetTester tester, BoardNumber onto) async {
      final knight = find.byKey(
        ValueKey((
          'reserve',
          Seat.of(BoardNumber.one, Side.white),
          Role.knight,
        )),
      );
      final from = tester.getCenter(knight);
      final to = squareCenter(tester, onto, Square.e4);
      final drag = await tester.startGesture(from);
      await drag.moveTo(from + const Offset(0, -20));
      await tester.pump();
      await drag.moveTo(to);
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
    }

    testWidgets('a piece dragged from board 1\'s hand onto board 2 is not '
        'dropped from board 2\'s hand', (tester) async {
      build();
      lab
        ..showBoards(LabBoards.two)
        ..loadDualFen(knights);
      await pump(tester);
      await dragKnight(tester, BoardNumber.two);
      expect(lab.line.of(BoardNumber.two), isEmpty);
      expect(lab.line.of(BoardNumber.one), isEmpty);
      expect(
        lab.position
            .board(BoardNumber.two)
            .pockets!
            .of(Side.white, Role.knight),
        1,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a piece dragged onto its own board is dropped', (
      tester,
    ) async {
      build();
      lab
        ..showBoards(LabBoards.two)
        ..loadDualFen(knights);
      await pump(tester);
      await dragKnight(tester, BoardNumber.one);
      expect(lab.line.of(BoardNumber.one).single.san, 'N@e4');
      expect(lab.line.of(BoardNumber.two), isEmpty);
    });
  });

  group('engine lines', () {
    testWidgets('one board: each move floats board 1 with its hands and '
        'plays the line up to it; the row never changes size', (tester) async {
      build();
      await pump(tester);
      await engineSays(tester, const ['e2e4', 'e7e5', 'g1f3']);
      expect(find.text('1. e4'), findsOneWidget);
      // One board's moves are one game: nothing parts them.
      expect(find.text(' · '), findsNothing);
      final rows = tester.getSize(find.byType(BoardLineRows));
      final pointer = await mouse(tester);
      await pointer.moveTo(tester.getCenter(find.text('e5')));
      await tester.pump(previewDelay * 2);
      final preview = tester.widget<BughousePreviewBoard>(
        find.byType(BughousePreviewBoard),
      );
      expect(preview.lastMove, 'e7e5');
      expect(preview.position.turn, Side.white);
      expect(find.byType(StaticChessboard), findsOneWidget);
      expect(tester.getSize(find.byType(BoardLineRows)), rows);
      // The row still draws its first move on the board.
      expect(lab.preview.value, {BoardNumber.one: 'e2e4'});
      await tester.tap(find.text('e5'));
      await tester.pumpAndSettle();
      expect(lab.line.moves.map((m) => m.san), ['e4', 'e5']);
      expect(find.byType(BughousePreviewBoard), findsNothing);
    });

    testWidgets('the engine reporting does not rebuild the move lists', (
      tester,
    ) async {
      build();
      lab.showBoards(LabBoards.two);
      await pump(tester);
      final before = [
        for (final e in find.byType(BoardMoves).evaluate()) e.widget,
      ];
      expect(before, hasLength(2));
      await engineSays(tester, const ['e2e4', 'e7e5']);
      expect(engine.on, isTrue);
      final after = [
        for (final e in find.byType(BoardMoves).evaluate()) e.widget,
      ];
      for (final (i, widget) in after.indexed) {
        expect(identical(widget, before[i]), isTrue);
      }
    });

    testWidgets('two boards: each board\'s lines are under it; a move '
        'floats its board and plays its board up to it', (tester) async {
      build();
      lab.showBoards(LabBoards.two);
      await pump(tester);
      // D's d4 on board 2, then B's d5.
      await engineSays(tester, board: BoardNumber.two, const ['d2d4', 'd7d5']);
      final board2 = tester.getRect(find.byType(Chessboard).at(1));
      final d4 = find.text('1. d4');
      expect(tester.getTopLeft(d4).dx, greaterThanOrEqualTo(board2.left));
      expect(tester.getTopLeft(d4).dy, greaterThan(board2.bottom));
      // Board 1's rows are its own: the script's first moves there.
      expect(find.text('1. Na3'), findsOneWidget);
      final pointer = await mouse(tester);
      await pointer.moveTo(tester.getCenter(find.text('d5')));
      await tester.pump(previewDelay * 2);
      final preview = tester.widget<BughousePreviewBoard>(
        find.byType(BughousePreviewBoard),
      );
      expect(preview.lastMove, 'd7d5');
      expect(preview.position.board.pieceAt(Square.d4)?.role, Role.pawn);
      // Board 2 has Black, B, below.
      expect(preview.orientation, Side.black);
      await tester.tap(find.text('d5'));
      await tester.pumpAndSettle();
      expect(lab.line.moves.map((m) => m.san), ['d4', 'd5']);
      expect(lab.line.of(BoardNumber.one), isEmpty);
    });

    testWidgets('two boards: both move lists are in the panel, board 1\'s '
        'first; a move there steps its board', (tester) async {
      build();
      lab
        ..showBoards(LabBoards.two)
        ..play(BoardNumber.one, 'e2e4')
        ..play(BoardNumber.two, 'd2d4');
      await pump(tester);
      final board2 = tester.getRect(find.byType(Chessboard).at(1));
      final lists = find.byType(BoardMoves);
      expect(lists, findsNWidgets(2));
      final one = tester.getRect(lists.at(0));
      final two = tester.getRect(lists.at(1));
      expect(one.left, greaterThan(board2.right));
      expect(two.left, greaterThan(one.right));
      expect(two.top, one.top);
      // Without the lists under them the boards are larger than they were.
      expect(board2.width, greaterThan(300));
      await tester.tap(find.byTooltip('First move, board 2'));
      await tester.pumpAndSettle();
      expect(lab.line.upto(BoardNumber.two), 0);
      expect(lab.line.upto(BoardNumber.one), 1);
    });

    testWidgets('the engine\'s choice is an arrow on its board, and Play '
        'best move plays it there', (tester) async {
      build();
      lab.showBoards(LabBoards.two);
      await pump(tester);
      await engineSays(tester, board: BoardNumber.two, const ['g1f3']);
      final arrows = tester.widgetList<BoardArrows>(find.byType(BoardArrows));
      expect(arrows.last.engine.first.to, Square.f3);
      expect(arrows.last.engine.first.colour, engineBestArrow);
      lab.focusOn(BoardNumber.two);
      engine.playBest(lab.focus);
      await tester.pumpAndSettle();
      expect(lab.line.of(BoardNumber.two).single.san, 'Nf3');
    });

    testWidgets('the boards are as large as the page allows, and the panel '
        'reaches its edge', (tester) async {
      build();
      await pump(tester);
      final one = tester.getRect(find.byType(Chessboard));
      // Two hands of a square each, and the page's margins, are the rest.
      expect(one.height * 10 / 8, greaterThan(800 * 0.85));
      expect(tester.getRect(find.byType(LabPanel)).right, closeTo(1400, 24));
    });

    testWidgets('an empty hand is darker than the page\'s text, a held piece '
        'has its count', (tester) async {
      build();
      await pump(tester);
      final wells = tester.widgetList<Container>(
        find.descendant(
          of: find.byType(PocketWell),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is BoxDecoration,
          ),
        ),
      );
      for (final well in wells) {
        final colour = (well.decoration! as BoxDecoration).color;
        if (colour == null) continue;
        expect(colour.computeLuminance(), lessThan(0.05));
      }
    });

    testWidgets('the wheel over a board steps it', (tester) async {
      build();
      lab
        ..play(BoardNumber.one, 'e2e4')
        ..play(BoardNumber.one, 'e7e5');
      await pump(tester);
      final centre = tester.getCenter(find.byType(Chessboard));
      Future<void> wheel(double dy) => tester.sendEventToBinding(
        PointerScrollEvent(position: centre, scrollDelta: Offset(0, dy)),
      );
      await wheel(-40);
      await tester.pumpAndSettle();
      expect(lab.line.upto(BoardNumber.one), 1);
      await wheel(40);
      await tester.pumpAndSettle();
      expect(lab.line.upto(BoardNumber.one), 2);
    });

    testWidgets('a right-drag draws an arrow; a left click takes it away', (
      tester,
    ) async {
      build();
      await pump(tester);
      final drag = await tester.startGesture(
        squareCenter(tester, BoardNumber.one, Square.e2),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await drag.moveTo(squareCenter(tester, BoardNumber.one, Square.e4));
      await drag.up();
      await tester.pumpAndSettle();
      BoardArrows arrows() =>
          tester.widget<BoardArrows>(find.byType(BoardArrows));
      expect(arrows().arrows.single.to, Square.e4);
      await tester.tapAt(squareCenter(tester, BoardNumber.one, Square.a6));
      await tester.pumpAndSettle();
      expect(arrows().arrows, isEmpty);
      expect(lab.line.moves, isEmpty);
    });

    testWidgets('the right button copies an engine line as PGN', (
      tester,
    ) async {
      build();
      final copied = copies(tester);
      await pump(tester);
      await engineSays(tester, const ['e2e4', 'e7e5']);
      await rightClick(tester, find.text('1. e4'));
      await tester.tap(find.text('Copy line PGN'));
      await tester.pumpAndSettle();
      expect(copied, ['[Variant "Crazyhouse"]\n\n1. e4 e5 *']);
    });
  });

  group('move list', () {
    testWidgets('the right button copies the line and the FEN, and deletes', (
      tester,
    ) async {
      build();
      final copied = copies(tester);
      lab
        ..play(BoardNumber.one, 'e2e4')
        ..play(BoardNumber.one, 'e7e5')
        ..play(BoardNumber.one, 'g1f3');
      await pump(tester);
      await rightClick(tester, find.text('e5'));
      expect(find.text('Copy dual FEN'), findsNothing);
      await tester.tap(find.text('Copy line PGN'));
      await tester.pumpAndSettle();
      await rightClick(tester, find.text('e5'));
      await tester.tap(find.text('Copy FEN'));
      await tester.pumpAndSettle();
      expect(copied, [
        '[Variant "Crazyhouse"]\n\n1. e4 e5 *',
        'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR/ w KQkq - 0 2',
      ]);
      await rightClick(tester, find.text('e5'));
      await tester.tap(find.text('Delete from here'));
      await tester.pumpAndSettle();
      expect(lab.line.moves.map((m) => m.san), ['e4']);
    });

    testWidgets('two boards: the dual FEN after a move, and BPGN', (
      tester,
    ) async {
      build();
      final copied = copies(tester);
      lab
        ..showBoards(LabBoards.two)
        ..play(BoardNumber.one, 'e2e4')
        ..play(BoardNumber.two, 'd2d4');
      await pump(tester);
      await rightClick(tester, find.text('1. d4'));
      await tester.tap(find.text('Copy line PGN'));
      await tester.pumpAndSettle();
      await rightClick(tester, find.text('1. d4'));
      await tester.tap(find.text('Copy dual FEN'));
      await tester.pumpAndSettle();
      expect(copied, [
        '1A. e4 1B. d4',
        'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR/ b KQkq - 0 1|'
            'rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR/ b KQkq - 0 1',
      ]);
    });

    testWidgets('a different move is a variation under the move it '
        'replaces, and can be made the main line', (tester) async {
      build();
      lab
        ..play(BoardNumber.one, 'e2e4')
        ..play(BoardNumber.one, 'e7e5')
        ..step(-1)
        ..play(BoardNumber.one, 'c7c5')
        ..play(BoardNumber.one, 'g1f3');
      await pump(tester);
      final e4 = tester.getRect(find.text('1. e4'));
      final e5 = tester.getRect(find.text('e5'));
      final c5 = tester.getRect(find.text('1... c5'));
      // Under the line it leaves, set in from it.
      expect(c5.top, greaterThan(e5.bottom));
      expect(c5.left, greaterThan(e4.left));
      // A move in the variation puts the board there.
      await tester.tap(find.text('1... c5'));
      await tester.pumpAndSettle();
      expect(lab.line.current(BoardNumber.one)!.san, 'c5');
      await rightClick(tester, find.text('2. Nf3'));
      await tester.tap(find.text('Make main line'));
      await tester.pumpAndSettle();
      expect(lab.line.isMain(lab.line.at(BoardNumber.one)!), isTrue);
      // The old main move is the variation now, numbered as one.
      expect(find.text('1... e5'), findsOneWidget);
    });

    testWidgets('PgUp and PgDn go to the ends, F flips', (tester) async {
      build();
      lab
        ..play(BoardNumber.one, 'e2e4')
        ..play(BoardNumber.one, 'e7e5');
      await pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pumpAndSettle();
      expect(lab.line.upto(BoardNumber.one), 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(lab.line.upto(BoardNumber.one), 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(lab.flipped, isTrue);
    });
  });
}

/// The move waiting on [board] for the piece a pawn becomes.
Object? pending(WidgetTester tester, BoardNumber board) => tester
    .widget<Chessboard>(
      find.byType(Chessboard).at(board == BoardNumber.one ? 0 : 1),
    )
    .controller
    .pendingPromotion;

/// The middle of [square] on [board], as the board is drawn now.
Offset squareCenter(WidgetTester tester, BoardNumber board, Square square) {
  final boards = find.byType(Chessboard);
  final chessboard = boards.at(board == BoardNumber.one ? 0 : 1);
  final widget = tester.widget<Chessboard>(chessboard);
  final topLeft = tester.getTopLeft(chessboard);
  final size = tester.getSize(chessboard).width / 8;
  final white = widget.orientation == Side.white;
  final file = white ? square.file : 7 - square.file;
  final rank = white ? 7 - square.rank : square.rank;
  return topLeft + Offset((file + 0.5) * size, (rank + 0.5) * size);
}
