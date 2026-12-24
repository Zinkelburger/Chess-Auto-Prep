import 'theme.dart';

/// The lines at the top of a list column, one height each in every mode, so
/// the first row of a list is where the last one's was: the name, what the
/// list comes to, and the search.
const columnLineHeight = 40.0;

/// What the list comes to, with a second line under it (the opening book the
/// due lines are counted in).
const columnTwoLineHeight = twoLineRowHeight + Space.xs;

/// A search field in a list column, as tall as a button in its line.
const columnSearchHeight = 36.0;

/// The buttons at the end of the search line, and the `⋯` that ends a row:
/// narrower than a button in a bar, for the name beside them has the room.
const columnButtonSize = 32.0;
const rowMenuWidth = 28.0;

/// Beside each of a column's tabs, half of what is above and below, so that
/// large text cuts neither word.
const columnTabInset = paneTabInset / 2;

/// The narrowest My games column whose header has room for the word on the
/// button that gets the games; in less it is a symbol.
const myGamesHeaderBreak = 236.0;

/// The digits of a game's or a chapter's number in front of its name, each at
/// the small size.
const ordinalDigitWidth = 8.0;
