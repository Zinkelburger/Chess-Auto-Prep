import '../pgn/game_text.dart';
import '../pgn/pgn_chars.dart' show unescapedTagValue;

final _header = RegExp(
  // Blanks but no line ends, so a run of empty lines is gone through once.
  r'^[^\S\n]*\[(\w+)\s+"((?:[^"\\]|\\.)*)"\s*\]',
  multiLine: true,
);

/// The header values of [gameText], the first of each name winning, read
/// as the PGN reader reads them: `\"` a quote and `\\` a backslash.
Map<String, String> headerValues(String gameText) {
  final values = <String, String>{};
  for (final match in _header.allMatches(gameText)) {
    values.putIfAbsent(match[1]!, () => unescapedTagValue(match[2]!).trim());
  }
  return values;
}

/// When the game was played, as text that sorts: `2026.08.21 15:17:30`.
/// What a game does not say of its date, `??`, is zeros, so `2026.09.??` sorts
/// before the days of that month and a game with no date before every other.
String playedAt(String gameText) {
  final tags = headerValues(gameText);
  final day = (tags['UTCDate'] ?? tags['Date'] ?? '').replaceAll('?', '0');
  return '$day ${tags['UTCTime'] ?? ''}'.trim();
}

/// The day the game was played, or null when it does not say.
DateTime? playedOn(String gameText) {
  final day = playedAt(gameText).split(' ').first;
  return day.endsWith('.00') || day.contains('.00.')
      ? null
      : DateTime.tryParse(day.replaceAll('.', '-'));
}

/// Whether the game is played by the ordinary rules, from the usual start
/// or a set-up position; Chess960 and the other variants are not reviewed.
bool isStandardChess(List<PgnHeader> tags) {
  final variant = tagValue(tags, 'Variant')?.trim().toLowerCase() ?? '';
  return const {'', 'standard', 'from position'}.contains(variant);
}
