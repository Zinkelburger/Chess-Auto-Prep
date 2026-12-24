import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/board_badge.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    BoardBadge? badge,
    Side orientation = Side.white,
    Fen fen = Fen.initial,
    Duration? slide,
    bool still = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: BoardView(
            fen: fen,
            orientation: orientation,
            onMove: (_) {},
            badge: badge,
            slide: slide,
          ),
        ),
      ),
    );
  }

  final badge = find.byType(BoardBadgeView);
  final mark = find.descendant(of: badge, matching: find.byType(DecoratedBox));

  testWidgets('a badge sits on its square\'s upper right corner, whichever '
      'side the board is seen from', (tester) async {
    await pump(tester, badge: const BoardBadge(Square.e4, BadgeMark.right));
    // e4's corner, on a board of 50px squares.
    expect(tester.getRect(mark).contains(const Offset(249, 201)), isTrue);
    await pump(
      tester,
      badge: const BoardBadge(Square.e4, BadgeMark.wrong),
      orientation: Side.black,
    );
    expect(tester.getRect(mark).contains(const Offset(199, 151)), isTrue);
    await pump(tester);
    expect(badge, findsNothing);
  });

  testWidgets('it stays on the board in a corner of it', (tester) async {
    await pump(tester, badge: const BoardBadge(Square.h8, BadgeMark.right));
    final rect = tester.getRect(mark);
    expect((rect.top, rect.right), (0, 400));
  });

  testWidgets('screen readers are told the verdict', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, badge: const BoardBadge(Square.e4, BadgeMark.wrong));
    expect(find.bySemanticsLabel('Wrong'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a move slides as long as it is told to, and not at all when '
      'the system asks for less motion', (tester) async {
    const after = Fen(
      'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
    );
    bool sliding() => tester
        .widget<Chessboard>(find.byType(Chessboard))
        .controller
        // The board has no public word for a piece on its way.
        // ignore: invalid_use_of_internal_member
        .translatingPiecesNotifier
        .value
        .isNotEmpty;
    const slide = Duration(milliseconds: 500);
    await pump(tester, slide: slide);
    await pump(tester, slide: slide, fen: after);
    await tester.pump(const Duration(milliseconds: 400));
    expect(sliding(), isTrue);
    await tester.pumpAndSettle();
    expect(sliding(), isFalse);
    await pump(tester, slide: slide, still: true);
    expect(sliding(), isFalse);
  });
}
