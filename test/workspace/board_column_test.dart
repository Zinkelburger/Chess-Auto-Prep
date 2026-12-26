import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/board_marks.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/workspace_sizes.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_pane.dart';
import 'package:chess_auto_prep/workspace/board/board_column.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/board/move_shapes.dart';
import 'package:dartchess/dartchess.dart' show Square;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/fixtures.dart';
import '../support/session_fixture.dart';

/// The board over its row and the engine's room, whatever the height.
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

  /// A file of [count] games on the board, at its first.
  Future<void> openGames(int count) async {
    fixture.dispose();
    fixture = await openSession(
      [
        for (var game = 1; game <= count; game++)
          '[Event "Game $game"]\n[Result "*"]\n\n1. e4 *\n',
      ].join('\n'),
    );
    await fixture.session.open(fixture.ref, game: 0);
    analysis.dispose();
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('test'),
    );
  }

  Future<void> pump(
    WidgetTester tester,
    double height, {
    ValueChanged<String>? onMove,
    double width = 420,
    double text = 1,
    bool counter = false,
    bool quiet = false,
  }) async {
    await tester.binding.setSurfaceSize(Size(800, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: height,
              child: BoardAndCounter(
                session: fixture.session,
                settings: settings,
                analysis: analysis,
                onMove: onMove ?? (_) {},
                counter: counter,
                quiet: quiet,
                moves: moves,
                engineAsks: enginePaneHeight(analysis),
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

  testWidgets('a low column shows fewer whole engine lines under a scrollbar, '
      'a tall one all of them', (tester) async {
    Rect gear() => tester.getRect(find.byTooltip('Show lines'));
    Rect last() => tester.getRect(find.text('Memory'));
    await openGames(2);
    await pump(tester, 700, counter: true);
    await tester.tap(find.byTooltip('Engine settings'));
    await tester.pumpAndSettle();
    expect(find.text('Memory').hitTestable(), findsOneWidget);
    await pump(tester, 480, counter: true);
    await tester.pumpAndSettle();
    final room = find.ancestor(
      of: find.byType(EnginePane),
      matching: find.byType(Scrollable),
    );
    final shown = tester.getRect(room.first);
    expect(shown.height, engineBarHeight + engineLeastRows * engineRowHeight);
    expect(shown.contains(gear().center), isTrue);
    expect(last().top, greaterThanOrEqualTo(shown.bottom));
    expect(
      ScrollbarTheme.of(
        tester.element(find.byType(EnginePane)),
      ).thumbVisibility?.resolve({}),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow board has the whole game counter, and a typed move '
      'over it says why it is refused', (tester) async {
    await tester.runAsync(loadAppFonts);
    await openGames(120);
    await fixture.session.open(fixture.ref, game: 6);
    Finder next() => find.byTooltip('Next game (↓)');
    await pump(tester, 500, width: 290, text: 1.5, counter: true, quiet: true);
    expect(find.text('of 120'), findsOneWidget);
    expect(next().hitTestable(), findsOneWidget);
    final board = tester.getRect(find.byType(BoardView));
    'Ke6'.split('').forEach(moves.type);
    await tester.pumpAndSettle();
    expect(find.text('That move is not legal here.'), findsOneWidget);
    final box = tester.getRect(find.byType(MoveField));
    expect(box.top, greaterThanOrEqualTo(board.bottom));
    expect(box.right, lessThanOrEqualTo(board.right));
    expect(tester.getRect(find.byType(BoardView)), board);
    expect(tester.takeException(), isNull);
    moves.focus.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('That move is not legal here.'), findsNothing);
    expect(next().hitTestable(), findsOneWidget);
  });

  testWidgets('a low pane squeezes the board and not what is under it, and a '
      'typed move stays in it', (tester) async {
    var squeezed = 0;
    for (var height = 400.0; height > 200; height -= 20) {
      await pump(tester, height);
      moves.type('N');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$height high');
      final box = tester.getRect(find.byType(MoveField));
      expect(box.bottom, lessThanOrEqualTo(height));
      moves.close();
      await tester.pumpAndSettle();
      final board = tester.getRect(find.byType(BoardView));
      final engine = tester.getRect(find.byType(EnginePane));
      if (board.width >= underBoardMinWidth) continue;
      squeezed++;
      expect(engine.width, underBoardMinWidth);
      expect(engine.left, lessThan(board.left), reason: 'the board is centred');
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
