import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/tactics/analyzed_games.dart' show isAnalyzed;
import '../../chess/tactics/game_headers.dart';
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/time_class.dart';
import '../../diagnostics/log.dart';
import '../../engines/engine.dart';
import '../../engines/engine_supervisor.dart';
import '../../net/recent_games.dart';
import '../../storage/my_accounts.dart';
import '../../storage/my_games_files.dart';
import '../../storage/pending_writes.dart';
import '../../storage/settings_store.dart';
import '../../workspace/analysis/engine_jobs.dart';
import 'engine_pass.dart';
import 'games_download.dart';
import 'my_accounts.dart';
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
    this.reviewed = 0,
    this.added = 0,
    this.missed = const GamesMissed(),
  });

  final int left;

  /// How many games were reviewed since they were downloaded.
  final int reviewed;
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
  const MyGamesFailed(
    this.problem, {
    this.detail = '',
    this.reviewed = 0,
    this.added = 0,
    this.missed = const GamesMissed(),
  });

  final MyGamesProblem problem;

  /// For the log and the end of the line.
  final String detail;

  /// How many games were reviewed since they were downloaded.
  final int reviewed;
  final int added;
  final GamesMissed missed;
}

/// Starts the engine a review runs on; the review quits it when it is over.
typedef ReviewEngine = Future<EngineStart> Function();

