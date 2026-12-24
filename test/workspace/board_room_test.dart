// The one rule that shares the workspace between the board, what is under it
// and the card beside it.
import 'dart:math';

import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/workspace_sizes.dart';
import 'package:chess_auto_prep/workspace/board/board_room.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';

/// Three engine lines, as the settings start.
const _engine = engineBarHeight + 3 * engineRowHeight;

/// The board's side in a window of [width] by [height] with one 260px column
/// left of it, under the two bars.
double _board(double width, double height, {double engine = _engine}) =>
    startingBoardWidth(Size(width - 261, height - 75), engineAsks: engine) -
    2 * Space.l;

void main() {
  test('the board takes the height in the windows people have', () {
    expect(_board(1440, 900), closeTo(616, 2));
    expect(_board(1920, 1080), closeTo(801, 2));
    expect(_board(1280, 720), closeTo(469, 2));
  });

  test('the card beside it has room for two panes in those windows', () {
    for (final (width, height) in [(1440, 900), (1920, 1080), (1280, 720)]) {
      final board = _board(width.toDouble(), height.toDouble()) + 2 * Space.l;
      expect(
        width - 261 - board - Space.l,
        greaterThanOrEqualTo(2 * toolPaneMinWidth + paneGap),
        reason: '$width by $height',
      );
    }
  });

  test('training has the engine\'s room for its board', () {
    expect(_board(1920, 1080, engine: 0), greaterThan(_board(1920, 1080)));
  });

  test('a wider or a higher room never has a smaller board', () {
    for (final engine in [0.0, _engine, _engine + 5 * engineRowHeight]) {
      double board(int width, int height) => startingBoardWidth(
        Size(width.toDouble(), height.toDouble()),
        engineAsks: engine,
      );
      for (var height = 300; height <= 1400; height += 3) {
        for (var width = 621; width <= 2600; width += 7) {
          final here = board(width, height) - 0.001;
          final reason = '$width by $height';
          expect(board(width + 7, height) >= here, isTrue, reason: reason);
          expect(board(width, height + 3) >= here, isTrue, reason: reason);
        }
      }
    }
  });

  test('an engine without room for every line shows whole ones', () {
    for (var left = 100.0; left < 300; left++) {
      final room = engineRoomIn(left, _engine);
      expect(room, lessThanOrEqualTo(left));
      expect((room - engineBarHeight) % engineRowHeight, 0);
      expect(room, left >= _engine ? _engine : greaterThan(left - 28));
    }
    const least = engineBarHeight + engineLeastRows * engineRowHeight;
    expect(engineRoomIn(least, _engine), least);
    expect(engineRoomIn(300, 0), 0);
  });

  test('whatever the window, the card has its least and the board no more '
      'than its height', () {
    final random = Random(7);
    for (var i = 0; i < 5000; i++) {
      final room = Size(
        621 + random.nextInt(2000).toDouble(),
        300 + random.nextInt(1200).toDouble(),
      );
      final width = startingBoardWidth(room, engineAsks: _engine);
      expect(width, greaterThan(0), reason: '$room');
      expect(
        width - 2 * Space.l,
        lessThanOrEqualTo(boardSideIn(room.height - 2 * Space.l, _engine)),
      );
      expect(
        room.width - width,
        greaterThanOrEqualTo(readingPaneMinWidth - 0.001),
        reason: '$room',
      );
    }
  });
}
