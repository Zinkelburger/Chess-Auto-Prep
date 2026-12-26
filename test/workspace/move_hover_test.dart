import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/board_marks.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/board_claim.dart';
import 'package:chess_auto_prep/workspace/board/board_column.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/board/move_hover.dart';
import 'package:chess_auto_prep/workspace/board/pointed_move.dart';
import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const afterE4 = Fen(
  'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
);
const afterE5 = Fen(
  'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
);
const LineStep e4 = (uci: 'e2e4', after: afterE4);
const LineStep e5 = (uci: 'e7e5', after: afterE5);

void main() {
  group('resting on a move', () {
    late PointedMove pointed;
    late MoveHover hover;
    var board = Fen.initial;

    setUp(() {
      board = Fen.initial;
      pointed = PointedMove();
      hover = MoveHover(pointed: () => pointed, board: () => board);
      addTearDown(hover.dispose);
    });

    test('from the board is an arrow at once and no floated board', () {
      fakeAsync((async) {
        hover.rest(Rect.zero, from: Fen.initial, line: const [e4]);
        expect(pointed.value, (from: Fen.initial, uci: 'e2e4'));
        async.elapse(previewDelay * 2);
        expect(hover.preview.value, isNull);
        hover.leave();
        expect(pointed.value, isNull);
      });
    });

    test('further into a line is its first move\'s arrow, and the position '
        'there floated', () {
      fakeAsync((async) {
        hover.rest(Rect.zero, from: Fen.initial, line: const [e4, e5]);
        expect(pointed.value?.uci, 'e2e4');
        async.elapse(previewDelay);
        expect(hover.preview.value?.fen, afterE5);
        expect(hover.preview.value?.lastMove, 'e7e5');
        // Back to the first move of the line, the floated board goes.
        hover.rest(Rect.zero, from: Fen.initial, line: const [e4]);
        expect(hover.preview.value, isNull);
      });
    });

    test('while the board shows another position floats it and draws '
        'nothing', () {
      fakeAsync((async) {
        board = afterE5;
        hover.rest(Rect.zero, from: Fen.initial, line: const [e4]);
        expect(pointed.value, isNull);
        async.elapse(previewDelay);
        expect(hover.preview.value?.fen, afterE4);
      });
    });

    test('takes away its own arrow and no other pane\'s', () {
      hover.rest(Rect.zero, from: Fen.initial, line: const [e4]);
      const other = (from: Fen.initial, uci: 'd2d4');
      pointed.value = other;
      hover.leave();
      expect(pointed.value, other);
    });
  });

  test('an arrow for castling ends where the king does, however it is '
      'written', () {
    const ready = Fen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1');
    for (final (uci, to) in [
      ('e1h1', Square.g1),
      ('e1g1', Square.g1),
      ('e1a1', Square.c1),
      ('a1b1', Square.b1),
    ]) {
      expect(arrowFor((from: ready, uci: uci))?.to, to, reason: uci);
    }
    expect(arrowFor((from: ready, uci: 'N@e4')), isNull);
  });

  group('the board', () {
    Future<List<EngineArrow>> drawn(WidgetTester tester, Widget board) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Center(child: SizedBox(width: 400, height: 600, child: board)),
        ),
      );
      return tester.widget<BoardArrows>(find.byType(BoardArrows)).engine;
    }

    testWidgets('draws the move pointed at while it is from the position '
        'shown', (tester) async {
      final pointed = PointedMove()..value = (from: Fen.initial, uci: 'e2e4');
      BoardView board(Fen fen) => BoardView(
        fen: fen,
        orientation: Side.white,
        onMove: (_) {},
        pointed: pointed,
      );
      expect(await drawn(tester, board(Fen.initial)), [
        (
          from: Square.e2,
          to: Square.e4,
          colour: engineBestArrow,
          width: engineArrowWidth,
        ),
      ]);
      expect(await drawn(tester, board(afterE4)), isEmpty);
    });

    testWidgets('of a lesson draws none, and the free board\'s does', (
      tester,
    ) async {
      final settings = SettingsStore();
      final entry = MoveEntry();
      addTearDown(settings.dispose);
      addTearDown(entry.dispose);
      final pointed = PointedMove()..value = (from: Fen.initial, uci: 'e2e4');
      ClaimedBoard board({PointedMove? pointed}) => ClaimedBoard(
        claim: BoardClaim(
          fen: Fen.initial,
          orientation: Side.white,
          onMove: (_) {},
          pointed: pointed,
        ),
        settings: settings,
        moves: entry,
        engineAsks: 0,
      );
      expect(await drawn(tester, Material(child: board())), isEmpty);
      expect(
        await drawn(tester, Material(child: board(pointed: pointed))),
        hasLength(1),
      );
    });
  });
}
