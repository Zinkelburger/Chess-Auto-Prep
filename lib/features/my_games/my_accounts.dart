import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/pgn/game_text.dart' show PgnHeader, PgnTag;
import '../../chess/pgn/pgn_reader.dart';
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/own_side.dart';
import '../../chess/tactics/own_side.dart' as own_side show namesIn;
import '../../diagnostics/log.dart';
import '../../storage/my_accounts.dart';
import '../../storage/my_games_files.dart';
import '../../storage/pending_writes.dart';
import 'pgn_files.dart';
import 'set_additions.dart';

/// Who the user is: their username on each site and the names they go by in
/// PGN files. Tells which side of a game is theirs, and keeps what they type.
final class MyAccounts extends ChangeNotifier {
  MyAccounts({
    required this._store,
    required this._pendingWrites,
    required this._cache,
    required this._set,
    required this._files,
  });

  final AccountStore _store;
  final PendingWrites _pendingWrites;
  final GamesCache _cache;
  final SetAdditions _set;
  final PgnFiles? _files;

  Map<GameSite, Account> _bySite = const {};
  int _saves = 0;
  String? _problem;
  bool _disposed = false;

  /// The accounts with a username, and when each last downloaded. A new map
  /// whenever they are read or change.
  Map<GameSite, Account> get bySite => _bySite;
  Account? operator [](GameSite site) => _bySite[site];
  bool get isEmpty => _bySite.isEmpty;
  bool get isNotEmpty => _bySite.isNotEmpty;

  /// Why the last username change was not saved, or null. The names are
  /// shown and used anyway; changing them again tries again.
  String? get problem => _problem;
  bool get saving => _saves > 0;

  /// The side the user had in the game [tags] describe, by their usernames;
  /// null when neither name is one of them, or both are.
  Side? sideIn(List<PgnHeader> tags) => {
    for (final account in _bySite.values) ?sideOf(tags, account.username),
  }.singleOrNull;

  /// Reads the saved usernames. Preferences that cannot be read keep the
  /// names already shown, and the log says why.
  Future<void> load() async {
    if (_disposed) return;
    AccountsRead read;
    try {
      read = await _store.snapshot();
    } on Object catch (error) {
      read = AccountsUnavailable('$error');
    }
    if (_disposed) return;
    switch (read) {
      case AccountsSnapshot(:final accounts):
        _bySite = accounts;
      case AccountsUnavailable(:final detail):
        log.w('read the My games accounts', detail);
    }
    notifyListeners();
  }

  /// The names the user goes by in PGN files, apart by `;`.
  String get fileNames => _bySite[GameSite.pgn]?.username ?? '';

  /// Which of [players] the user is by the names they are known by: those
  /// names with the usernames among [players] beside them, or null when none
  /// of the players is them.
  String? namesIn(Iterable<String> players) {
    bool known(String names) =>
        players.any((name) => sideOf([PgnTag('White', name)], names) != null);
    final usernames = [
      for (final site in GameSite.online)
        if (_bySite[site]?.username case final name? when known(name)) name,
    ];
    if (usernames.isEmpty) return known(fileNames) ? fileNames : null;
    return usernames.fold<String>(fileNames, _with);
  }

  /// The names the user goes by in PGN files and [name].
  String namesWith(String name) => _with(fileNames, name);

  static String _with(String names, String name) {
    final had = own_side.namesIn(names);
    return had.any((known) => known.toLowerCase() == name.toLowerCase())
        ? names
        : [...had, name].join('; ');
  }

  /// Keeps both usernames; a blank one forgets that account. [names], when
  /// given, are the user's in PGN files. Answers whether all were kept.
  /// Asked through `MyGames.saveUsernames`, which refuses while a review goes
  /// by them.
  Future<bool> save({String? lichess, String? chesscom, String? names}) =>
      _pendingWrites.track(
        _store,
        _save({
          GameSite.lichess: lichess?.trim() ?? '',
          GameSite.chesscom: chesscom?.trim() ?? '',
          GameSite.pgn: ?names?.trim(),
        }),
        label: 'Accounts',
        problem: (kept) => kept ? null : 'Usernames were not saved.',
        obligation: _store,
      );

  Future<bool> _save(Map<GameSite, String> names) async {
    _saves++;
    if (!_disposed) notifyListeners();
    try {
      final settled = await _forgetWrongPlayer(names[GameSite.pgn]);
      if (!settled) names.remove(GameSite.pgn);
      final kept = await _write(names) && settled;
      if (_disposed) return kept;
      _show(names);
      _problem = kept ? null : 'Your account names could not be saved.';
      return kept;
    } finally {
      _saves--;
      if (!_disposed) notifyListeners();
    }
  }

  /// Puts right what was found under another player's name before the user
  /// goes by [names] in their files: a saved game where they have another
  /// side now, or are neither player, has not been reviewed for them, and
  /// its puzzles were somebody else's mistakes. [names] that nobody in the
  /// files goes by are a slip, and take nothing away. False when the puzzles
  /// could not be changed.
  Future<bool> _forgetWrongPlayer(String? names) async {
    final before = fileNames;
    if (names == null || names.isEmpty || before.isEmpty || names == before) {
      return true;
    }
    final wrong = <String, Side?>{};
    var known = false;
    for (final game
        in await _cache.all(GameSite.pgn, names) ?? const <String>[]) {
      final tags = readHeaders(game);
      final now = sideOf(tags, names);
      known |= now != null;
      if (sideOf(tags, before) case final was? when was != now) {
        wrong[gameIdIn(game)] = was;
      }
    }
    if (wrong.isEmpty) return true;
    known =
        known ||
        (await _files?.players() ?? const {}).any(
          (name) => sideOf([PgnTag('White', name)], names) != null,
        );
    if (!known) return true;
    final problem = await _set.forget(wrong);
    if (problem != null) log.w('take out another player’s puzzles', problem);
    return problem == null;
  }

  Future<bool> _write(Map<GameSite, String> names) async {
    try {
      var kept = true;
      for (final MapEntry(key: site, value: name) in names.entries) {
        kept &= await _store.setUsername(site, name);
      }
      return kept;
    } on Object catch (error) {
      log.w('save the My games usernames', error);
      return false;
    }
  }

  void _show(Map<GameSite, String> names) {
    _bySite = {
      for (final site in GameSite.values)
        if (names[site] ?? _bySite[site]?.username case final name?
            when name.isNotEmpty)
          site: Account(
            name,
            downloaded: _bySite[site]?.username == name
                ? _bySite[site]?.downloaded
                : null,
          ),
    };
  }

  /// Dates the account by the games that came in.
  Future<void> date(GameSite site, String username, DateTime when) async {
    if (!await _store.setDownloaded(site, when, expectedUsername: username)) {
      return;
    }
    if (_bySite[site]?.username != username) return;
    _bySite = {..._bySite, site: Account(username, downloaded: when)};
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
