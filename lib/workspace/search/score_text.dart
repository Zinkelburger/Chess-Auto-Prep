import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/generation/eval.dart';
import '../../engines/engine_line.dart' show Centipawns;

/// What [value], a score of the side [of], is worth as an evaluation from
/// White's side: written as the engine's beside it is.
String expectedText(double value, {required Side of}) {
  final cp = evalOfScore(value).cp;
  return engineText(of == Side.white ? cp : -cp);
}

/// The engine's verdict from White's side, as the engine pane writes one;
/// a mate the search found is `#`.
String engineText(int cp) {
  if (cp.abs() >= mateSaturationCp) return cp > 0 ? '+#' : '-#';
  return Centipawns(cp).text;
}
