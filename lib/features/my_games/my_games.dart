import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/fen.dart';
import '../../chess/pgn/collection_player.dart' show PlayerSides;
import '../../chess/pgn/game_text.dart' show PgnHeader;
import '../../chess/pgn/pgn_reader.dart';
import '../../chess/tactics/analyzed_games.dart' show isAnalyzed;
import '../../chess/tactics/game_ids.dart';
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
import 'set_additions.dart';

/// How many of each account's games a review looks at: the newest it has not
/// done, so pressing again goes on backwards.
const reviewWindow = 20;

/// All the games that just came down are looked at in one go, up to this
/// many: a weekend's, not a year's.
const mostReviewed = 100;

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

/// A game waiting to be reviewed.
typedef _Queued = ({GameSite site, String username, String id, String text});

/// One account's games to review now, how many more there are, and whether
/// any are saved at all.
typedef _ToReview = ({List<_Queued> games, int older, bool saved});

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
  }) : pendingWrites = pendingWrites ?? set.pendingWrites,
       _store = accounts,
       _set = set;

  final PendingWrites pendingWrites;

  /// The side the user had in the game [tags] describe, by their usernames;
  /// null when neither name is one of them, or both are.
  Side? sideIn(List<PgnHeader> tags) => {
    for (final account in _accounts.values)
      ?PlayerSides(account.username, const []).of(tags),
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
  final GamesCache _cache;
  final SetAdditions _set;
  final ReviewEngine _engine;

  /// The review is one of the heavy engine jobs: while another holds the
  /// machine the games stay queued.
  final EngineJobs? _jobs;

  /// When a download came down, for its note and the account's date.
  final DateTime Function() _now;

  Map<GameSite, Account> _accounts = const {};
  MyGamesStatus _status = const MyGamesIdle();
  List<_Queued> _queue = const [];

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

  /// Keeps both usernames; a blank one forgets that account. Nothing is
  /// downloaded, and games a paused review left queued are let go: they
  /// may be another account's. Answers whether both were kept.
  Future<bool> saveUsernames({String? lichess, String? chesscom}) {
    if (_disposed || running) return Future.value(false);
    return pendingWrites.track(
      _store,
      _saveUsernames(lichess?.trim(), chesscom?.trim()),
      label: 'Accounts',
      problem: (kept) => kept ? null : 'Usernames were not saved.',
      obligation: _store,
    );
  }

  Future<bool> _saveUsernames(String? lichess, String? chesscom) async {
    _accountSaves++;
    if (!_disposed) notifyListeners();
    try {
      final kept = await _writeUsernames(lichess, chesscom);
      if (_disposed) return kept;
      _showUsernames(lichess, chesscom);
      _accountProblem = kept ? null : 'Your account names could not be saved.';
      return kept;
    } finally {
      _accountSaves--;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> _writeUsernames(String? lichess, String? chesscom) async {
    try {
      final first = await _store.setUsername(GameSite.lichess, lichess);
      final second = await _store.setUsername(GameSite.chesscom, chesscom);
      return first && second;
    } on Object catch (error) {
      log.w('save the My games usernames', error);
      return false;
    }
  }

  void _showUsernames(String? lichess, String? chesscom) {
    _accounts = {
      for (final (site, name) in [
        (GameSite.lichess, lichess),
        (GameSite.chesscom, chesscom),
      ])
        if (name != null && name.isNotEmpty)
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
  /// failure left queued.
  Future<void> start() {
    if (_disposed || savingAccounts) return Future.value();
    return pendingWrites.track(this, _start(), label: 'Game review');
  }

  Future<void> _start() async {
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
    final fetched = await _download();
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
  Future<GamesMissed?> _download() async {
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
    var saved = false;
    final games = <_Queued>[];
    final unread = <GameSite, List<String>>{};
    final problems = <GameSite, GamesNotFetched>{};
    final accounts = Map<GameSite, Account>.of(_accounts);
    for (final source in _sites) {
      final account = accounts[source.site];
      if (account == null) continue;
      final found = await _gamesOf(
        source,
        account.username,
        done,
        problems,
        unread,
      );
      if (_disposed) return null;
      games.addAll(found.games);
      _older += found.older;
      saved |= found.saved;
    }
    if (games.isEmpty && !saved && problems.isNotEmpty) {
      _become(MyGamesNotDownloaded(problems));
      return null;
    }
    _queue = games;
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

  /// [username]'s games from [source], saved, then the newest saved ones
  /// not [done]; from the saved ones alone when the site cannot be reached.
  Future<_ToReview> _gamesOf(
    RecentGames source,
    String username,
    Set<String> done,
    Map<GameSite, GamesNotFetched> problems,
    Map<GameSite, List<String>> unread,
  ) async {
    final site = source.site;
    final began = _now();
    final (:fetched, :hadSome, :saved) = await _fetch(source, username);
    final speeds = this.speeds;
    var window = reviewWindow;
    List<String>? unsaved;
    switch (fetched) {
      case GamesFetched(:final games, :final complete):
        if (!complete) {
          unread[site] = fetched.unread;
          log.w(
            'download ${site.label} games',
            'not read: ${fetched.unread.join(', ')}',
          );
        }
        final added = await _keep(
          site,
          username,
          games,
          began,
          complete: complete,
        );
        if (added == null) unsaved = games;
        // An account's first download is years of games; after that it is
        // what was played since the last one.
        if (hadSome && added != null) {
          window = added.length.clamp(reviewWindow, mostReviewed);
        }
      case final GamesNotFetched failed:
        problems[site] = failed;
    }
    // The saved file is the review's source, as on an offline launch; games
    // that came down but could not be saved come before it.
    final read = await _cache.snapshotNewest(
      site,
      username,
      max: unsaved == null ? window : window + unsaved.length,
      speeds: speeds,
      except: done,
    );
    if (read case CachedGamesUnavailable(:final detail)) {
      log.w('read the saved ${site.label} games', detail);
    }
    final snapshot = read is CachedGamesSnapshot ? read : null;
    final seen = <String>{...done};
    final texts = [
      for (final game in [
        ...?unsaved?.where((game) => keepsSpeed(speeds, game)),
        for (final game in snapshot?.games ?? const <CachedGame>[]) game.text,
      ])
        if (gameIdIn(game) case final id when id.isEmpty || seen.add(id)) game,
    ];
    return (
      games: [
        for (final text in texts.take(window))
          (site: site, username: username, id: gameIdIn(text), text: text),
      ],
      older:
          (snapshot?.left ?? 0) +
          (texts.length > window ? texts.length - window : 0),
      saved: saved,
    );
  }

  /// Every game of the chosen time controls the saved file may not have
  /// yet, whether it had any of them, and whether it has any game. That is
  /// what was played since the last download that left nothing out, or for
  /// one with no such download the newest [bookCheckWindow] and whatever
  /// lies between those and the games already saved.
  Future<({GamesFetch fetched, bool hadSome, bool saved})> _fetch(
    RecentGames source,
    String username,
  ) async {
    final site = source.site;
    Future<GamesFetch> ask(Set<GameSpeed> speeds, {DateTime? since}) async {
      try {
        return await source.recent(
          username,
          max: since == null ? bookCheckWindow : null,
          since: since,
          speeds: speeds,
          progress: _progress,
        );
      } on Object catch (error) {
        log.w('download ${site.label} games', error);
        return const GamesNotFetched(GamesProblem.unreachable);
      }
    }

    // Read once per time control asked of: a chip turned on since the last
    // download has games from before it to catch up on.
    final notes = await _cache.notes.read();
    final file = await _cache.snapshotNewest(site, username, max: 0);
    final there = file is CachedGamesSnapshot && file.revision != null;
    final complete = there
        ? notes.complete[_fileOf(site, username)] ??
              const <GameSpeed, DateTime>{}
        : const <GameSpeed, DateTime>{};
    final kept = speeds.where(complete.containsKey).toSet();
    final behind = speeds.difference(kept);
    final parts = <GamesFetch>[];
    if (kept.isNotEmpty) {
      final since = kept
          .map((speed) => complete[speed]!)
          .reduce((a, b) => a.isBefore(b) ? a : b);
      parts.add(await ask(kept, since: since.subtract(_overlap)));
    }
    var hadSome = kept.isNotEmpty;
    if (behind.isNotEmpty && parts.every((part) => part is GamesFetched)) {
      final saved = await _cache.snapshotNewest(
        site,
        username,
        max: bookCheckWindow,
        speeds: behind,
      );
      final games = saved is CachedGamesSnapshot
          ? saved.games
          : const <CachedGame>[];
      final oldest = [
        for (final game in games.reversed) ?playedOn(game.text),
      ].firstOrNull;
      var enough = false;
      if (oldest != null) {
        hadSome = true;
        final since = await ask(behind, since: oldest.subtract(_overlap));
        parts.add(since);
        enough =
            since is! GamesFetched ||
            {
                  for (final game in games) gameIdIn(game.text),
                  for (final game in since.games) gameIdIn(game),
                }.length >=
                bookCheckWindow;
      }
      if (!enough) parts.add(await ask(behind));
    }
    return (
      fetched: _joined(parts),
      hadSome: hadSome,
      saved: file is CachedGamesSnapshot && file.left > 0,
    );
  }

  /// A game under way when the last download began ended after it.
  static const _overlap = Duration(days: 1);

  /// The parts of one download as one. The first deciding that nothing came
  /// down is that; a later one is a part that could not be read.
  static GamesFetch _joined(List<GamesFetch> parts) {
    if (parts.first is GamesNotFetched || parts.length == 1) return parts.first;
    return GamesFetched(
      [
        for (final part in parts)
          if (part is GamesFetched) ...part.games,
      ],
      unread: [
        for (final part in parts)
          if (part is GamesFetched) ...part.unread else 'older games',
      ],
    );
  }

  String _fileOf(GameSite site, String username) =>
      p.basename(_cache.refFor(site, username).path);

  void _progress(String words) {
    if (_status case MyGamesDownloading(:final pausing)) {
      _become(MyGamesDownloading(pausing: pausing, progress: words));
    }
  }

  /// Saves a download and dates the account by it. The file is a cache: a
  /// save that fails is logged, and the next download simply tries again.
  /// The games the file did not have, or null when they were not saved.
  Future<List<String>?> _keep(
    GameSite site,
    String username,
    List<String> games,
    DateTime when, {
    required bool complete,
  }) async {
    try {
      final kept = await _cache.keep(
        site,
        username,
        games,
        when,
        complete: complete,
      );
      if (kept case GamesNotKept(:final detail)) {
        log.w('save the ${site.label} download', detail);
        return null;
      }
      final added = (kept as GamesKept).added;
      // Part of a download is kept but not recorded as one, so the next
      // asks for all of it again.
      if (!complete) return added;
      await _cache.notes.update(
        (notes) => notes.completed(_fileOf(site, username), speeds, when),
      );
      if (await _store.setDownloaded(site, when, expectedUsername: username) &&
          _accounts[site]?.username == username) {
        _accounts = {..._accounts, site: Account(username, downloaded: when)};
      }
      return added;
    } on Object catch (error) {
      log.w('save the ${site.label} download', error);
      return null;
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
    // Where almost anything was better there is no move to find.
    if (right.first.length <= mostAnswers) found.add(puzzle.answeredBy(right));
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
