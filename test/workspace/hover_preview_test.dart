import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/line_preview.dart';
import 'package:chess_auto_prep/workspace/board/preview_target.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a 200 px board goes for [move] in [pane], in a window of 1280×720.
Rect placed(Rect move, Rect pane) {
  const size = Size.square(200);
  return previewPlace(
        move: move,
        pane: pane,
        size: size,
        window: const Size(1280, 720),
      ) &
      size;
}

void main() {
  group('a floated board', () {
    const window = Rect.fromLTWH(0, 0, 1280, 720);
    const card = Rect.fromLTRB(771, 91, 1264, 640);

    test('is beside the pane on the left, level with the move, and covers '
        'none of the pane', () {
      final board = placed(const Rect.fromLTWH(900, 300, 60, 28), card);
      expect(board.right, lessThan(card.left));
      expect(board.center.dy, 314);
    });

    test('stays in the window at its top and bottom edge', () {
      for (final top in [92.0, 612.0, 700.0, -10.0]) {
        final board = placed(Rect.fromLTWH(900, top, 60, 28), card);
        expect(board.overlaps(card), isFalse);
        expect(window.contains(board.topLeft), isTrue, reason: '$board');
        expect(window.contains(board.bottomRight), isTrue, reason: '$board');
      }
    });

    test('is on the right of a pane with no room on its left', () {
      const list = Rect.fromLTRB(0, 75, 260, 720);
      final board = placed(const Rect.fromLTWH(10, 400, 240, 44), list);
      expect(board.left, greaterThan(list.right));
      expect(board.right, lessThanOrEqualTo(window.right));
    });

    test('is under the move, or over it at the bottom, where the pane takes '
        'the whole width', () {
      const wide = Rect.fromLTRB(100, 0, 1200, 720);
      final high = placed(const Rect.fromLTWH(1150, 50, 60, 28), wide);
      expect(high.top, greaterThan(78));
      expect(high.right, lessThanOrEqualTo(window.right));
      final low = placed(const Rect.fromLTWH(300, 650, 60, 28), wide);
      expect(low.bottom, lessThan(650));
    });
  });

  test('a rest shows once the pointer has stayed; a newer one replaces it', () {
    fakeAsync((async) {
      final preview = HoverPreview<String>();
      preview.rest(() => 'e4');
      async.elapse(previewDelay ~/ 2);
      preview.rest(() => 'd4');
      async.elapse(previewDelay ~/ 2);
      expect(preview.value, isNull);
      async.elapse(previewDelay);
      expect(preview.value, 'd4');
      preview.dispose();
    });
  });

  test('leaving clears the board and a rest still being timed', () {
    fakeAsync((async) {
      final preview = HoverPreview<String>();
      preview.rest(() => 'e4');
      async.elapse(previewDelay);
      preview.rest(() => 'd4');
      preview.leave();
      async.elapse(previewDelay * 2);
      expect(preview.value, isNull);
      preview.dispose();
    });
  });

  test('a rest answering nothing leaves the board as it was', () {
    fakeAsync((async) {
      final preview = HoverPreview<String>();
      preview.rest(() => 'e4');
      async.elapse(previewDelay);
      preview.rest(() => null);
      async.elapse(previewDelay);
      expect(preview.value, 'e4');
      preview.dispose();
    });
  });

  testWidgets('a move gone from under the pointer takes its board with it, '
      'and so does a pane', (tester) async {
    final preview = HoverPreview<String>();
    var left = 0;
    Widget page({required bool move}) => Center(
      child: move
          ? PreviewRegion(
              onHover: (_) => preview.rest(() => 'e4'),
              onLeave: () {
                left++;
                preview.leave();
              },
              child: const SizedBox.square(dimension: 40),
            )
          : null,
    );
    await tester.pumpWidget(page(move: true));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.byType(Center)));
    await tester.pump(previewDelay * 2);
    expect(preview.value, 'e4');
    await tester.pumpWidget(page(move: false));
    expect((preview.value, left), (null, 1));

    // Gone together with what owns the preview: there is no one to tell.
    await tester.pumpWidget(page(move: true));
    await tester.pump(previewDelay * 2);
    preview.dispose();
    await tester.pumpWidget(page(move: false));
    expect(tester.takeException(), isNull);
  });

  test('disposing drops a rest still being timed', () {
    fakeAsync((async) {
      final preview = HoverPreview<String>();
      var asked = false;
      preview.rest(() {
        asked = true;
        return 'e4';
      });
      preview.dispose();
      async.elapse(previewDelay * 2);
      expect(asked, isFalse);
    });
  });
}
