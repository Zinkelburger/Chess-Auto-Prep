import 'package:flutter/widgets.dart';

import 'theme.dart';

/// How much larger than normal the text is, for a width or a breakpoint that
/// has to grow with the words in it.
double textScaleOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;

/// How tall a row of tabs is at the player's text size: the words grow, the
/// room around them stays.
double paneTabExtent(BuildContext context) =>
    paneTabHeight + smallLineHeight * (textScaleOf(context) - 1);

/// The least height the card's panes keep over the edit strip: a pane's tabs
/// and a few lines under them.
double cardPanesMinHeight(BuildContext context) => 3 * paneTabExtent(context);