/// The review of the user's games: download the newest games of each of their
/// [accounts], let Stockfish judge every move the user made in them, and add
/// their mistakes to the tactics set as puzzles.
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
       _set = set {
    this.accounts = MyAccounts(
      store: accounts,
      pendingWrites: this.pendingWrites,
      cache: _cache,
      set: set,
      files: files,
    )..addListener(notifyListeners);
  }

  final PendingWrites pendingWrites;

  /// Whose games these are. Their changes are heard from here too.
  late final MyAccounts accounts;

  /// The user's own PGN files, where they can be added.
  final PgnFiles? files;

  final SettingsStore _settings;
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

  MyGamesStatus _status = const MyGamesIdle();
  List<QueuedGame> _queue = const [];

  /// The saved games left for another time when the queue was made, and the
  /// puzzles there were then.
  int _older = 0;
  Set<Fen>? _puzzlesBefore;

  /// Quits the engine of the review under way; null between reviews.
  Future<void> Function()? _quit;
  bool _disposed = false;

  /// Goes up when games came in or were taken away, for whoever shows them.
  int get gamesRevision => _gamesRevision;
  int _gamesRevision = 0;

  MyGamesStatus get status => _status;

  /// A download or a review is under way.
  bool get running =>
      _status is MyGamesDownloading || _status is MyGamesReviewing;

  /// The review, or a file being added or taken away, has the games: nothing
  /// else about them or the accounts starts meanwhile.
  bool _claimed = false;

  /// Whether nothing can be started now: a job has the games or a username is
  /// being saved.
  bool get busy => _claimed || accounts.saving;

  /// Runs [work] with the games claimed for it from this very call, before
  /// anything is waited for; [refused] when something else has them.
  Future<T> _claim<T>(T refused, Future<T> Function() work) async {
    if (_disposed || busy) return refused;
    _claimed = true;
    notifyListeners();
    try {
      return await work();
    } finally {
      _claimed = false;
      if (!_disposed) notifyListeners();
    }
  }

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
    if (_disposed || _claimed || next.isEmpty) return;
    unawaited(
      _settings.update(_settings.value.copyWith(myGameSpeeds: Set.of(next))),
    );
    _queue = const [];
    _status = const MyGamesIdle();
    notifyListeners();
  }

  /// Adds the PGN file at [path], where the user goes by [names], and goes
  /// through their games in it. False when it was not kept.
  Future<bool> addFile(String path, {required String names}) =>
      _claim(false, () async {
        final files = this.files;
        if (files == null) return false;
        if (names != accounts.fileNames &&
            !await _keepUsernames(
              lichess: accounts[GameSite.lichess]?.username,
              chesscom: accounts[GameSite.chesscom]?.username,
              names: names,
            )) {
          return false;
        }
        if (!await files.add(path) || _disposed) return false;
        _queue = const [];
        await _track(GameSite.pgn);
        return true;
      });

  /// Takes the PGN files at [paths] off the list, and the games out of the
  /// user's that came from no other. False when that was not kept, and the
  /// files and their games are as they were.
  Future<bool> removeFiles(Set<String> paths) async {
    final files = this.files;
    if (files == null || paths.isEmpty) return true;
    return _claim(false, () async {
      final gone = await files.remove(paths);
      if (gone == null) return false;
      if (gone.isEmpty || _disposed) return true;
      _queue = const [];
      _gamesRevision++;
      notifyListeners();
      return true;
    });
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
    if (_disposed || _claimed) return Future.value(false);
    return _keepUsernames(lichess: lichess, chesscom: chesscom, names: names);
  }

  Future<bool> _keepUsernames({
    required String? lichess,
    required String? chesscom,
    required String? names,
  }) {
    _queue = const [];
    _status = const MyGamesIdle();
    return accounts.save(lichess: lichess, chesscom: chesscom, names: names);
  }

  /// Downloads and reviews, or carries on with the games a pause or a
  /// failure left queued. [only] one place's games, when given.
  Future<void> start({GameSite? only}) => _claim(null, () => _track(only));

  Future<void> _track(GameSite? only) =>
      pendingWrites.track(this, _start(only), label: 'Game review');

  Future<void> _start(GameSite? only) async {
    if (_queue.isEmpty) {
      final missed = await _download(only);
      if (missed != null) await _review(_Run(missed: missed));
      return;
    }
    final run = switch (_status) {
      MyGamesPaused(:final reviewed, :final added, :final missed) ||
      MyGamesFailed(
        :final reviewed,
        :final added,
        :final missed,
      ) => _Run(before: reviewed, added: added, missed: missed),
      _ => _Run(),
    }..total = _queue.length;
    _become(run.reviewing());
    if (!await _retryCheckpoints(run) || !await _dropDone()) return;
    if (_queue.isEmpty) return _become(await _done(run));
    await _review(run);
  }

  Future<MyGamesDone> _done(_Run run) async {
    final before = _puzzlesBefore;
    return MyGamesDone(
      reviewed: run.reviewed,
      added: run.added,
      hidden: run.added == 0 || before == null ? 0 : await _set.hidden(before),
      older: _older,
      missed: run.missed,
    );
  }

  /// Tries again the games already reviewed whose puzzles were not saved.
  /// False when one still is not, which ends the job.
  Future<bool> _retryCheckpoints(_Run run) async {
    while (_queue.isNotEmpty && _set.retained(_queue.first.id)) {
      final id = _queue.first.id;
      switch (await _set.retry(id)) {
        case Added(:final added):
          run.before++;
          run.added += added;
          _set.acknowledge(id);
          _queue = _queue.sublist(1);
        case NotAdded(:final reason):
          _become(run.failed(MyGamesProblem.notSaved, reason));
          return false;
        case null:
          return !_disposed;
      }
    }
    return !_disposed;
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
    await accounts.load();
    if (_disposed) return null;
    if (accounts.isEmpty) {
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
    final bySite = accounts.bySite;
    for (final source in _sources) {
      final site = source.site;
      final account = bySite[site];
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
        await accounts.date(site, account.username, began);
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
    if (came) _gamesRevision++;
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
      _become(await _done(_Run(missed: missed)));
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

  Future<void> _review(_Run run) async {
    run.total = _queue.length;
    _become(run.reviewing(pausing: _pausing));
    final jobs = _jobs;
    if (jobs?.take(
          this,
          'reviewing your games',
          kind: EngineJobKind.gamesReview,
        ) ==
        false) {
      return _become(run.failed(MyGamesProblem.busy, jobs!.blockingMessage));
    }
    try {
      await _reviewOnEngine(run);
    } finally {
      jobs?.release(this);
    }
  }

  Future<void> _reviewOnEngine(_Run run) async {
    final EngineStart start;
    try {
      start = await _engine();
    } on Object catch (error) {
      return _become(run.failed(MyGamesProblem.engine, '$error'));
    }
    if (_disposed) {
      if (start case Started(:final engine)) await _release(engine.quit);
      return;
    }
    switch (start) {
      case StartFailed(:final reason):
        _become(run.failed(MyGamesProblem.engine, reason));
      case Started(:final engine):
        Future<void>? stopping;
        Future<void> stop() => stopping ??= Future<void>.sync(engine.quit);
        _quit = stop;
        MyGamesStatus ended;
        try {
          ended = await _reviewQueue(engine, run);
        } on Object catch (error) {
          ended = run.failed(MyGamesProblem.engine, '$error');
        } finally {
          try {
            await stop();
          } on Object catch (error) {
            ended = run.failed(
              MyGamesProblem.engine,
              'Could not confirm the engine stopped: $error',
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
  Future<MyGamesStatus> _reviewQueue(Engine engine, _Run run) async {
    while (_queue.isNotEmpty && !_pausing) {
      final game = _queue.first;
      final found = await reviewGame(engine, game.text, game.username);
      if (_disposed) return _status;
      if (found == null) {
        return run.failed(
          MyGamesProblem.engine,
          'The engine stopped answering',
        );
      }
      switch (await _set.add(game.id, found.puzzles, counts: found.counts)) {
        case NotAdded(:final reason):
          return run.failed(MyGamesProblem.notSaved, reason);
        case Added(:final added):
          run.added += added;
          _set.acknowledge(game.id);
      }
      _queue = _queue.sublist(1);
      run.done++;
      _become(run.reviewing(pausing: _pausing));
    }
    return _queue.isEmpty
        ? await _done(run)
        : MyGamesPaused(
            left: _queue.length,
            reviewed: run.reviewed,
            added: run.added,
            missed: run.missed,
          );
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
    accounts.dispose();
    super.dispose();
  }
}

/// What one run of the review came to so far: from a start, or a start that
/// carries on, until it is done, paused or failed.
final class _Run {
  _Run({this.before = 0, this.added = 0, this.missed = const GamesMissed()});

  /// Games reviewed since the download in the runs this one carries on.
  int before;

  /// Puzzles added, those from before a pause or a failure too.
  int added;
  final GamesMissed missed;

  /// Games reviewed of the [total] queued when it started.
  int done = 0;
  int total = 0;

  int get reviewed => before + done;

  MyGamesReviewing reviewing({bool pausing = false}) => MyGamesReviewing(
    done: done,
    total: total,
    added: added,
    pausing: pausing,
    missed: missed,
  );

  MyGamesFailed failed(MyGamesProblem problem, String detail) => MyGamesFailed(
    problem,
    detail: detail,
    reviewed: reviewed,
    added: added,
    missed: missed,
  );
}
