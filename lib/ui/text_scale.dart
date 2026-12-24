import 'package:flutter/widgets.dart';

/// How much larger than normal the text is, for a width or a breakpoint that
/// has to grow with the words in it.
double textScaleOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;
