import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/game_text.dart' show PgnHeader, PgnTag;
import '../../chess/pgn/pgn_reader.dart';
import '../../chess/tactics/analyzed_games.dart' show isAnalyzed;
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/game_ids.dart' as game_ids show namesIn;
import '../../chess/tactics/mining.dart';
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/puzzle.dart' show PuzzleNote;
import '../../chess/tactics/reviewed_game.dart';
import '../../chess/tactics/right_answers.dart';
import '../../diagnostics/log.dart';
import '../../engines/engine.dart';
import '../../engines/engine_line.dart';
import '../../engines/engine_supervisor.dart';
import '../../engines/right_answers_check.dart';
import '../../net/recent_games.dart';
import '../../storage/my_accounts.dart';
import '../../storage/my_games_files.dart';
import '../../storage/pending_writes.dart';
import '../../storage/settings_store.dart';
import '../../workspace/analysis/engine_jobs.dart';
import 'games_download.dart';
import 'pgn_files.dart';
import 'set_additions.dart';

/// Where the review of the user's games stands. `my_games_words.dart` has
/// the one line the screen shows for each.
sealed class MyGamesStatus {
  const MyGamesStatus();
}

final class MyGamesIdle extends MyGamesStatus {
  const MyGamesIdle();
}

final class MyGamesDownloading extends MyGamesStatus {
  const MyGamesDownloading({this.pausing = false, this.progress = ''});

  /// How far the site is, in its own words: `340 games downloaded`.
  final String progress;

  /// Pause was pressed: the review stops once the games are in.
  final bool pausing;
}

/// What a download did not bring: the sites it did not happen for, so their
/// saved games stood in, and what of a site's games could not be read. The
/// next download asks for both again.
final class GamesMissed {
  const GamesMissed({this.notReached = const {}, this.unread = const {}});

  final Set<GameSite> notReached;
  final Map<GameSite, List<String>> unread;
}

/// [done] of [total] games are reviewed, and [added] puzzles are in the
/// set.
final class MyGamesReviewing extends MyGamesStatus {
  const MyGamesReviewing({
    required this.done,
    required this.total,
    this.added = 0,
    this.pausing = false,
    this.missed = const GamesMissed(),
  });

  final int done;
  final int total;
  final int added;

  /// Pause was pressed: the review stops after the game being looked at.
  final bool pausing;
  final GamesMissed missed;
}

final class MyGamesPaused extends MyGamesStatus {
  const MyGamesPaused({
    required this.left,
    this.added = 0,
    this.missed = const GamesMissed(),
  });

  final int left;
  final int added;
  final GamesMissed missed;
}

final class MyGamesDone extends MyGamesStatus {
  const MyGamesDone({
    required this.reviewed,
    this.added = 0,
    this.hidden = 0,
    this.older = 0,
    this.missed = const GamesMissed(),
  });

  final int reviewed;
  final int added;

  /// How many of those puzzles the list's filters leave out.
  final int hidden;

  /// How many saved games of the chosen time controls no review has done.
  final int older;
  final GamesMissed missed;
}

/// No games came down and none are saved for the accounts that failed.
final class MyGamesNotDownloaded extends MyGamesStatus {
  const MyGamesNotDownloaded(this.problems);

  final Map<GameSite, GamesNotFetched> problems;
}

enum MyGamesProblem {
  noAccounts,
  engine,
  setUnreadable,
  notSaved,

  /// Another engine job has the machine; the detail says which.
  busy,
}

/// The review stopped. Games not reviewed yet stay queued: start carries on.
final class MyGamesFailed extends MyGamesStatus {
  const MyGamesFailed(this.problem, {this.detail = '', this.added = 0});

  final MyGamesProblem problem;

  /// For the log and the end of the line.
  final String detail;
  final int added;
}

/// Starts the engine a review runs on; the review quits it when it is over.
typedef ReviewEngine = Future<EngineStart> Function();

/// The user's accounts and the review of their games: download the newest
/// games of each account, let Stockfish judge every move the user made in
/// them, and add their mistakes to the tactics set as puzzles.
///
/// One pausable job. Pause stops after the game being reviewed; start again
/// carries on with the games still queued, without downloading them again. A
/// game is marked done in the same write that adds its puzzles, so one cut off
/// half way is reviewed again next time, and one already done is never reviewed
/// twice. A site that cannot be reached is answered from the games saved on
/// this computer.
final class MyGames extends ChangeNotifier {
  MyGames({
    required AccountStore accounts,
    PendingWrites? pendingWrites,
    required this._sites,
    required this._cache,
    required SetAdditions set,
    required this._engine,
    this._jobs,
    required this._settings,
    this._now = DateTime.now,
    this.files,
  }) : pendingWrites = pendingWrites ?? set.pendingWrites,
       _store = accounts,
       _set = set;

