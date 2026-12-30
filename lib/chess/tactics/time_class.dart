import 'game_headers.dart';
import 'game_ids.dart' show onLichess;

/// A game's time control, with [unknown] for a `TimeControl` header that
/// is missing or says nothing this can read.
///
/// Every speed filter in the app classifies with [timeClassOfTags] and
/// decides for itself what [unknown] does:
/// - My games ([keepsSpeed]) and a player download
///   (`PlayerDownloadRange.keeps`) let it through: none of their choices
///   names it, so leaving it out would hide the game with no way back;
/// - Players offers it as its own choice, Other.
enum TimeClass {
  bullet('Bullet'),
  blitz('Blitz'),
  rapid('Rapid'),
  classical('Classical'),
  correspondence('Correspondence'),
  unknown('Other');

  const TimeClass(this.label);

  final String label;
}

/// The class of a `TimeControl` header value, by base seconds plus forty
/// times the increment, sorted the way the game's site sorts it:
/// - a [lichess] game as Lichess does: under 3 minutes
///   bullet, UltraBullet included, under 8 blitz, under 25 rapid, else
///   classical — `300+5` is 500 seconds, rapid;
/// - any other game under 3 minutes bullet, under 10 blitz, under 30
///   rapid, else classical — `180+2` is 260 seconds, blitz. Chess.com's
///   `1800` is classical here, though that site calls it rapid.
///
/// A day-based control (Chess.com's `1/259200`) or none at all (Lichess's
/// `-`) is correspondence.
TimeClass timeClassOf(String? control, {bool lichess = false}) {
  final value = control?.trim() ?? '';
  if (value == '-' || value.contains('/')) return TimeClass.correspondence;
  final parts = value.split('+');
  final base = int.tryParse(parts.first);
  final increment = parts.length == 2 ? int.tryParse(parts[1]) : 0;
  if (parts.length > 2 || base == null || increment == null) {
    return TimeClass.unknown;
  }
  final seconds = base + 40 * increment;
  final (blitz, rapid) = lichess ? (480, 1500) : (600, 1800);
  return seconds <= 0
      ? TimeClass.unknown
      : seconds < 180
      ? TimeClass.bullet
      : seconds < blitz
      ? TimeClass.blitz
      : seconds < rapid
      ? TimeClass.rapid
      : TimeClass.classical;
}

/// The class of the game whose header values are [tags] ([timeClassOf]),
/// as Lichess sorts it when its `Site` or `Link` is a Lichess address.
TimeClass timeClassOfTags(Map<String, String> tags) => timeClassOf(
  tags['TimeControl'],
  lichess: onLichess(tags['Site']) || onLichess(tags['Link']),
);

/// The class of the game [gameText] ([timeClassOfTags]), read off its
/// header lines without replaying its moves.
TimeClass timeClassIn(String gameText) =>
    timeClassOfTags(headerValues(gameText));

/// The time controls the user's games are sorted by, as the review offers them.
/// Nothing slower is its own choice: a daily or correspondence game counts as
/// classical.
enum GameSpeed {
  bullet('Bullet'),
  blitz('Blitz'),
  rapid('Rapid'),
  classical('Classical');

  const GameSpeed(this.label);

  final String label;
}

/// The speed of the game [gameText] by its headers ([timeClassIn]), or
/// null when it does not say.
GameSpeed? speedIn(String gameText) => switch (timeClassIn(gameText)) {
  TimeClass.bullet => GameSpeed.bullet,
  TimeClass.blitz => GameSpeed.blitz,
  TimeClass.rapid => GameSpeed.rapid,
  TimeClass.classical || TimeClass.correspondence => GameSpeed.classical,
  TimeClass.unknown => null,
};

/// Whether a filter of [speeds] lets the game [gameText] through. A game
/// that does not say its time control is let through ([TimeClass.unknown]).
bool keepsSpeed(Set<GameSpeed> speeds, String gameText) {
  final speed = speedIn(gameText);
  return speed == null || speeds.contains(speed);
}
