import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../../chess/players/player.dart';
import '../../diagnostics/log.dart';
import '../../net/us_chess.dart';
import '../../storage/disk_problems.dart';
import '../../storage/pending_writes.dart';
import '../../storage/player_files.dart';
import 'name_search.dart';
import 'person_notes.dart';

/// Owns the saved directory and group selection. Failed writes remain explicit
/// retryable obligations; refresh never pretends that a save succeeded. An
/// edit of a row that changed meanwhile is refused and not kept to retry.
final class Players extends ChangeNotifier {
  Players(this.store, this.pending, {this.lookupRating, this.findPlayers});
  final Future<PlayerRating> Function(String id)? lookupRating;

  /// Who a typed name could be; null where there is nowhere to ask.
  final FindPlayers? findPlayers;
  bool lookingUp = false;
  String? lookupStatus;
  bool _stopLookup = false;
  final PlayerStore store;
  final PendingWrites pending;
  List<Player> players = const [];
  List<PlayerGroup> groups = const [];
  String? groupId;
  String query = '';
  bool showingGroups = false, busy = false, loaded = false;
  String? error;
  List<String> warnings = const [];
  bool _disposed = false;
  static const _equal = DeepCollectionEquality();

  /// What is typed about people, saved by itself.
  late final notes = PersonNotes(this);
  PendingObligation<void>? _failed;

  /// What [error] said when [_failed] failed, kept while it waits.
  String? _failedSaid;

  PlayerGroup? get group => groups.where((g) => g.id == groupId).firstOrNull;

  /// Whether the list is of the groups rather than of people.
  bool get showsGroups => showingGroups && group == null;

  /// What the list shows, as a place to go back to.
  String get listName =>
      group?.name ?? (showingGroups ? 'Groups' : 'All players');

  /// Everyone in the group shown, in its list's order: who a player
  /// preparing for the event steps through. Empty outside a group.
  List<Player> get members => switch (group) {
    final group? => [
      for (final player in _byName)
        if (group.contains(player.id)) player,
    ],
    null => const [],
  };

  /// The one after the member with [id], or null.
  Player? after(String? id) =>
      members.skipWhile((player) => player.id != id).skip(1).firstOrNull;

  List<Player> get _byName => [...players]
    ..sort((a, b) {
      final by = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return by != 0 ? by : a.id.compareTo(b.id);
    });

  List<Player> get visible => [
    for (final player in group == null ? _byName : members)
      if (player.search.contains(query.toLowerCase())) player,
  ];

  void changed() {
    if (!_disposed) notifyListeners();
  }

  Player? withId(String? id) => players.where((p) => p.id == id).firstOrNull;

  /// The last write still going: one at a time, as each expects the rows the
  /// one before it left.
  Future<void>? _last;