  final PendingWrites pendingWrites;

  /// The user's own PGN files, where they can be added.
  final PgnFiles? files;

  /// The side the user had in the game [tags] describe, by their usernames;
  /// null when neither name is one of them, or both are.
  Side? sideIn(List<PgnHeader> tags) => {
    for (final account in _accounts.values) ?sideOf(tags, account.username),
  }.singleOrNull;

  /// Puts the mistakes a review marked in [games] into the puzzles, one
  /// write a game, as the review of the downloaded games does. [others] are
  /// the opponent's in a game of the user's: they become puzzles too, but
  /// are not counted as what the user did there. Answers how
  /// many puzzles were new, how many of those the list's filters hide, and
  /// what went wrong when a game was not saved.
  Future<({int added, int hidden, String? problem})> addReviewed(
    List<ReviewedMistakes> games, {
    Set<ReviewedMistakes> others = const {},
  }) async {
    var added = 0;
    final known = await _set.positions();
    for (final game in games) {
      switch (await _set.addAsked(game, counted: !others.contains(game))) {
        case Added(added: final more):
          added += more;
          _set.acknowledge(SetAdditions.askedKey(game));
        case NotAdded(:final reason):
          return (added: added, hidden: 0, problem: reason);
      }
    }
    final hidden = await _set.hidden(known);
    return (added: added, hidden: hidden, problem: null);
  }

  final SettingsStore _settings;
  final AccountStore _store;
  final List<RecentGames> _sites;
  List<RecentGames> get _sources => [..._sites, ?files];
  final GamesCache _cache;
  late final _games = GamesDownload(_cache, _now);
  final SetAdditions _set;
  final ReviewEngine _engine;

  /// The review is one of the heavy engine jobs: while another holds the
  /// machine the games stay queued.
  final EngineJobs? _jobs;

  /// When a download came down, for its note and the account's date.
  final DateTime Function() _now;

  Map<GameSite, Account> _accounts = const {};
  MyGamesStatus _status = const MyGamesIdle();
  List<QueuedGame> _queue = const [];

  /// The saved games left for another time when the queue was made, and the
  /// puzzles there were then.
  int _older = 0;
  Set<Fen>? _puzzlesBefore;

  /// Quits the engine of the review under way; null between reviews.
  Future<void> Function()? _quit;
  bool _disposed = false;
  int _accountSaves = 0;
  String? _accountProblem;

  /// Why the last username change was not saved, or null. The names are
  /// shown and used anyway; changing them again tries again.
  String? get accountProblem => _accountProblem;
  bool get savingAccounts => _accountSaves > 0;
  bool get accountsUnsettled => savingAccounts;

  /// The accounts with a username, and when each last downloaded.
  Map<GameSite, Account> get accounts => _accounts;

  MyGamesStatus get status => _status;

  bool get running =>
      _status is MyGamesDownloading || _status is MyGamesReviewing;

  /// How many puzzles this review has added so far.
  int get newPuzzles => switch (_status) {
    MyGamesReviewing(:final added) ||
    MyGamesPaused(:final added) ||
    MyGamesDone(:final added) ||
    MyGamesFailed(:final added) => added,
    _ => 0,
  };

  /// How many games are waiting for a start to carry on with.
  int get queued => _queue.length;

  /// The time controls of the games reviewed, kept in the settings.
  Set<GameSpeed> get speeds => _settings.value.myGameSpeeds;

