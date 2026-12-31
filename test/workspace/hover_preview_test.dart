import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/line_preview.dart';
import 'package:chess_auto_prep/workspace/board/preview_target.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a 200 px board goes for [move], in a window of 1280×720.
Rect placed(Rect move) {
  const size = Size.square(200);
  return previewPlace(move: move, size: size, window: const Size(1280, 720)) &
      size;
}

void main() {
  group('a floated board', () {
    const window = Rect.fromLTWH(0, 0, 1280, 720);

    test('hangs right under the move, from where it starts', () {
      const move = Rect.fromLTWH(900, 300, 60, 28);
      final board = placed(move);
      expect(board.top - move.bottom, previewBoardGap);
      expect(board.left, move.left);
    });

    test('goes over the move where the window ends below it', () {
      const move = Rect.fromLTWH(900, 612, 60, 28);
      expect(move.top - placed(move).bottom, previewBoardGap);
    });

    test('stays in the window at its sides and its corners', () {
      for (final at in const [
        Offset(-20, 50),
        Offset(1240, 50),
        Offset(1240, 700),
      ]) {
        final board = placed(at & const Size(60, 28));
        expect(window.contains(board.topLeft), isTrue, reason: '$board');
        expect(window.contains(board.bottomRight), isTrue, reason: '$board');
      }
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
