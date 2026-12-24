/// The visual values of what is drawn over the pieces: the shapes people draw,
/// the verdict on a move, and the engine's arrows.
library;

import 'dart:ui' show Color;

/// The colours arrows and circles are drawn in: Lichess's four, a little
/// translucent. Green with no key held, red with Shift, blue with Alt, yellow
/// with Ctrl; the engine's threat is red too.
const shapeGreen = Color(0xCC15781B);
const shapeRed = Color(0xCCCC2222);
const shapeBlue = Color(0xCC003088);
const shapeYellow = Color(0xCCE6A800);

/// The verdict on a move, on the corner of its square: [shapeGreen] and
/// [shapeRed] in full, with a white sign and rim that read on either square.
abstract final class BoardMarkColors {
  static const right = Color(0xFF15781B);
  static const wrong = Color(0xFFCC2222);
  static const ink = Color(0xFFFFFFFF);
}

/// How much of its square's side a [BoardMarkColors] badge takes.
const boardBadgeShare = 0.4;

/// An engine's moves drawn on its board as lila draws them: its choice in
/// lila's pale blue, the moves close behind it in pale grey, each arrow as
/// wide as [engineArrowWidth] or thinner the further behind it is.
const engineBestArrow = Color(0x66003088);
const engineOtherArrow = Color(0x594A4A4A);

/// lila's engine arrow widths in sixty-fourths of a square: its choice
/// 15, another move 12 when level with it down to 2, and none drawn once
/// a move is [engineArrowCutoff] behind (half the difference in winning
/// chances).
const engineArrowWidth = 15.0;
const engineArrowCutoff = 0.2;
