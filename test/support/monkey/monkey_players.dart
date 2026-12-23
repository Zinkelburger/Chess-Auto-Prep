import 'package:chess_auto_prep/app/app_parts.dart';
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:chess_auto_prep/storage/saved_place.dart';

import '../study_fixture.dart' show studiesRoot;
import '../viewer_fixture.dart' show collectionsRoot;
import 'monkey_outside.dart' show Later;

/// A field another program keeps on people and groups, which the app does
/// not know and must never lose.
const _theirs = 'kept_by_another_program';

/// Everyone the monkey may prepare for: long and short names, with and
/// without accounts, games, notes, studies and suggested accounts.
final monkeyPeople = [
  Player(const {
    'id': 'p1',
    'name': 'Rameshbabu Praggnanandhaa the Younger of Chennai',
    'lichess': 'rival',
    'rating': 2741,
    'notes':
        'Plays the Catalan, and against 1. e4 whatever is in fashion.\n'
        'Slow in the endgame.',
    'pgn_files': ['$collectionsRoot/tata.pgn'],
    'prep_file': '$studiesRoot/Endgames.pgn',
    _theirs: 'x',
  }),
  Player(const {
    'id': 'p2',
    'name': 'Zoë',
    'chesscom': 'zoe',
    'uscf_id': '12345678',
    'studies': [
      {'path': '$studiesRoot/Openings.pgn', 'chapter': 'One'},
      {'path': '$studiesRoot/Gone.pgn'},
    ],
    'lookup': {
      'status': 'candidates',
      'candidates': [
        {'site': 'lichess', 'username': 'zoe2', 'evidence': 'same rating'},
      ],
      'next_steps': ['Ask at the club'],
    },
    _theirs: 'x',
  }),
  Player(const {'id': 'p3', 'name': 'Bob', _theirs: 'x'}),
];

final _groups = [
  PlayerGroup(const {
    'id': 'g1',
    'name': 'Autumn Open 2026, the reserves’ section',
    'date': '2026-10-10',
    'rounds': 5,
    'entries': [
      {'person': 'p1', 'prepared': true, _theirs: 'x'},
      {'person': 'p2', _theirs: 'x'},
    ],
    _theirs: 'x',
  }),
];

/// The directory, whose disk takes its time.
final class MonkeyPlayers implements PlayerStore {
  MonkeyPlayers(this._later);

  final Later _later;
  final _kept = MemoryPlayers();

  void seed() {
    for (final person in monkeyPeople) {
      _kept.players[person.id] = person;
    }
    for (final group in _groups) {
      _kept.groups[group.id] = group;
    }
  }

  Iterable<String> get ids => _kept.players.keys;

  @override
  Future<PlayerDirectory> read() async {
    await _later(20);
    return _kept.read();
  }

  @override
  Future<void> savePlayer(Player player, {Player? expected}) async {
    await _later(10);
    await _kept.savePlayer(player, expected: expected);
  }

  @override
  Future<void> saveGroup(PlayerGroup group, {PlayerGroup? expected}) async {
    await _later(10);
    await _kept.saveGroup(group, expected: expected);
  }

  @override
  Future<void> removePlayer(Player player) async {
    await _later(10);
    await _kept.removePlayer(player);
  }

  @override
  Future<void> removeGroup(PlayerGroup group) async {
    await _later(10);
    await _kept.removeGroup(group);
  }

  /// What is wrong with the directory, or null: nobody goes unless a
  /// removal was asked for ([mayRemove]), and nobody loses what another
  /// program keeps on them.
  String? problem(Iterable<String> seeded, {required bool mayRemove}) {
    for (final id in seeded) {
      final person = _kept.players[id];
      if (person == null) {
        if (!mayRemove) return 'player $id has gone and nothing removed them';
      } else if (person.fields[_theirs] != 'x') {
        return 'player $id lost a field the app does not know';
      }
    }
    for (final group in _kept.groups.values) {
      if (group.id == 'g1' && group.fields[_theirs] != 'x') {
        return 'group g1 lost a field the app does not know';
      }
    }
    return null;
  }
}

/// What is wrong with the level Players is on, or null: someone open is
/// someone saved, their games are the ones read, and the list alone fills
/// the window.
String? levelProblem(AppParts parts) {
  final requests = parts.requests;
  final directory = parts.players.directory;
  final open = requests.opened(Mode.players);
  if (requests.mode != Mode.players || !directory.loaded) return null;
  if (requests.onPage != (open == null)) return 'on the page of $open';
  if (open == null) return null;
  if (!directory.players.any((person) => person.id == open)) {
    return 'someone no longer saved is open: $open';
  }
  final read = parts.players.analysis.player?.id;
  return read == open ? null : '$open is open over the games of $read';
}

/// What is wrong with the level the app opened again on, or null: it is on
/// the mode it was closed on, and Players has open who was open then, as
/// [left] names them, or nobody when they are no longer [saved].
String? levelLost(AppParts parts, SavedPlace? left, Iterable<String> saved) {
  if (left == null) return null;
  final open = parts.requests.opened(Mode.players);
  final person = left.player;
  final expected = saved.contains(person) ? person : null;
  if (parts.requests.mode == Mode.kept(left.mode)?.mode && open == expected) {
    return null;
  }
  return 'closed on ${left.toJson()}, opened on ${parts.requests.mode} $open';
}
