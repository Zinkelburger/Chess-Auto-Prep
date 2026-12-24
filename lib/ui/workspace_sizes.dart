/// How the workspace is laid out: the numbers the board, the panes beside it
/// and their tabs share the window by.
library;

import 'dart:ui' show Color;

import 'theme.dart';

/// The board starts as large as its room allows. Up to this side it comes
/// before the comfort of what is around it: the engine shows fewer of its
/// lines at a time, and the tool panes go down to their least width.
const boardComfortSide = 480.0;

/// How much of the room the board and the card share the card starts with at
/// least, and how little of it the board takes to keep panes side by side.
const cardStartShare = 0.45;
const boardLeastShare = 0.4;

/// The narrowest the rows under the board get, however small it is: the
/// move field, the game counter and the engine.
const underBoardMinWidth = 280.0;

/// The gap under the board and the row with the move field, always there.
const underBoardHeight = Space.m + navRowHeight;

/// The fewest engine lines a low window shows at once; the rest scroll.
const engineLeastRows = 2;

/// The game counter at the end of the row under the board, and how much room
/// has to be left before it for a refused move's words.
const gameCounterWidth = 176.0;
const moveFeedbackMinWidth = 140.0;

/// `+ Tools` at the end of the row with the arrows; in less than this beside
/// them, its symbol alone.
const navToolsWidth = 104.0;

/// Every tab is laid out to fit [toolPaneMinWidth]; panes side by side start
/// at [toolPaneWidth], and stand one above the other in a card without the
/// least width for each. The gap between two is their divider.
const toolPaneMinWidth = 240.0;
const toolPaneWidth = 280.0;
const paneGap = Space.s;

/// A tool opened under a pane takes the larger part of the height: it has a
/// bar and a button to show before its list, and the moves scroll anyway.
const paneOverToolShare = 0.4;

/// A lesson over a tool keeps its own button and way out in view.
const lessonOverToolShare = 0.55;

/// The least height of a pane over or under another: its tabs and a few rows.
const paneMinHeight = 140.0;

/// The narrowest a document's tab gets before the row shows fewer of them,
/// and the button that lists the rest.
const documentTabMinWidth = 112.0;
const moreTabsWidth = 44.0;

/// The scrollbar kept in sight where a pane holds more than it shows: a thin
/// grey bar just inside the edge.
const scrollThumbWidth = 4.0;
const scrollThumbInset = 2.0;
const scrollThumbColor = Color(0x669A9AA0);
