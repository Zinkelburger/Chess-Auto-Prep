import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/board_marks.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_pane.dart';
import 'package:chess_auto_prep/workspace/board/board_column.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/board/move_shapes.dart';
import 'package:chess_auto_prep/workspace/reading/move_note.dart';
import 'package:dartchess/dartchess.dart' show Square;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/session_fixture.dart';

/// The board and the note under it share the column's height: the note has
/// its room while the board is big enough to play on, and gives it up in a
/// window too short for both.
void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late SettingsStore settings;
  late MoveEntry moves;

  setUp(() async {
    fixture = await openSession(blackChapter);
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('test'),
    );
    settings = SettingsStore();
    moves = MoveEntry();
  });

  tearDown(() {
    moves.dispose();
    settings.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  Future<void> pump(
    WidgetTester tester,
    double height, {
    ValueChanged<String>? onMove,
  }) async {
    await tester.binding.setSurfaceSize(Size(800, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 420,
              height: height,
              child: BoardAndCounter(
                session: fixture.session,
                settings: settings,
                analysis: analysis,
                onMove: onMove ?? (_) {},
                counter: false,
                moves: moves,
                noteEditable: true,
                engine: (open) => EnginePane(
                  session: fixture.session,
                  analysis: analysis,
                  settings: settings,
                  settingsOpen: open,
                  coresAvailable: 4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a tall column keeps the note under a board with room to '
      'play on', (tester) async {
    await pump(tester, 900);
    expect(find.byType(MoveNote), findsOneWidget);
    expect(
      tester.getSize(find.byType(BoardView)).width,
      greaterThanOrEqualTo(boardCrampedSide),
    );
  });

  testWidgets('a short column gives the note\'s room to the board', (
    tester,
  ) async {
    await pump(tester, 600);
    expect(find.byType(MoveNote), findsNothing);
    expect(
      tester.getSize(find.byType(BoardView)).width,
      greaterThan(boardCrampedSide),
    );
  });

  testWidgets('a low pane squeezes the board and not the rows under it', (
    tester,
  ) async {
    var squeezed = 0;
    for (var height = 400.0; height > 200; height -= 20) {
      await pump(tester, height);
      expect(tester.takeException(), isNull, reason: '$height high');
      final board = tester.getRect(find.byType(BoardView));
      if (board.width >= moveFieldWidth) continue;
      squeezed++;
      final field = tester.getRect(find.byType(MoveField));
      expect(field.width, greaterThan(moveFieldWidth / 2));
      expect(field.left, lessThan(board.left), reason: 'the board is centred');
    }
    expect(squeezed, greaterThan(0));
  });

  testWidgets('a move pointed at is drawn on the board, and never while an '
      'answer is hidden', (tester) async {
    final cursor = fixture.session.cursor;
    cursor.pointed.value = (from: cursor.boardFen, uci: 'e2e4');
    await pump(tester, 900);
    List<EngineArrow> drawn() =>
        tester.widget<BoardArrows>(find.byType(BoardArrows)).engine;
    expect(drawn().single, (
      from: Square.e2,
      to: Square.e4,
      colour: engineBestArrow,
      width: engineArrowWidth,
    ));
    fixture.session.showOnlyTo(const NodePath.root());
    await tester.pump();
    expect(drawn(), isEmpty);
  });

  testWidgets('playing a move of the file leaves the arrows and circles in '
      'its comments alone', (tester) async {
    const drawn = '''
// Color: White

[Event "Drawn"]
[Result "*"]

1. e4 {Hold d5. [%csl Gd5][%cal Ge4d5,Rf1c4]} 1... e5 2. Nf3 *
''';
    fixture.dispose();
    fixture = await openSession(drawn);
    analysis.dispose();
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('test'),
    );
    final session = fixture.session;
    await pump(tester, 900, onMove: session.playMove);
    final board = tester.getRect(find.byType(BoardView));
    Offset at(int file, int rank) => Offset(
      board.left + (file - 0.5) * board.width / 8,
      board.top + (8.5 - rank) * board.height / 8,
    );
    session.cursor.forward();
    await tester.pump();
    await tester.tapAt(at(5, 7)); // e7
    await tester.pump();
    await tester.tapAt(at(5, 5)); // e5
    await tester.pumpAndSettle();
    expect(session.cursor.currentMove?.san, 'e5');
    expect(fixture.onDisk, drawn);
    expect(session.canUndo, isFalse);
    session.cursor.back();
    expect(shapesOnBoard(session), hasLength(3));
  });
}