  Future<T> inTurn<T>(Future<T> Function() work) {
    final before = _last;
    final run = before == null ? work() : before.then((_) => work());
    late final Future<void> ended;
    ended = run.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_last, ended)) _last = null;
    });
    _last = ended;
    return run;
  }

  /// Shows [saved], as it was just written, in place of the row it changed.
  void replace(Player saved) {
    players = [
      for (final player in players) player.id == saved.id ? saved : player,
    ];
    changed();
  }

  void search(String value) {
    query = value;
    changed();
  }

  /// The group with [id] in the list, or with null all the groups again.
  void showGroup(String? id) {
    groupId = id;
    if (id != null) showingGroups = true;
    query = '';
    changed();
  }

  void showGroups(bool value) {
    showingGroups = value;
    groupId = null;
    query = '';
    changed();
  }

  /// Reads the directory again. A save that failed stays said, with its
  /// Retry and Discard, until one of those settles it: a reload must not
  /// hide it while it still holds every later save back.
  Future<void> load() async {
    if (busy || _disposed) return;
    busy = true;
    error = _failed == null ? null : _failedSaid;
    changed();
    try {
      await _read();
    } on Object catch (e) {
      _loadFailed(e);
    } finally {
      busy = false;
      changed();
    }
  }

  /// Says a read failed, beside a failed save that is still waiting.
  void _loadFailed(Object e) {
    final failed = 'Could not load players: $e';
    error = _failed == null ? failed : '$_failedSaid\n$failed';
  }

  Future<void> _read() async {
    final read = await store.read();
    if (_disposed) return;
    players = read.players;
    groups = read.groups;
    warnings = read.warnings;
    loaded = true;
    if (groupId != null && group == null) groupId = null;
  }

  Future<bool> _write(String label, Future<void> Function() work) async {
    if (busy || _disposed || _failed != null) return false;
    busy = true;
    error = null;
    changed();
    final obligation = pending.accept<void>(
      resource: this,
      label: label,
      work: () => inTurn(work),
      problem: (_) => null,
    );
    try {
      await obligation.run();
      // The save landed; a read that fails now is a failed load.
      try {
        await _read();
      } on Object catch (e) {
        _loadFailed(e);
      }
      return true;
    } on PlayerConflict catch (e) {
      // Replaying an edit of a row that changed can never land, so it is
      // not kept to retry; the rows as they are now are shown instead.
      obligation.discard();
      error = e.message;
      try {
        await _read();
      } on Object {
        // The conflict is what the user is told; a later load says the rest.
      }
      return false;
    } on Object catch (e) {
      log.w(label, e);
      if (!obligation.committed) _failed = obligation;
      error = _failedSaid = failedBecause('Could not save.', e);
      return false;
    } finally {
      busy = false;
      changed();
    }
  }

  bool get needsRetry => _failed != null;
  Future<void> retry() async {
    final failed = _failed;
    if (failed == null || busy) return;
    busy = true;
    changed();
    try {
      await failed.run();
      _failed = null;
      error = null;
      // The save landed; a read that fails now is a failed load.
      try {
        await _read();
      } on Object catch (e) {
        _loadFailed(e);
      }
    } on PlayerConflict catch (e) {
      // The row changed since the failed save; as in [_write], it is dropped.
      failed.discard();
      _failed = null;
      error = e.message;
      try {
        await _read();
      } on Object {
        // The conflict is what the user is told; a later load says the rest.
      }
    } on Object catch (e) {
      log.w('save players', e);
      error = _failedSaid = failedBecause('Could not save.', e);
    } finally {
      busy = false;
      changed();
    }
  }

  Future<void> discardFailed() async {
    if (_failed?.discard() != true) return;
    _failed = null;
    await load();
  }

  Future<bool> save(Player player, {Player? expected}) =>
      _write('Save ${player.name}', () {
        final (next, from) = _overSaved(player, expected);
        return store.savePlayer(next, expected: from);
      });

  /// [player] edited from [expected], over what this app has saved on their
  /// row since: notes typed, a rating looked up. Where that and the edit both
  /// changed a field the edit is left to be refused; its notes stand. A rating
  /// looked up for a US Chess ID the edit replaces is somebody else's.
  (Player, Player?) _overSaved(Player player, Player? expected) {
    final now = withId(player.id);
    if (expected == null || now == null || identical(now, expected)) {
      return (player, expected);
    }
    bool differ(Player a, Player b, String key) =>
        !_equal.equals(a.fields[key], b.fields[key]);
    final since = {
      for (final key in {...now.fields.keys, ...expected.fields.keys})
        if (key != 'updated_at' && differ(now, expected, key)) key,
    };
    final mine = {
      for (final key in since)
        if (differ(player, expected, key) ||
            key == 'rating' && differ(player, expected, 'uscf_id'))
          key,
    };
    if (mine.any(
      (key) =>
          key != 'notes' &&
          differ(player, expected, key) &&
          differ(player, now, key),
    )) {
      return (player, expected);
    }
    return (
      player.edited({
        for (final key in since.difference(mine)) key: now.fields[key],
      }),
      now,
    );
  }

  Future<bool> saveGroup(PlayerGroup next, {PlayerGroup? expected}) => _write(
    'Save ${next.name}',
    () => store.saveGroup(next, expected: expected),
  );

  /// Forgets [player]'s prep study link; the study itself stays on disk.
  Future<bool> unlinkPrep(Player player) {
    final current = players.where((p) => p.id == player.id).firstOrNull;
    if (current == null) return Future.value(false);
    return save(current.edited({'prep_file': null}), expected: current);
  }

  /// Forgets [group]'s study link; the study itself stays on disk.
  Future<bool> unlinkGroupStudy(PlayerGroup group) {
    final current = groups.where((g) => g.id == group.id).firstOrNull;
    if (current == null) return Future.value(false);
    return saveGroup(current.edited({'study': null}), expected: current);
  }

  /// Takes [player] out of the directory and their groups, as they are here
  /// by now: a rating may have been looked up since the user was asked.
  Future<bool> remove(Player player) => _write(
    'Remove ${player.name}',
    () async {
      final now = withId(player.id) ?? player;
      final current = await store.read();
      final row = current.players.where((p) => p.id == now.id).firstOrNull;
      // Before any group lets go of somebody who then stays.
      if (row != null && !_equal.equals(row.fields, now.fields)) {
        throw const PlayerConflict(
          'This player changed in another window. Reload before removing them.',
        );
      }
      for (final group in current.groups.where((g) => g.contains(player.id))) {
        await store.saveGroup(
          group.member(player.id, remove: true),
          expected: group,
        );
      }
      await store.removePlayer(now);
    },
  );

  /// Findings the user put aside for [playerId], kept on the person's record
  /// (`dismissed_findings`) so they stay aside across runs and restarts.
  Set<String> dismissedFindings(String playerId) => {
    ...?players
        .where((p) => p.id == playerId)
        .firstOrNull
        ?.strings('dismissed_findings'),
  };

  Future<bool> dismissFinding(String playerId, String key) =>
      _findings(playerId, (keys) => keys.add(key));

  Future<bool> restoreFinding(String playerId, String key) =>
      _findings(playerId, (keys) => keys.remove(key));

  Future<bool> _findings(String playerId, void Function(Set<String>) edit) {
    final person = players.where((p) => p.id == playerId).firstOrNull;
    if (person == null) return Future.value(false);
    final keys = dismissedFindings(playerId);
    edit(keys);
    return save(
      person.edited({'dismissed_findings': keys.toList()}),
      expected: person,
    );
  }

  Future<bool> removeGroup(PlayerGroup group) =>
      _write('Remove ${group.name}', () => store.removeGroup(group));

  /// Match reliable IDs/accounts first, then an exact name. Fill only empty
  /// fields so roster import never erases prep notes or known identities.
  Future<bool> import(List<Player> incoming) async {
    final into = group;
    return _write('Import players', () async {
      final current = await store.read();
      final people = [...current.players];
      var target = into == null
          ? null
          : current.groups.where((g) => g.id == into.id).firstOrNull;
      for (final player in incoming) {
        final existing = matchingPlayer(people, player);
        final next = existing == null
            ? player
            : existing.edited({
                for (final e in player.fields.entries)
                  if (!{'id', 'created_at', 'updated_at'}.contains(e.key) &&
                      (existing.fields[e.key] == null ||
                          existing.fields[e.key] == ''))
                    e.key: e.value,
              });
        var linked = next;
        for (final key in ['aliases', 'pgn_files', 'game_sets']) {
          linked = linked.withStrings(key, player.strings(key));
        }
        await store.savePlayer(linked, expected: existing);
        people.removeWhere((p) => p.id == next.id);
        people.add(linked);
        if (target != null) target = target.member(next.id);
      }
      if (target != null) {
        await store.saveGroup(
          target,
          expected: current.groups.firstWhere((g) => g.id == target!.id),
        );
      }
    });
  }

  void stopLookup() {
    _stopLookup = true;
  }

  Future<void> updateRatings() async {
    if (lookingUp || lookupRating == null) return;
    final people = visible.where((p) => p.text('uscf_id').isNotEmpty).toList();
    if (people.isEmpty) {
      lookupStatus = 'Add a US Chess ID to a player first.';
      changed();
      return;
    }
    lookingUp = true;
    _stopLookup = false;
    var updated = 0, missed = 0;
    for (final (i, person) in people.indexed) {
      if (_disposed || _stopLookup) break;
      lookupStatus = 'Looking up ${person.name} · ${i + 1} / ${people.length}';
      changed();
      try {
        final uscfId = person.text('uscf_id');
        final result = await lookupRating!(uscfId);
        if (_disposed || _stopLookup) break;
        if (result.rating == null) {
          missed++;
          continue;
        }
        // The row as it is now: the user may have edited it meanwhile.
        final latest = players.where((p) => p.id == person.id).firstOrNull;
        if (latest == null ||
            latest.text('uscf_id') != uscfId ||
            !await save(
              latest.edited({'rating': result.rating}),
              expected: latest,
            )) {
          if (needsRetry) break;
          missed++;
          continue;
        }
        updated++;
      } on Object catch (error) {
        log.w('look up a US Chess rating', error);
        missed++;
      }
    }
    lookingUp = false;
    lookupStatus = '$updated ratings updated · $missed unavailable';
    changed();
  }

  @override
  void dispose() {
    _disposed = true;
    notes.dispose();
    super.dispose();
  }
}
