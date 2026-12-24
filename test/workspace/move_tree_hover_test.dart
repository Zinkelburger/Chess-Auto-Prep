import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chessground/chessground.dart' show StaticChessboard;
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/session_fixture.dart';
import 'move_tree_view_test.dart' show pumpTree, twoLines;

void main() {
  group('the floated board goes', () {
    Future<void> restOn(WidgetTester tester, String move) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(find.text(move)));
      await mouse.moveBy(const Offset(1, 0));
      await tester.pump(previewDelay * 2);
      expect(find.byType(StaticChessboard), findsOneWidget);
    }

    testWidgets('as another game comes up, start to start', (tester) async {
      final fixture = await openSession(twoLines);
      addTearDown(fixture.dispose);
      await fixture.session.open(fixture.ref, game: 0);
      await pumpTree(tester, fixture);
      await restOn(tester, 'd5');
      fixture.session.showGame(1);
      await tester.pump();
      await tester.pump();
      expect(fixture.session.cursor.value.isRoot, isTrue);
      expect(find.byType(StaticChessboard), findsNothing);
    });

    testWidgets('as an undo takes the move away', (tester) async {
      final fixture = await openSession('[Event "A"]\n\n1. e4 e5 *\n');
      addTearDown(fixture.dispose);
      await pumpTree(tester, fixture);
      final session = fixture.session;
      session.cursor.goTo(NodePath.of([0, 0]));
      session.playMove('g1f3');
      session.cursor.toStart();
      await tester.pumpAndSettle();
      await restOn(tester, '2. Nf3');
      await session.undo();
      await tester.pumpAndSettle();
      expect(find.text('2. Nf3'), findsNothing);
      expect(find.byType(StaticChessboard), findsNothing);
    });
  });

  testWidgets('resting on a move floats its position; moves scrolled under a '
      'still pointer float nothing', (tester) async {
    final fixture = await openSession(twoLines);
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    // Comes to be over the move without moving, as after a scroll.
    await mouse.addPointer(location: tester.getCenter(find.text('1... Nf6')));
    await tester.pump(previewDelay * 2);
    expect(find.byType(StaticChessboard), findsNothing);

    await mouse.moveBy(const Offset(1, 0));
    await tester.pump(previewDelay * 2);
    expect(
      tester
          .widget<StaticChessboard>(find.byType(StaticChessboard))
          .lastMove
          ?.uci,
      'g8f6',
    );
    fixture.session.cursor.forward();
    await tester.pump();
    expect(find.byType(StaticChessboard), findsNothing);
  });
}
