import 'dart:async';

import '../../chess/players/player.dart';
import '../../diagnostics/log.dart';
import '../../storage/disk_problems.dart';
import '../../storage/pending_writes.dart';
import '../../storage/player_files.dart';
import 'players.dart';

/// The notes on people as they are typed: kept here from the first letter,
/// and in the directory once the typing rests. Closing the app waits for
/// them.
///
/// Notes that could not be saved stay, and [problem] says so until they are:
/// the next word typed tries again, and so does [save].
final class PersonNotes {
  PersonNotes(this._players, {this.delay = const Duration(milliseconds: 600)});

  final Players _players;

  /// How long the typing rests before it is written.
  final Duration delay;

  /// By person, what is not in the directory yet, and what the directory had
  /// when the typing began.
  final _typed = <String, String>{};
  final _before = <String, String>{};
  final _failed = <String, PendingObligation<void>>{};
  Timer? _timer;

  /// What closing waits for while the typing rests.
  Completer<void>? _owed;
  Future<void>? _writing;
  bool _disposed = false;

  /// What could not be saved, or null.
  String? problem;

  /// The notes on [player], with what is typed and not saved yet.
  String of(Player player) => _typed[player.id] ?? player.text('notes');

  void type(Player player, String text) {
    if (_disposed || text == of(player)) return;
    _before.putIfAbsent(player.id, () => player.text('notes'));
    _typed[player.id] = text;
    if (_owed == null) {
      final owed = _owed = Completer<void>();
      _players.pending.watch(this, owed.future);
    }
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(save()));
  }

  /// Writes what is typed now, after what is on its way already.
  Future<void> save() {
    _timer?.cancel();
    _timer = null;
    final before = _writing;
    final run = before == null ? _save() : before.then((_) => _save());
    late final Future<void> ended;
    ended = run.whenComplete(() {
      if (identical(_writing, ended)) _writing = null;
    });
    return _writing = ended;
  }

  Future<void> _save() async {
    final owed = _owed;
    _owed = null;
    // Nothing to write is nothing to tell: a box going away asks for this.
    if (_typed.isEmpty) return owed?.complete();
    for (final id in _typed.keys.toList()) {
      await _keep(id);
    }
    problem = _failed.isEmpty ? null : problem;
    owed?.complete();
    _players.changed();
  }

  Future<void> _keep(String id) async {
    final name = _players.withId(id)?.name;
    final saving =
        _failed.remove(id) ??
        _players.pending.accept<void>(
          resource: this,
          label: 'Notes on ${name ?? 'a player'}',
          work: () => _players.inTurn(() => _write(id)),
          problem: (_) => null,
        );
    try {
      await saving.run();
    } on Object catch (e) {
      log.w('save notes', e);
      _failed[id] = saving;
      problem = failedBecause('The notes on $name are not saved.', e);
    }
  }

  /// Puts what is typed about the person [id] on their row as it is now, so
  /// that nothing written to the rest of it meanwhile is undone. Notes that
  /// somebody else wrote there since the typing began stay, over the typed.
  Future<void> _write(String id) async {
    final row = (await _players.store.read()).players
        .where((player) => player.id == id)
        .firstOrNull;
    if (row == null) {
      // Removed here, they take their notes with them.
      if (_players.withId(id) == null) return _done(id, _typed[id]);
      throw const PlayerConflict('This player is not in people.json.');
    }
    final typed = _typed[id];
    if (typed == null) return;
    final others = row.text('notes');
    final kept = others.isEmpty || others == _before[id] || others == typed
        ? typed
        : '$others\n\n$typed';
    if (kept != others) {
      final next = row.edited({'notes': kept});
      await _players.store.savePlayer(next, expected: row);
      _players.replace(next);
    } else {
      _players.replace(row);
    }
    _done(id, typed, kept: kept);
  }

  /// [written] of [id] is in the directory, as [kept]; what was typed since
  /// waits for its own write, over what it has not seen.
  void _done(String id, String? written, {String? kept}) {
    if (_typed[id] == written) {
      _typed.remove(id);
      _before.remove(id);
    } else if (kept != null) {
      _before[id] = kept;
      if (kept != written) {
        final others = kept.substring(0, kept.length - written!.length);
        _typed[id] = '$others${_typed[id]}';
      }
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _owed?.complete();
    _owed = null;
  }
}
