import 'dart:math';

import 'package:path/path.dart' as p;

import '../../chess/tactics/game_headers.dart';
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/time_class.dart';
import '../../diagnostics/log.dart';
import '../../net/recent_games.dart';
import '../../storage/my_games_files.dart';

/// How many of each account's games a review looks at: the newest it has not
/// done, so pressing again goes on backwards.
const reviewWindow = 20;

/// All the games that just came in are looked at in one go, up to this
/// many: a weekend's, not a year's.
const mostReviewed = 100;

/// A game waiting to be reviewed.
typedef QueuedGame = ({GameSite site, String username, String id, String text});

/// What came of getting one account's games, and which to review now.
final class GamesIn {
  const GamesIn({
    this.games = const [],
    this.waiting = const {},
    this.replayed = const {},
    this.older = 0,
    this.saved = false,
    this.fresh = const {},
    this.came = false,
    this.unread = const [],
    this.failed,
    this.began,
  });

  /// The games no review has done: those that just came in, then as many of
  /// the newest others as make a window.
  final List<QueuedGame> games;

  /// The ids of the games among them, if any, that just came in.
  final Set<String> waiting;

  /// The games whose moves are no longer the ones reviewed.
  final Set<String> replayed;

  /// How many more there are.
  final int older;

  /// Whether any game was saved before.
  final bool saved;

  /// The ids of the games that are new since the last time; none for an
  /// account's first download, which is years of them.
  final Set<String> fresh;

  /// Whether any game was saved now that was not before.
  final bool came;

  /// What could not be read, in words.
  final List<String> unread;

  /// Why nothing came, when nothing did: the saved games stood in.
  final GamesNotFetched? failed;

  /// When this began, if it left nothing out and its games were saved.
  final DateTime? began;
}

/// Gets the games an account does not have yet, saves them and says which
/// to review.
final class GamesDownload {
  const GamesDownload(this._cache, this._now);

  final GamesCache _cache;
  final DateTime Function() _now;

  /// [username]'s games of [speeds] from [source], saved, then the saved
  /// ones not [done]: those that just came in, or did last time ([fresh]),
  /// before the others. From the saved ones alone when the site cannot be
  /// reached.
  Future<GamesIn> from(
    RecentGames source,
    String username, {
    required Set<GameSpeed> speeds,
    required Set<String> done,
    required Set<String> fresh,
    required void Function(String) progress,
  }) async {
    final site = source.site;
    final began = _now();
    final (:fetched, :hadSome, :saved) = site == GameSite.pgn
        ? await _reread(source, username)
        : await _fetch(source, username, speeds, progress);
    List<String>? unsaved;
    var added = const <String>[];
    var unread = const <String>[];
    var replayed = const <String>{};
    var complete = false;
    // The user's files are read whole, and what changed in them is saved.
    var came = site == GameSite.pgn;
    if (fetched is GamesFetched) {
      unread = fetched.unread;
      replayed = fetched.replayed;
      if (unread.isNotEmpty) {
        log.w('get ${site.label} games', 'not read: ${unread.join(', ')}');
      }
      final kept = await _keep(
        site,
        username,
        fetched.games,
        began,
        complete: fetched.complete,
        speeds: speeds,
      );
      unsaved = kept == null ? fetched.games : null;
      complete = kept != null && fetched.complete;
      came |= kept?.isNotEmpty ?? false;
      // An account's first download is years of games; after that it is
      // what was played since the last one.
      if (hadSome) added = kept ?? const [];
    }
    final now = {
      for (final game in added)
        if (gameIdIn(game) case final id when id.isNotEmpty) id,
    };
    final (:games, :waiting, :older) = await _toReview(
      site,
      username,
      speeds: speeds,
      done: done.difference(replayed),
      first: {...fresh, ...now, ...replayed},
      unsaved: unsaved,
    );
    return GamesIn(
      games: games,
      waiting: waiting,
      older: older,
      replayed: replayed,
      saved: saved,
      fresh: now,
      came: came,
      unread: unread,
      failed: fetched is GamesNotFetched ? fetched : null,
      began: complete ? began : null,
    );
  }

  /// The games not [done]: those of [first], and as many of the newest
  /// others as make a window. The saved file is the review's source, as on
  /// an offline launch; games that came down but are [unsaved] come before
  /// it.
  Future<({List<QueuedGame> games, Set<String> waiting, int older})> _toReview(
    GameSite site,
    String username, {
    required Set<GameSpeed> speeds,
    required Set<String> done,
    required Set<String> first,
    required List<String>? unsaved,
  }) async {
    final read = await _cache.snapshotNewest(
      site,
      username,
      max: mostReviewed + (unsaved?.length ?? 0),
      speeds: speeds,
      except: done,
      first: first,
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
    final waiting = {
      for (final text in texts)
        if (gameIdIn(text) case final id when first.contains(id)) id,
    };
    final window = waiting.length.clamp(reviewWindow, mostReviewed);
    return (
      games: [
        for (final text in texts.take(window))
          (site: site, username: username, id: gameIdIn(text), text: text),
      ],
      waiting: waiting,
      older: (snapshot?.left ?? 0) + max<int>(texts.length - window, 0),
    );
  }

  /// The games of the user's own PGN files, which are read whole each time.
  Future<({GamesFetch fetched, bool hadSome, bool saved})> _reread(
    RecentGames source,
    String username,
  ) async {
    final file = await _cache.snapshotNewest(source.site, username, max: 0);
    return (
      fetched: await source.recent(username),
      hadSome: true,
      saved: file is CachedGamesSnapshot && file.left > 0,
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
    Set<GameSpeed> speeds,
    void Function(String) progress,
  ) async {
    final site = source.site;
    Future<GamesFetch> ask(Set<GameSpeed> speeds, {DateTime? since}) async {
      try {
        return await source.recent(
          username,
          max: since == null ? bookCheckWindow : null,
          since: since,
          speeds: speeds,
          progress: progress,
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

  /// Saves what came in; the games the file did not have, or null when they
  /// were not saved. The file is a cache: a save that fails is logged, and
  /// the next download simply tries again.
  Future<List<String>?> _keep(
    GameSite site,
    String username,
    List<String> games,
    DateTime when, {
    required bool complete,
    required Set<GameSpeed> speeds,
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
        log.w('save the ${site.label} games', detail);
        return null;
      }
      // Part of a download is kept but not recorded as one, so the next
      // asks for all of it again.
      if (complete) {
        await _cache.notes.update(
          (notes) => notes.completed(_fileOf(site, username), speeds, when),
        );
      }
      return (kept as GamesKept).added;
    } on Object catch (error) {
      log.w('save the ${site.label} games', error);
      return null;
    }
  }
}
