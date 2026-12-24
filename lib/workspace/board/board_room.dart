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

/// The room of an engine that asks for [asked], in a board column [height]
/// tall. In a low window it shows fewer whole lines at once, down to
/// [engineLeastRows], while the board is under [boardComfortSide].
double engineRoomIn(double height, double asked) {
  const least = engineBarHeight + engineLeastRows * engineRowHeight;
  if (asked <= least) return asked;
  final spare = max(least, height - underBoardHeight - boardComfortSide);
  if (spare >= asked) return asked;
  final rows = ((spare - engineBarHeight) / engineRowHeight).floor();
  return engineBarHeight + rows * engineRowHeight;
}

/// The side of the largest board over its row and the engine's room in a
/// column [height] tall.
double boardSideIn(double height, double engineAsks) =>
    max(0, height - underBoardHeight - engineRoomIn(height, engineAsks));

/// The least a card needs for [columns] panes side by side at a text
/// [scale], its margin included. Alone, a pane keeps a page's width.
double cardLeastWidth(int columns, double scale) => columns == 1
    ? readingPaneMinWidth
    : columns * toolPaneMinWidth * scale + (columns - 1) * paneGap + Space.l;

/// How wide the board's side of [room], its margins included, starts and
/// stays until the divider is dragged.
///
/// The card has [columns] panes side by side. It starts with
/// [cardStartShare] of the width or [toolPaneWidth] for each of them, and a
/// board under [boardComfortSide] takes from that down to their least. Where
/// even that would leave the board less than [boardLeastShare], the panes
/// stand one above the other and the card is sized for one.
double startingBoardWidth(
  Size room, {
  required double engineAsks,
  required int columns,
  required double scale,
}) {
  const margins = 2 * Space.l;
  final width = room.width;
  final beside =
      width - cardLeastWidth(columns, scale) >= boardLeastShare * width
      ? columns
      : 1;
  final least = cardLeastWidth(beside, scale);
  final comfort = max(
    least,
    max(
      cardStartShare * width,
      beside * toolPaneWidth * scale + (beside - 1) * paneGap + Space.l,
    ),
  );
  final largest = boardSideIn(room.height - margins, engineAsks) + margins;
  final small = min(boardComfortSide + margins, width - least);
  return min(largest, max(width - comfort, small));
}