  /// Reviews only games of [next] from now on; never none. Games a paused
  /// review left queued were picked by the old choice, so they are let go,
  /// as for a username change.
  void setSpeeds(Set<GameSpeed> next) {
    if (_disposed || running || next.isEmpty) return;
    unawaited(
      _settings.update(_settings.value.copyWith(myGameSpeeds: Set.of(next))),
    );
    _queue = const [];
    _status = const MyGamesIdle();
    notifyListeners();
  }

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
        _accounts = accounts;
      case AccountsUnavailable(:final detail):
        log.w('read the My games accounts', detail);
    }
    notifyListeners();
  }

  /// The names the user goes by in PGN files, apart by `;`.
  String get fileNames => _accounts[GameSite.pgn]?.username ?? '';

  /// Which of [players] the user is by the names they are known by: those
  /// names with the usernames among [players] beside them, or null when none
  /// of the players is them.
  String? namesIn(Iterable<String> players) {
    bool known(String names) =>
        players.any((name) => sideOf([PgnTag('White', name)], names) != null);
    final usernames = [
      for (final site in GameSite.online)
        if (_accounts[site]?.username case final name? when known(name)) name,
    ];
    if (usernames.isEmpty) return known(fileNames) ? fileNames : null;
    return usernames.fold<String>(fileNames, _with);
  }

  /// The names the user goes by in PGN files and [name].
  String namesWith(String name) => _with(fileNames, name);

  static String _with(String names, String name) {
    final had = game_ids.namesIn(names);
    return had.any((known) => known.toLowerCase() == name.toLowerCase())
        ? names
        : [...had, name].join('; ');
  }

  /// Adds the PGN file at [path], where the user goes by [names], and goes
  /// through their games in it. False when it was not kept.
  Future<bool> addFile(String path, {required String names}) async {
    final files = this.files;
    if (files == null || _disposed || running) return false;
    if (names != fileNames &&
        !await saveUsernames(
          lichess: _accounts[GameSite.lichess]?.username,
          chesscom: _accounts[GameSite.chesscom]?.username,
          names: names,
        )) {
      return false;
    }
    if (!await files.add(path) || _disposed) return false;
    _queue = const [];
    await start(only: GameSite.pgn);
    return true;
  }

  /// Takes the PGN files at [paths] off the list, and the games out of the
  /// user's that came from no other.
  Future<void> removeFiles(Set<String> paths) async {
    if (files == null || paths.isEmpty || _disposed || running) return;
    final gone = await files!.remove(paths);
    if (gone.isEmpty) return;
    await _cache.revise(GameSite.pgn, fileNames, gone: gone);
    if (_disposed) return;
    _queue = const [];
    _accounts = {..._accounts};
    notifyListeners();
  }

  /// Keeps both usernames; a blank one forgets that account. [names], when
  /// given, are the user's in PGN files. Nothing is downloaded, and games a
  /// paused review left queued are let go: they may be another account's.
  /// Answers whether all were kept.
  Future<bool> saveUsernames({
    String? lichess,
    String? chesscom,
    String? names,
  }) {
    if (_disposed || running) return Future.value(false);
    return pendingWrites.track(
      _store,
      _saveUsernames({
        GameSite.lichess: lichess?.trim() ?? '',
        GameSite.chesscom: chesscom?.trim() ?? '',
        GameSite.pgn: ?names?.trim(),
      }),
      label: 'Accounts',
      problem: (kept) => kept ? null : 'Usernames were not saved.',
      obligation: _store,
    );
  }

  Future<bool> _saveUsernames(Map<GameSite, String> names) async {
    _accountSaves++;
    if (!_disposed) notifyListeners();
    try {
      final settled = await _forgetWrongPlayer(names[GameSite.pgn]);
      if (!settled) names.remove(GameSite.pgn);
      final kept = await _writeUsernames(names) && settled;
      if (_disposed) return kept;
      _showUsernames(names);
      _accountProblem = kept ? null : 'Your account names could not be saved.';
      return kept;
    } finally {
      _accountSaves--;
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
        (await files?.players() ?? const {}).any(
          (name) => sideOf([PgnTag('White', name)], names) != null,
        );
    if (!known) return true;
    final problem = await _set.forget(wrong);
    if (problem != null) log.w('take out another player’s puzzles', problem);
    return problem == null;
  }

  Future<bool> _writeUsernames(Map<GameSite, String> names) async {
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

  void _showUsernames(Map<GameSite, String> names) {
    _accounts = {
      for (final site in GameSite.values)
        if (names[site] ?? _accounts[site]?.username case final name?
            when name.isNotEmpty)
          site: Account(
            name,
            downloaded: _accounts[site]?.username == name
                ? _accounts[site]?.downloaded
                : null,
          ),
    };
    if (!running) {
      _queue = const [];
      _status = const MyGamesIdle();
    }
  }

  /// Downloads and reviews, or carries on with the games a pause or a
  /// failure left queued. [only] one place's games, when given.
  Future<void> start({GameSite? only}) {
    if (_disposed || savingAccounts) return Future.value();
    return pendingWrites.track(this, _start(only), label: 'Game review');
  }

  Future<void> _start(GameSite? only) async {
    if (running) return;
    var (added, missed) = switch (_status) {
      MyGamesPaused(:final added, :final missed) => (added, missed),
      MyGamesFailed(:final added) => (added, const GamesMissed()),
      _ => (0, const GamesMissed()),
    };
    if (_queue.isNotEmpty) {
      _become(MyGamesReviewing(done: 0, total: _queue.length, added: added));
      final retried = await _retryCheckpoints(added);
      if (retried == null || _disposed) return;
      added = retried;
      if (!await _dropDone()) return;
      if (_queue.isEmpty) return _become(await _done(0, added, missed));
      return _review(missed, added);
    }
    final fetched = await _download(only);
    if (fetched != null) await _review(fetched, 0);
  }

  Future<MyGamesDone> _done(int reviewed, int added, GamesMissed missed) async {
    final before = _puzzlesBefore;
    return MyGamesDone(
      reviewed: reviewed,
      added: added,
      hidden: added == 0 || before == null ? 0 : await _set.hidden(before),
      older: _older,
      missed: missed,
    );
  }

  Future<int?> _retryCheckpoints(int added) async {
    while (_queue.isNotEmpty && _set.retained(_queue.first.id)) {
      final id = _queue.first.id;
      switch (await _set.retry(id)) {
        case Added(added: final more):
          added += more;
          _set.acknowledge(id);
          _queue = _queue.sublist(1);
        case NotAdded(:final reason):
          _become(
            MyGamesFailed(
              MyGamesProblem.notSaved,
              detail: reason,
              added: added,
            ),
          );
          return null;
        case null:
          return added;
      }
    }
    return added;
  }

  /// Stops after the game being reviewed, or once the games are in.
  void pause() {
    switch (_status) {
      case MyGamesDownloading():
        _become(const MyGamesDownloading(pausing: true));
      case final MyGamesReviewing r:
        _become(
          MyGamesReviewing(
            done: r.done,
            total: r.total,
            added: r.added,
            pausing: true,
            missed: r.missed,
          ),
        );
      default:
        break;
    }
  }

  bool get _pausing => switch (_status) {
    MyGamesDownloading(:final pausing) => pausing,
    MyGamesReviewing(:final pausing) => pausing,
    _ => false,
  };

  /// Fetches every account's games and queues the ones not reviewed yet.
  /// Answers the sites that were not reached when there is something to
  /// review now, or null when the job ends here.
  Future<GamesMissed?> _download(GameSite? only) async {
    await load();
    if (_accounts.isEmpty) {
      _become(const MyGamesFailed(MyGamesProblem.noAccounts));
      return null;
    }
    _become(const MyGamesDownloading());
    final done = await _set.analyzed();
    if (_disposed) return null;
    if (done == null) {
      _become(const MyGamesFailed(MyGamesProblem.setUnreadable));
      return null;
    }
    _puzzlesBefore = await _set.positions();
    _older = 0;
    var saved = false, came = false;
    final games = <QueuedGame>[];
    final fresh = <String>{}, waiting = <String>{};
    final replayed = <String, Side?>{};
    final last = (await _cache.notes.read()).fresh;
    final unread = <GameSite, List<String>>{};
    final problems = <GameSite, GamesNotFetched>{};
    final accounts = Map<GameSite, Account>.of(_accounts);
    for (final source in _sources) {
      final site = source.site;
      final account = accounts[site];
      if (account == null || (only != null && site != only)) continue;
      final found = await _games.from(
        source,
        account.username,
        speeds: speeds,
        done: done,
        fresh: last,
        progress: _progress,
      );
      if (found.began case final began?) {
        await _date(site, account.username, began);
      }
      if (_disposed) return null;
      games.addAll(found.games);
      came |= found.came;
      fresh.addAll(found.fresh);
      waiting.addAll(found.waiting);
      replayed.addAll({for (final id in found.replayed) id: null});
      _older += found.older;
      saved |= found.saved;
      if (found.unread.isNotEmpty) unread[site] = found.unread;
      if (found.failed case final failed?) problems[site] = failed;
    }
    // What came last stays marked until something else comes.
    if (fresh.isNotEmpty) {
      await _cache.notes.update((notes) => notes.copyWith(fresh: fresh));
      if (_disposed) return null;
    }
    // Who shows the games hears of them by the accounts.
    if (came) _accounts = {..._accounts};
    if (games.isEmpty && !saved && problems.isNotEmpty) {
      _become(MyGamesNotDownloaded(problems));
      return null;
    }
    if (await _set.forget(replayed) case final problem?) {
      log.w('review changed games again', problem);
    }
    if (_disposed) return null;
    _queue = _inOrder(games, waiting);
    if (!await _dropDone()) return null;
    final missed = GamesMissed(
      notReached: problems.keys.toSet(),
      unread: unread,
    );
    if (_queue.isEmpty) {
      _become(await _done(0, 0, missed));
      return null;
    }
    if (_pausing) {
      _become(MyGamesPaused(left: _queue.length, missed: missed));
      return null;
    }
    return missed;
  }

  /// The games to review: the ones [waiting], which just came in, whatever
  /// they came from, then the others, each newest first.
  static List<QueuedGame> _inOrder(
    List<QueuedGame> games,
    Set<String> waiting,
  ) {
    final placed = [
      for (final game in games)
        (game, '${waiting.contains(game.id) ? 1 : 0} ${playedAt(game.text)}'),
    ];
    mergeSort(placed, compare: (a, b) => b.$2.compareTo(a.$2));
    return [for (final (game, _) in placed) game];
  }

  /// Dates the account by the games that came in.
  Future<void> _date(GameSite site, String username, DateTime when) async {
    if (!await _store.setDownloaded(site, when, expectedUsername: username)) {
      return;
    }
    if (_accounts[site]?.username != username) return;
    _accounts = {..._accounts, site: Account(username, downloaded: when)};
  }

  void _progress(String words) {
    if (_status case MyGamesDownloading(:final pausing)) {
      _become(MyGamesDownloading(pausing: pausing, progress: words));
    }
  }

  /// Takes the games reviewed since they were queued off the queue, and any
  /// game with no id, which nothing could mark as done. False when the set
  /// could not be read, which ends the job.
  Future<bool> _dropDone() async {
    final done = await _set.analyzed();
    if (_disposed) return false;
    if (done == null) {
      _become(const MyGamesFailed(MyGamesProblem.setUnreadable));
      return false;
    }
    final seen = <String>{''};
    _queue = [
      for (final game in _queue)
        if (!isAnalyzed(done, game.id) && seen.add(game.id)) game,
    ];
    return true;
  }

  Future<void> _review(GamesMissed missed, int added) async {
    final total = _queue.length;
    _become(
      MyGamesReviewing(
        done: 0,
        total: total,
        added: added,
        pausing: _pausing,
        missed: missed,
      ),
    );
    final jobs = _jobs;
    if (jobs?.take(
          this,
          'reviewing your games',
          kind: EngineJobKind.gamesReview,
        ) ==
        false) {
      return _become(
        MyGamesFailed(
          MyGamesProblem.busy,
          detail: jobs!.blockingMessage,
          added: added,
        ),
      );
    }
    try {
      await _reviewOnEngine(total, added, missed);
    } finally {
      jobs?.release(this);
    }
  }

  Future<void> _reviewOnEngine(int total, int added, GamesMissed missed) async {
    final EngineStart start;
    try {
      start = await _engine();
    } on Object catch (error) {
      _become(
        MyGamesFailed(MyGamesProblem.engine, detail: '$error', added: added),
      );
      return;
    }
    if (_disposed) {
      if (start case Started(:final engine)) await _release(engine.quit);
      return;
    }
    switch (start) {
      case StartFailed(:final reason):
        _become(
          MyGamesFailed(MyGamesProblem.engine, detail: reason, added: added),
        );
      case Started(:final engine):
        Future<void>? stopping;
        Future<void> stop() => stopping ??= Future<void>.sync(engine.quit);
        _quit = stop;
        MyGamesStatus ended;
        try {
          ended = await _reviewQueue(engine, total, added, missed);
        } on Object catch (error) {
          ended = MyGamesFailed(
            MyGamesProblem.engine,
            detail: '$error',
            added: newPuzzles,
          );
        } finally {
          try {
            await stop();
          } on Object catch (error) {
            ended = MyGamesFailed(
              MyGamesProblem.engine,
              detail: 'Could not confirm the engine stopped: $error',
              added: newPuzzles,
            );
          } finally {
            _quit = null;
          }
        }
        if (!_disposed) _become(ended);
    }
  }

  /// Reviews the queued games one after another until they are all done, a
  /// pause is asked for or something fails; answers where that leaves it.
  Future<MyGamesStatus> _reviewQueue(
    Engine engine,
    int total,
    int added,
    GamesMissed missed,
  ) async {
    var done = 0;
    while (_queue.isNotEmpty && !_pausing) {
      final game = _queue.first;
      final found = await reviewGame(engine, game.text, game.username);
      if (_disposed) return _status;
      if (found == null) {
        return MyGamesFailed(
          MyGamesProblem.engine,
          detail: 'The engine stopped answering',
          added: added,
        );
      }
      switch (await _set.add(game.id, found.puzzles, counts: found.counts)) {
        case NotAdded(:final reason):
          return MyGamesFailed(
            MyGamesProblem.notSaved,
            detail: reason,
            added: added,
          );
        case Added(added: final more):
          added += more;
          _set.acknowledge(game.id);
      }
      _queue = _queue.sublist(1);
      done++;
      _become(
        MyGamesReviewing(
          done: done,
          total: total,
          added: added,
          pausing: _pausing,
          missed: missed,
        ),
      );
    }
    return _queue.isEmpty
        ? await _done(done, added, missed)
        : MyGamesPaused(left: _queue.length, added: added, missed: missed);
  }

  void _become(MyGamesStatus status) {
    if (_disposed) return;
    _status = status;
    notifyListeners();
  }

  /// A disposed view cannot display a stop failure, but must still consume it.
  /// The supervisor retains native process ownership through confirmed exit.
  Future<void> _release(Future<void> Function() stop) async {
    try {
      await stop();
    } on Object catch (error) {
      log.w('stop the tactics review engine', error.runtimeType);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_quit case final stop?) unawaited(_release(stop));
    super.dispose();
  }
}

/// The depth every move is judged at, fixed so the same game always gives
/// the same puzzles.
const reviewDepth = 15;

/// What the engine's pass over one game found: the puzzles its mistakes
/// make, and how many moves of each kind it marked — null for a game that
/// was not the user's to judge.
typedef GameReview = ({List<MinedPuzzle> puzzles, MistakeCounts? counts});

/// The engine's pass over one of the user's games: the position before each
/// of their moves, and the one after it unless they played the engine's own
/// choice. Answers the puzzles and the counts; nothing for a game that is
/// not theirs, not standard chess or not readable; and null when the engine
/// stopped answering part way — the game is then not done, and is looked at
/// again next time.
Future<GameReview?> reviewGame(
  Engine engine,
  String gameText,
  String username,
) async {
  final read = readGame(gameText);
  final tree = read.tree;
  final side = sideOf(read.tags, username);
  if (tree == null || side == null || !isStandardChess(read.tags)) {
    return (puzzles: const <MinedPuzzle>[], counts: null);
  }
  final game = SourceGame.of(read.tags, tree, gameIdIn(gameText));
  final found = <MinedPuzzle>[];
  var counts = const MistakeCounts();
  for (final move in movesBy(tree, side)) {
    final over = isOver(move.after);
    if (over && !isDraw(move.after)) continue;
    final before = await verdictAt(engine, move.before, depth: reviewDepth);
    if (before == null) return null;
    if (playedBest(move, before)) continue;
    final after = over
        ? const Verdict()
        : await verdictAt(engine, move.after, depth: reviewDepth);
    if (after == null) return null;
    final kind = judge(before, after);
    if (kind == null) continue;
    counts = counts.plus(kind);
    final puzzle = minedFrom(move, before, after, game);
    if (puzzle == null) continue;
    final right = await findRightAnswers(
      engine,
      puzzle.fen,
      puzzle.answer,
      mate: missedMate(PuzzleNote.parse(puzzle.note)),
      upTo: mostAnswers,
    );
    if (right == null) return null;
    // Where almost anything was better there is no move to find, and where
    // the closer look says the move played was as good, nothing was missed.
    final first = right.first;
    if (first.length <= mostAnswers && !first.contains(puzzle.played)) {
      found.add(puzzle.answeredBy(right));
    }
  }
  return (puzzles: found, counts: counts);
}

/// One fixed-depth search of [fen]: the last best line the engine reported,
/// or null when it reached neither [depth] nor a mate — an engine that died
/// or was quit under the review.
Future<Verdict?> verdictAt(Engine engine, Fen fen, {required int depth}) async {
  EngineLine? last;
  try {
    final search = engine.analyse(fen, multiPv: 1, depth: depth);
    await for (final line in search.lines) {
      if (line.multiPv == 1) last = line;
    }
  } on EngineFailure {
    return null;
  }
  if (last == null) return null;
  if (last.depth < depth && last.score is! MateIn && last.pv.isNotEmpty) {
    return null;
  }
  return switch (last.score) {
    Centipawns(:final value) => Verdict(cp: value, pv: last.pv),
    MateIn(:final moves) => Verdict(mate: moves, pv: last.pv),
  };
}
