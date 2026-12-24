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
double _board(
  double width,
  double height, {
  int columns = 1,
  double engine = _engine,
  double scale = 1,
}) =>
    startingBoardWidth(
      Size(width - 261, height - 75),
      engineAsks: engine,
      columns: columns,
      scale: scale,
    ) -
    2 * Space.l;

void main() {
  test('the board takes the height in the windows people have', () {
    expect(_board(1440, 900), closeTo(616, 2));
    expect(_board(1920, 1080), closeTo(801, 2));
    expect(_board(1280, 720), closeTo(469, 2));
  });

  test('two panes side by side keep their width, and give way only to a '
      'board that would be small', () {
    expect(_board(1440, 900, columns: 2), closeTo(563, 2));
    expect(
      _board(1280, 720, columns: 2),
      _board(1280, 720),
      reason: 'under the comfortable side the panes go to their least',
    );
    // Too narrow for both: the card is sized for one, and they stack.
    expect(_board(1000, 720, columns: 2), _board(1000, 720));
    expect(_board(1440, 900, columns: 2, scale: 1.5), closeTo(563, 60));
  });

  test('training has the engine\'s room for its board', () {
    expect(_board(1920, 1080, engine: 0), greaterThan(_board(1920, 1080)));
  });

  test('a wider or a higher room never has a smaller board', () {
    for (final columns in [1, 2, 3]) {
      for (final scale in [1.0, 1.3, 1.5]) {
        for (final engine in [0.0, _engine, _engine + 5 * engineRowHeight]) {
          double board(int width, int height) => startingBoardWidth(
            Size(width.toDouble(), height.toDouble()),
            engineAsks: engine,
            columns: columns,
            scale: scale,
          );
          for (var height = 300; height <= 1400; height += 7) {
            for (var width = 621; width <= 2600; width += 7) {
              final reason = '$width by $height, $columns at $scale';
              final here = board(width, height) - 0.001;
              expect(board(width + 7, height) >= here, isTrue, reason: reason);
              expect(board(width, height + 7) >= here, isTrue, reason: reason);
            }
          }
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
      final columns = 1 + random.nextInt(4);
      final scale = 1 + random.nextInt(4) / 4;
      final width = startingBoardWidth(
        room,
        engineAsks: _engine,
        columns: columns,
        scale: scale,
      );
      expect(width, greaterThan(0), reason: '$room $columns $scale');
      expect(
        width - 2 * Space.l,
        lessThanOrEqualTo(boardSideIn(room.height - 2 * Space.l, _engine)),
      );
      expect(
        room.width - width,
        greaterThanOrEqualTo(cardLeastWidth(1, scale) - 0.001),
        reason: '$room $columns $scale',
      );
      final beside = cardLeastWidth(columns, scale);
      if (room.width - beside >= boardComfortSide + 2 * Space.l) {
        expect(room.width - width, greaterThanOrEqualTo(beside - 0.001));
      }
    }
  });
}
