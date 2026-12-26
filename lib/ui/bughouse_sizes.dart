import 'package:flutter/material.dart';

import 'theme.dart';

/// The least a Bughouse board is; otherwise it is as large as the window
/// leaves room for.
const labBoardMin = 200.0;

/// The board's name over it with both boards shown, which grows with the
/// text, and the engine's rows under it.
const labBoardLabelHeight = 22.0;
const labBoardRowsHeight = 3 * engineRowHeight + 9;

/// The narrowest the right-hand panel may become before the boards shrink;
/// it takes whatever they leave.
const labPanelMinWidth = 440.0;

/// The gap between the two boards, and between the boards and the panel.
const labBoardGap = 20.0;
const labColumnGap = 16.0;

/// The room around a hand, whose pieces are as large as the board's squares,
/// and the turn dot after it.
const labSeatPadding = 8.0;

/// Half of [labSeatPadding]: a seat's hands take it above and below.
const labSeatInset = labSeatPadding / 2;
const labTurnDot = 11.0;

/// A seat's clock, at the end of its hand's row under the player's name:
/// mono at the reading size, as a clock is read at a glance. A hand shorter
/// than [labSeatTwoLines] has the name beside the clock instead.
const labClockText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontSize: 16,
  fontWeight: FontWeight.w600,
  height: 1.2,
);
const labSeatTwoLines = 40.0;

/// The row over the Bughouse moves that says which game they are, and the
/// room its `‹ n of N ›` takes at the row's start.
const labGameRowHeight = 36.0;
const labGameStepperWidth = 168.0;

/// The − and + in a pocket slot's upper corners while the pointer is over
/// it: a dark chip with a white sign, about two fifths of the slot
/// within these bounds.
const labHandStepMin = 16.0;
const labHandStepMax = 24.0;
const labHandStep = Color(0xE01D2024);
const labHandStepInk = Color(0xFFFFFFFF);

/// A bughouse engine line's score gutter.
const labScoreWidth = 60.0;

/// The engine's score beside its switch, in mono at the title size.
const labPearlWidth = 72.0;
const labPearlText = TextStyle(
  fontFamily: 'SourceCodePro',
  fontSize: 18,
  fontWeight: FontWeight.w600,
);

/// The turn dot of the seat to move: White's plain white, Black's black in
/// a grey ring so it shows on the dark panel. A fact, not decoration.
const labWhiteDot = Color(0xFFFFFFFF);
const labBlackDot = Color(0xFF000000);
const labBlackDotRing = Color(0xFF6E7885);

/// A move pointed at in a table, or the squares a picked-up reserve piece
/// can be dropped on: Lichess's pale blue.
const labHintColor = Color(0x99003088);

/// A player's reserve: five piece slots as lila's crazyhouse pocket has
/// them. A slot with a piece in it is lila's grey, brighter under the
/// pointer when the piece can be dropped; one with none is no lighter than
/// a panel and keeps its place with a faint piece, so what a player holds
/// is what stands out.
const labPocketEmpty = Color(0xFF2B3036);
const labPocketHeld = Color(0xFF888888);
const labPocketHover = Color(0xFFAAAAAA);
const labPocketEmptyOpacity = 0.2;

/// A reserve piece's count: white bold on lila's orange accent, in the
/// slot's lower right corner. It is the number the player reads while
/// choosing a drop.
const labPocketCount = Color(0xFFD64F00);
const labPocketCountText = TextStyle(
  color: Color(0xFFFFFFFF),
  fontWeight: FontWeight.w700,
  height: 1,
  shadows: [Shadow(offset: Offset(0, 1), blurRadius: 1)],
);

/// The count's text for a slot [slot] pixels wide: about a quarter of the
/// slot, never under the 12px floor.
TextStyle labPocketCountStyle(double slot) =>
    labPocketCountText.copyWith(fontSize: (slot * 0.28).clamp(12, 17));
