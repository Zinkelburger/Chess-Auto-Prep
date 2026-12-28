// The notes on a person as they are typed: written once the typing rests,
// never over what somebody else wrote meanwhile, kept through a write that
// failed until they are saved, and waited for as the app closes.
import 'dart:async';

import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/person_notes.dart';
import 'package:chess_auto_prep/features/players/players.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/storage/player_files.dart';
import 'package:flutter_test/flutter_test.dart';

/// A directory in memory that refuses a row changed since it was read, as the
/// file does, and can fail or hold a write.
final class _Store implements PlayerStore {
  final _inner = MemoryPlayers();
  Object? fails;
  Completer<void>? held;
  int writes = 0;

  @override
  Future<PlayerDirectory> read() => _inner.read();
  @override
  Future<void> savePlayer(Player player, {Player? expected}) async {
    await held?.future;
    if (fails case final thrown?) throw thrown;
    if (expected != null && !identical(_inner.players[player.id], expected)) {
      throw const PlayerConflict('changed');
    }
    writes++;
    await _inner.savePlayer(player, expected: expected);
  }

  @override
  Future<void> saveGroup(PlayerGroup group, {PlayerGroup? expected}) =>
      _inner.saveGroup(group, expected: expected);
  @override
  Future<void> removePlayer(Player player) => _inner.removePlayer(player);
  @override
  Future<void> removeGroup(PlayerGroup group) => _inner.removeGroup(group);

  /// As another window or an agent writes it, unseen by the owner.
  void elsewhere(Player player) => _inner.players[player.id] = player;
  Player row(String id) => _inner.players[id]!;
}

void main() {
  late _Store store;
  late PendingWrites pending;
  late Players players;
  late Player alex;

  setUp(() async {
    store = _Store();
    pending = PendingWrites();
    players = Players(store, pending);
    alex = Player.create('Alex').edited({'notes': 'Old'});
    await players.save(alex);
    store.writes = 0;
  });
  tearDown(() => players.dispose());

  PersonNotes notes() => players.notes;
  String kept() => store.row(alex.id).text('notes');

  test('are written once, when the typing rests', () async {
    final quick = PersonNotes(players, delay: const Duration(milliseconds: 5));
    addTearDown(quick.dispose);
    for (final text in ['P', 'Pl', 'Plays e4']) {
      quick.type(alex, text);
      expect(quick.of(alex), text, reason: 'the box keeps what is typed');
    }
    expect(store.writes, 0);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(store.writes, 1);
    expect(kept(), 'Plays e4');
    expect(players.withId(alex.id)!.text('notes'), 'Plays e4');
  });

  test('closing the app waits for what is typed and not written yet', () async {
    final quick = PersonNotes(players, delay: const Duration(milliseconds: 5));
    addTearDown(quick.dispose);
    quick.type(alex, 'Plays e4');
    expect(await pending.settle(), isNull);
    expect(kept(), 'Plays e4');
  });

  test('typed on one person and then another are each kept', () async {
    final bea = Player.create('Bea');
    await players.save(bea);
    notes().type(alex, 'One');
    notes().type(bea, 'Two');
    await notes().save();
    expect(kept(), 'One');
    expect(store.row(bea.id).text('notes'), 'Two');
  });

  test('typed while they are being written are written after', () async {
    final gate = store.held = Completer<void>();
    notes().type(alex, 'One');
    final first = notes().save();
    await pumpEventQueue();
    notes().type(alex, 'One two');
    store.held = null;
    gate.complete();
    await first;
    expect(kept(), 'One');
    expect(notes().of(alex), 'One two');
    await notes().save();
    expect(kept(), 'One two');
  });

  test(
    'typed back to what is being written leave nothing to wait for',
    () async {
      final gate = store.held = Completer<void>();
      notes().type(alex, 'One');
      final first = notes().save();
      await pumpEventQueue();
      notes().type(alex, 'One two');
      notes().type(alex, 'One');
      store.held = null;
      gate.complete();
      await first;
      await notes().save();
      expect(kept(), 'One');
      expect(await pending.settle(), isNull);
    },
  );

  test('that could not be saved stay, are said, and are saved again', () async {
    store.fails = StateError('disk full');
    notes().type(alex, 'Plays e4');
    await notes().save();
    expect(notes().problem, startsWith('The notes on Alex are not saved.'));
    expect(notes().of(alex), 'Plays e4');
    expect(await pending.settle(), contains('Notes on Alex'));

    // Other saves go on: notes never hold them back.
    store.fails = null;
    expect(players.needsRetry, isFalse);
    await notes().save();
    expect(notes().problem, isNull);
    expect(kept(), 'Plays e4');
    expect(await pending.settle(), isNull);
  });

  test('typing on after a failure saves all of it', () async {
    store.fails = StateError('disk full');
    notes().type(alex, 'One');
    await notes().save();
    store.fails = null;
    notes().type(alex, 'One two');
    await notes().save();
    expect(kept(), 'One two');
    expect(notes().problem, isNull);
    expect(await pending.settle(), isNull);
  });

  test(
    'go on the row as it is now, undoing nothing written meanwhile',
    () async {
      notes().type(alex, 'Plays e4');
      store.elsewhere(alex.edited({'rating': 1850}));
      await notes().save();
      expect(kept(), 'Plays e4');
      expect(store.row(alex.id).text('rating'), '1850');
      expect(players.withId(alex.id)!.text('rating'), '1850');
    },
  );

  test('somebody else wrote meanwhile stay, over the typed', () async {
    notes().type(alex, 'Plays e4');
    store.elsewhere(alex.edited({'notes': 'Theirs'}));
    await notes().save();
    expect(kept(), 'Theirs\n\nPlays e4');
    expect(notes().of(players.withId(alex.id)!), 'Theirs\n\nPlays e4');
  });

  test('of a person removed go with them', () async {
    notes().type(alex, 'Plays e4');
    await players.remove(alex);
    await notes().save();
    expect((await store.read()).players, isEmpty);
    expect(notes().problem, isNull);
    expect(await pending.settle(), isNull);
  });

  test('saved by themselves do not refuse an edit begun before them', () async {
    final begun = players.withId(alex.id)!;
    notes().type(alex, 'Plays e4');
    await notes().save();
    expect(
      await players.save(begun.edited({'rating': 1850}), expected: begun),
      isTrue,
    );
    expect(kept(), 'Plays e4');
    expect(store.row(alex.id).text('rating'), '1850');
  });

  test('do not let an edit through that something else overtook', () async {
    final begun = players.withId(alex.id)!;
    store.elsewhere(alex.edited({'rating': 1700}));
    notes().type(alex, 'Plays e4');
    await notes().save();
    expect(
      await players.save(begun.edited({'rating': 1850}), expected: begun),
      isFalse,
    );
    expect(store.row(alex.id).text('rating'), '1700');
  });
}
