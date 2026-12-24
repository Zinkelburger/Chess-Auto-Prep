import 'package:dartchess/dartchess.dart' show Side;

import '../players/master_names.dart';
import '../players/player.dart' show fideIdOf;
import 'game_text.dart';

/// Whose side a collection's games are shown from: a collection that is one
/// player's games reads best from that player's chair, whichever colour
/// they had in each game.

/// Whose side the viewer shows each game of a file from.
sealed class Perspective {
  const Perspective();
}

/// The file's own player when it has one ([collectionPlayer]), else the
/// board as each game has it. What a file nobody chose for starts as.
final class FollowCollectionPlayer extends Perspective {
  const FollowCollectionPlayer();
}

/// Each game from [name]'s side, where they played it.
final class FollowPlayer extends Perspective {
  const FollowPlayer(this.name);

  final String name;

  @override
  bool operator ==(Object other) => other is FollowPlayer && other.name == name;

  @override
  int get hashCode => name.hashCode;
}

/// Each game the way the board has it; nobody is followed.
final class FollowNobody extends Perspective {
  const FollowNobody();
}

/// The player at least four games in five of [games] are by — by the name
/// as written, ignoring case — or null for a single game, a match between
/// two players, or a collection of many. The old viewer's rule.
///
/// Example: twenty games, eighteen with `Carlsen, Magnus` as White or
/// Black, is Carlsen's collection; a ten-game match between Carlsen and
/// Nakamura has two such players and so none.
String? collectionPlayer(List<List<PgnHeader>> games) {
  if (games.length < 2) return null;
  final counts = playerCounts(games);
  final enough = (games.length * 0.8).ceil();
  final players = [
    for (final MapEntry(key: name, value: count) in counts.entries)
      if (count >= enough) name,
  ];
  return players.length == 1 ? players.single : null;
}

/// Every player of [games] by the number of games they are in, most first,
/// each under the spelling it first appears with.
Map<String, int> playerCounts(List<List<PgnHeader>> games) {
  final counts = <String, int>{};
  final spelling = <String, String>{};
  for (final tags in games) {
    final seen = <String>{};
    for (final field in const ['White', 'Black']) {
      final name = tagValue(tags, field)?.trim() ?? '';
      if (name.isEmpty || name == '?') continue;
      final key = name.toLowerCase();
      spelling.putIfAbsent(key, () => name);
      if (seen.add(key)) counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  final ranked = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return {for (final key in ranked) spelling[key]!: counts[key]!};
}

/// Which side one followed player had in each game of a file.
///
/// The name as it is written wins, then the same name written another way,
/// then one that only could be theirs: `Polgar,J` for `Polgar, Judit`, and
/// any given name for a bare `Polgar`. A different given name is another
/// person, whatever the surname, but for one spelled a letter apart in a
/// file with no third given name for it: `Kasparov, Gary` for `Kasparov,
/// Garry`. Where the file gives FIDE IDs for the name
/// followed, an ID decides over any of these: one of theirs is them, and
/// another is not.
final class PlayerSides {
  /// [player] in [games], the headers of every game of the file.
  factory PlayerSides(String player, Iterable<List<PgnHeader>> games) {
    final wanted = _norm(player);
    return PlayerSides._(player.trim(), wanted, {
      if (wanted.isNotEmpty)
        for (final tags in games)
          for (final colour in const ['White', 'Black'])
            if (_norm(tagValue(tags, colour)) == wanted)
              ?fideIdOf(tagValue(tags, '${colour}FideId')),
    }, _misspelled(player.trim(), games));
  }

  PlayerSides._(this._player, this._wanted, this._ids, this._close);

  /// The names in [games] that are [player] a letter apart: none where the
  /// file has another given name with the surname, or where the two played
  /// each other.
  static Set<String> _misspelled(
    String player,
    Iterable<List<PgnHeader>> games,
  ) {
    final pairs = {
      for (final tags in games)
        (_norm(tagValue(tags, 'White')), _norm(tagValue(tags, 'Black'))),
    };
    final theirs = <String>{}, close = <String>{};
    for (final name in {
      for (final (white, black) in pairs) ...[white, black],
    }) {
      if (matchName(player, name) != NameMatch.none) {
        theirs.add(name);
        continue;
      }
      final (:sameSurname, close: near) = spellingOf(player, name);
      if (sameSurname && !near) return const {};
      if (near) close.add(name);
    }
    bool met(String one, String other) =>
        theirs.contains(one) && close.contains(other);
    return pairs.any((p) => met(p.$1, p.$2) || met(p.$2, p.$1))
        ? const {}
        : close;
  }

  final String _player;
  final String _wanted;
  final Set<int> _ids;

  /// How else their name is spelled in the file, as [_norm] has it.
  final Set<String> _close;
  final _matches = <String, NameMatch>{};

  static String _norm(String? name) => (name ?? '').trim().toLowerCase();

  /// Their side in the game [tags] describe, or null when they are not in
  /// it or it could be either.
  Side? of(List<PgnHeader> tags) {
    if (_wanted.isEmpty || _wanted == '?') return null;
    final (white, black) = (_claim(tags, 'White'), _claim(tags, 'Black'));
    return white == black
        ? null
        : white > black
        ? Side.white
        : Side.black;
  }

  /// How sure it is that [colour] is them; 0 when it is somebody else.
  int _claim(List<PgnHeader> tags, String colour) {
    final id = fideIdOf(tagValue(tags, '${colour}FideId'));
    if (id != null && _ids.isNotEmpty) return _ids.contains(id) ? 4 : 0;
    final written = _norm(tagValue(tags, colour));
    if (written.isEmpty || written == '?') return 0;
    if (written == _wanted) return 3;
    final match = (_matches[written] ??= matchName(_player, written)).index;
    return match == 0 && _close.contains(written) ? 1 : match;
  }
}
