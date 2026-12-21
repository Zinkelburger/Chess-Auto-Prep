import 'package:dartchess/dartchess.dart';

/// [uci] as a move, or null when it is none. For text from outside — an
/// engine's line broken off in a move, a database's answer — which
/// [Move.parse] throws on when it has fewer than two characters.
Move? parseUci(String uci) => uci.length < 4 ? null : Move.parse(uci);
