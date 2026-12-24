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
/// is up, so none of those ever moves the board: only the window, the panes
/// side by side and the number of engine lines do.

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

/// The least a card needs for [columns] panes side by side at a text
/// [scale], its margin included. Alone, a pane keeps a page's width.
double cardLeastWidth(int columns, double scale) => columns == 1
    ? readingPaneMinWidth
    : columns * toolPaneMinWidth * scale + (columns - 1) * paneGap + Space.l;

/// How wide the board's side of [room], its margins included, starts and
/// stays until the divider is dragged.
///
/// The card starts with [cardStartShare] of the width, or [toolPaneWidth] for
/// each of its [columns] panes side by side if that is more, and a board under
/// [boardComfortSide] takes from that down to their least. Panes stand side by
/// side only beside a board of that side, or of all the height gives; until
/// then they stand one above the other, by a board no larger than that. So a
/// wider or a higher room never has a smaller board.
double startingBoardWidth(
  Size room, {
  required double engineAsks,
  required int columns,
  required double scale,
}) {
  const margins = 2 * Space.l;
  const comfort = boardComfortSide + margins;
  final width = room.width;
  final largest = boardSideIn(room.height - margins, engineAsks) + margins;
  double least(int columns) => cardLeastWidth(columns, scale);
  final beside = columns > 1 && width - least(columns) >= min(largest, comfort);
  final shown = beside ? columns : 1;
  final card = max(
    least(shown),
    max(
      cardStartShare * width,
      shown * toolPaneWidth * scale + (shown - 1) * paneGap + Space.l,
    ),
  );
  final starts = max(width - card, min(comfort, width - least(shown)));
  return min(columns > shown ? min(largest, comfort) : largest, starts);
}
