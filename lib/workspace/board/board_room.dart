import 'dart:math';

import 'package:flutter/widgets.dart' show Size;

import '../../ui/theme.dart';
import '../../ui/workspace_sizes.dart';

/// How the board shares the workspace with what is under it and the card
/// beside it: one rule for every mode, so that going from one to another
/// finds the board where it was.
///
/// The board is as large as the height leaves over the row with the move
/// field and the engine's room, in what the card leaves of the width. Nothing
/// here asks whether the engine is on, what the move has to say or which tab
/// is up, so none of those ever moves the board: only the window and the
/// number of engine lines do.

/// The side of the largest board over its row and the engine's room in a
/// column [height] tall. In a low window the engine gives up room for its
/// lines, down to [engineLeastRows], while the board is at
/// [boardComfortSide].
double boardSideIn(double height, double engineAsks) {
  const least = engineBarHeight + engineLeastRows * engineRowHeight;
  final over = height - underBoardHeight;
  final engine = min(engineAsks, max(least, over - boardComfortSide));
  return max(0, over - engine);
}

/// The room of an engine that asks for [asked] where [left] is left for it:
/// as many whole lines as fit.
double engineRoomIn(double left, double asked) {
  if (left >= asked) return asked;
  // A hair over, so that a line that fits exactly is not rounded away.
  final rows = ((left - engineBarHeight) / engineRowHeight + 0.01).floor();
  return rows < 1 ? max(0, left) : engineBarHeight + rows * engineRowHeight;
}

/// How wide the board's side of [room], its margins included, starts and
/// stays until the divider is dragged.
///
/// The card starts with [cardStartShare] of the width, and a board under
/// [boardComfortSide] takes from that down to a page's least. The panes in the
/// card are not asked: they stand side by side where it has room for them and
/// one above the other where it has not. So a wider or a higher room never has
/// a smaller board, and splitting a pane leaves the board as it is.
double startingBoardWidth(Size room, {required double engineAsks}) {
  const margins = 2 * Space.l;
  final width = room.width;
  final largest = boardSideIn(room.height - margins, engineAsks) + margins;
  final most = width - readingPaneMinWidth;
  final beside = min(most, (1 - cardStartShare) * width);
  return min(largest, max(beside, min(boardComfortSide + margins, most)));
}
