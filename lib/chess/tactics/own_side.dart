import 'dart:math';

import 'package:dartchess/dartchess.dart' show Side;

import '../pgn/game_text.dart';
import '../players/master_names.dart';

/// The names in [typed], apart by `;` since a name in a PGN has a comma.
List<String> namesIn(String typed) => [
  for (final name in typed.split(';'))
    if (name.trim() case final name when name.isNotEmpty) name,
];

/// The side [username] played in the game whose headers are [tags], or
/// null when neither player is them.
///
/// A username is exact, ignoring case: a substring would take user "tal" for
/// their opponent "talinda". Names from PGN files ([namesIn]) are people's,
/// which are written in more than one way ([matchName]): `Polgar,J` is
/// `Polgar, Judit` unless the other player is her for certain.
Side? sideOf(List<PgnHeader> tags, String username) {
  final names = namesIn(username);
  int claim(String colour) {
    final written = tagValue(tags, colour)?.trim() ?? '';
    if (written.isEmpty || written == '?') return 0;
    return names.fold(0, (most, name) {
      if (written.toLowerCase() == name.toLowerCase()) return 3;
      if (!name.contains(_betweenNames)) return most;
      return max(most, matchName(name, written).index);
    });
  }

  final (white, black) = (claim('White'), claim('Black'));
  if (white == black && white < 3) return null;
  return white >= black ? Side.white : Side.black;
}

final _betweenNames = RegExp('[ ,]');
