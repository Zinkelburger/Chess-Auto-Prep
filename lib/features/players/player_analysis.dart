import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/pgn/game_text.dart';
import '../../chess/players/download_range.dart';
import '../../chess/players/player.dart';
import '../../chess/tactics/game_ids.dart';
import '../../diagnostics/log.dart';
import '../../net/recent_games.dart';
import '../../storage/document_ref.dart';
import '../../storage/my_games_files.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart';
import '../../ui/relative_time.dart';
import '../../workspace/latest.dart';
import 'player_games.dart';

enum PositionOrder { frequent, lowScore, highScore, badEval }

enum PlayerList { openings, games, weaknesses }

/// One selected corpus, built independently of the document on the board.
/// Sources retain their real game indices, so opening a filtered row cannot
/// accidentally show a different game. Selection tickets discard late work.
final class PlayerAnalysis extends ChangeNotifier {
  PlayerAnalysis({
    required this.documents,
    required this.cache,
    required this.sites,
    required this.pending,
  });
  final PgnDocumentStore documents;
  final GamesCache cache;
  final List<RecentGames> sites;
  final PendingWrites pending;

  /// The players whose saved games are being deleted. Nothing is downloaded
  /// for one of them, and no engine run started on their games, until that
  /// is over: a download landing in a folder on its way to recovery would go
  /// with it, or bring the deleted games back.
  final deleting = <String>{};
  bool get deletingPlayer => deleting.contains(player?.id);
  Player? player;
  PlayerCorpus? corpus;

  /// The colour looked at: [_wanted], or the other of a person who has no
  /// games of it, so the next one stepped to is looked at as before.
  Side side = Side.white;
  Side _wanted = Side.white;
  PositionOrder order = PositionOrder.frequent;
  PlayerList list = PlayerList.openings;
  String query = '';
  int minGames = 1;

  /// The first ply listed, numbered as from the standard starting position
  /// (0 is White to play move 1, 1 is Black to play it); `From move N` is
  /// ply `2 * (N - 1)`, so both sides' positions at move N are listed.
  int minPly = 0;
  int get fromMove => minPly ~/ 2 + 1;
  int? recentDays;

  /// The time controls the games are narrowed to; none is every game, and
  /// [TimeClass.unknown] is the Other choice.
  Set<TimeClass> speeds = {};
  bool busy = false;
  String? status, error, errorDetail;
  bool _retryDownload = false;

  /// The directory has [next] for the person open. Where that changes which
  /// games are read or whose they are — an account, a linked file, a name, a
  /// FIDE ID — they are read again now if [shown], a download with the new
  /// accounts; anything else is only kept for the next reload.
  void follow(Player next, {required bool shown}) {
    final before = player;
    player = next;
    if (!shown || before == null || _readBy(before) == _readBy(next)) {
      return changed();
    }
    unawaited(select(next, download: busy && _retryDownload));
  }

  /// What of a record decides which games are read and whose they are.
  static String _readBy(Player player) => jsonEncode([
    player.names,
    [for (final a in player.accounts) '${a.site.name} ${a.username}'],
    player.files,
    '${player.fields['fide_id']}',
    player.fields['master_games'],
  ]);

  Future<void> retry() async {
    final current = player;
    if (current != null && !busy) {
      await select(current, download: _retryDownload);
    }
  }

  List<String> warnings = const [];
  final _selections = Latest();
  bool _disposed = false;
  // The directory can update player before its games are reloaded.
  Player? _corpusPlayer;
  final Map<DocumentRef, Revision> _revisions = {};
  final Map<String, int> evals = {};

  void changed() {
    if (!_disposed) notifyListeners();
  }

  void setSide(Side value) {
    side = _wanted = value;
    changed();
  }

  void search(String value) {
    query = value;
    changed();
  }

  void configure({
    PlayerList? list,
    PositionOrder? order,
    int? minGames,
    int? minPly,
    int? fromMove,
  }) {
    this.list = list ?? this.list;
    this.order = order ?? this.order;
    this.minGames = minGames ?? this.minGames;
    this.minPly =
        minPly ?? (fromMove == null ? this.minPly : (fromMove - 1) * 2);
    changed();
  }

  bool includes(AnalyzedGame game) => game.side == side && _passes(game);

  /// Whether the search and the filters keep [game], whatever its colour.
  bool _passes(AnalyzedGame game) {
    if (!game.search.contains(query.toLowerCase())) return false;
    if (recentDays != null) {
      final date = DateTime.tryParse(game.date.replaceAll('.', '-'));
      if (date == null ||
          date.isBefore(DateTime.now().subtract(Duration(days: recentDays!)))) {
        return false;
      }
    }
    if (speeds.isNotEmpty &&
        !speeds.contains(
          timeClassOfTags({
            for (final key in const ['TimeControl', 'Site', 'Link'])
              key: game.tag(key),
          }),
        )) {
      return false;
    }
    return true;
  }

  /// What the games that pass the filters depend on; the filters are plain
  /// fields that callers assign directly, so a cache compares values, not
  /// events.
  Object get filtered => (
    corpus,
    query,
    recentDays,
    // Recent games age by the day.
    recentDays == null ? null : _today(),
    speeds.join(','),
  );
  Object get _gamesKey => (filtered, side);
  static (int, int, int) _today() {
    final now = DateTime.now();
    return (now.year, now.month, now.day);
  }

  Object? _gamesKeyCached;
  List<int> _gameIndexes = const [];
  Object? _positionsKey;
  List<PlayerPosition> _positions = const [];

  /// The indexes of the corpus games the filters keep. Computed again only
  /// when an input changed; the list cannot be modified.
  List<int> get gameIndexes {
    final key = _gamesKey;
    if (key != _gamesKeyCached) {
      _gameIndexes = List.unmodifiable(gamesAs(side));
      _gamesKeyCached = key;
    }
    return _gameIndexes;
  }

  /// The indexes of the games with [side] that the filters keep.
  List<int> gamesAs(Side side) => [
    for (final (i, g) in (corpus?.games ?? <AnalyzedGame>[]).indexed)
      if (g.side == side && _passes(g)) i,
  ];

  /// The filtered, sorted positions. Computed again only when an input
  /// changed, including [evals], which the Eval order reads; the list cannot
  /// be modified.
  List<PlayerPosition> get positions {
    final key = (
      _gamesKey,
      minGames,
      minPly,
      order,
      Object.hashAll([for (final e in evals.entries) (e.key, e.value)]),
      evals.length,
    );
    if (key != _positionsKey) {
      _positions = List.unmodifiable(_filteredPositions());
      _positionsKey = key;
    }
    return _positions;
  }

  List<PlayerPosition> _filteredPositions() {
    final data = corpus;
    if (data == null) return const [];
    // Filtering statistics is done over the actual games, not by hiding rows
    // after counts were taken from a broader corpus. Decide once per game;
    // each game can occur at dozens of positions in the same projection.
    final kept = gameIndexes.toSet();
    final result = <PlayerPosition>[];
    for (final at in data.positions) {
      if (at.side != side || at.fen.ply < minPly) continue;
      final filtered = at.among(kept, data.games);
      if (filtered.count >= minGames) result.add(filtered);
    }
    result.sort((a, b) {
      final by = switch (order) {
        PositionOrder.frequent => b.count.compareTo(a.count),
        PositionOrder.lowScore => (a.score ?? 2).compareTo(b.score ?? 2),
        PositionOrder.highScore => (b.score ?? -1).compareTo(a.score ?? -1),
        PositionOrder.badEval => (evals[a.key] ?? 100000).compareTo(
          evals[b.key] ?? 100000,
        ),
      };
      return by != 0 ? by : a.ply.compareTo(b.ply);
    });
    return result;
  }

  void cancel() {
    _selections.cancel();
    busy = false;
    status = null;
    changed();
  }

  Future<void> select(Player next, {bool download = false}) async {
    if (download && deleting.contains(next.id)) return;
    final ticket = _selections.begin();
    final same = player?.id == next.id;
    player = next;
    busy = true;
    status = download ? 'Downloading games…' : 'Reading saved games…';
    error = null;
    errorDetail = null;
    _retryDownload = download;
    warnings = const [];
    if (!same) {
      corpus = null;
      _corpusPlayer = null;
      query = '';
      evals.clear();
      _revisions.clear();
    }
    changed();
    final notes = <String>[];
    try {
      if (download) {
        await _download(next, ticket, notes);
        if (ticket.current && notes.isNotEmpty) {
          error = 'Some games could not be updated. Showing saved games.';
          errorDetail = notes.join('\n');
        }
      }
      if (ticket.overtaken) return;
      final (games, revisions) = await _readGames(next, ticket, notes);
      if (ticket.overtaken) return;
      status =
          'Building openings from ${games.length == 1 ? '1 game' : '${games.length} games'}…';
      changed();
      final result = await analyzePlayerGames(next, games);
      final fetched = await _stalestDownload(next);
      if (ticket.overtaken) return;
      if (!await _validate(revisions, ticket)) {
        throw StateError('Games changed while being read. Reload this player.');
      }
      corpus = result;
      _corpusPlayer = next;
      evals.clear();
      _revisions
        ..clear()
        ..addAll(revisions);
      warnings = notes;
      if (!same && result.games.isNotEmpty) {
        side = result.games.any((g) => g.side == _wanted)
            ? _wanted
            : _wanted.opposite;
      }
      status = result.games.isEmpty
          ? _noGames(next, result.unmatched)
          : [
              '${result.games.length} ${result.games.length == 1 ? 'game' : 'games'}',
              for (final a in next.accounts) '${a.site.label} (${a.username})',
              if (fetched != null) 'downloaded ${relativeTime(fetched)}',
              if (result.unmatched > 0) '${result.unmatched} unmatched',
              if (result.unread > 0)
                '${result.unread} unreadable or nonstandard',
            ].join(' · ');
    } on Object catch (e) {
      if (ticket.current) {
        log.w('read player games', e);
        status = null;
        error = download
            ? 'Could not update this player’s games.'
            : 'Could not read this player’s games.';
        errorDetail = '$e';
      }
    } finally {
      if (ticket.current) {
        busy = false;
        changed();
      }
    }
  }

  /// When the least recent of [next]'s accounts was downloaded: how stale
  /// the corpus may be.
  Future<DateTime?> _stalestDownload(Player next) async {
    DateTime? stalest;
    for (final account in next.accounts) {
      final at = await cache.fetchedAt(account.site, account.username);
      if (at != null && (stalest == null || at.isBefore(stalest))) stalest = at;
    }
    return stalest;
  }

  Future<void> _download(Player next, Ticket ticket, List<String> notes) async {
    for (final account in next.accounts) {
      if (ticket.overtaken) return;
      status =
          'Downloading ${account.site.label} games for ${account.username}…';
      changed();
      final api = sites.where((s) => s.site == account.site).firstOrNull;
      if (api == null) continue;
      final range = PlayerDownloadRange.from(next.fields['download']);
      final fetched = api is RangedGames
          ? await api.range(
              account.username,
              range,
              cancelled: () => ticket.overtaken,
              progress: (value) {
                if (ticket.current) {
                  status = value;
                  changed();
                }
              },
            )
          : await api.recent(account.username, max: range.max);
      if (ticket.overtaken) return;
      await _keepDownload(account.site, account.username, fetched, notes);
    }
  }

  Future<void> _keepDownload(
    GameSite site,
    String username,
    GamesFetch fetched,
    List<String> notes,
  ) async {
    switch (fetched) {
      case GamesFetched(:final games, :final unread, :final complete):
        if (!complete) {
          notes.add(
            '${site.label}: could not read ${unread.join(', ')}; '
            'the other games were saved.',
          );
        }
        final keeping = cache.keep(
          site,
          username,
          games,
          DateTime.now(),
          complete: complete,
        );
        pending.watch(this, keeping);
        final kept = await keeping;
        if (kept is GamesNotKept) {
          notes.add(
            '${site.label}: could not save downloaded games. ${kept.detail}',
          );
        }
      case GamesNotFetched(:final problem):
        notes.add(
          '${site.label}: ${switch (problem) {
            GamesProblem.noSuchPlayer => 'username not found',
            GamesProblem.rateLimited => 'download limit reached; try again later',
            _ => 'could not download; showing saved games',
          }}.',
        );
    }
  }

  Future<(List<PlayerGame>, Map<DocumentRef, Revision>)> _readGames(
    Player next,
    Ticket ticket,
    List<String> notes,
  ) async {
    final paths = next.files.toSet();
    for (final account in next.accounts) {
      paths.add(cache.refFor(account.site, account.username).path);
    }
    final games = <PlayerGame>[];
    final revisions = <DocumentRef, Revision>{};
    for (final path in paths) {
      if (ticket.overtaken) return (<PlayerGame>[], <DocumentRef, Revision>{});
      final ref = DocumentRef(path);
      switch (await documents.open(ref)) {
        case Opened(:final text, :final revision):
          revisions[ref] = revision;
          final texts = await _gameTexts(text);
          if (ticket.overtaken) {
            return (<PlayerGame>[], <DocumentRef, Revision>{});
          }
          for (final (i, g) in texts.indexed) {
            games.add(PlayerGame(file: ref, index: i, text: g));
          }
        case Unreadable(:final detail):
          notes.add('${p.basename(path)}: $detail');
        case Absent():
          if (next.files.contains(path)) {
            notes.add('${p.basename(path)} is missing. Link the file again.');
          }
      }
    }
    if (paths.isNotEmpty && revisions.isEmpty && notes.isNotEmpty) {
      throw StateError(notes.join('\n'));
    }
    return (games, revisions);
  }

  Future<bool> _validate(
    Map<DocumentRef, Revision> revisions,
    Ticket ticket,
  ) async {
    for (final e in revisions.entries) {
      final read = await documents.open(e.key);
      if (ticket.overtaken || read is! Opened || read.revision != e.value) {
        return false;
      }
    }
    return ticket.current;
  }

  String get fingerprint => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            _corpusPlayer?.id,
            _corpusPlayer?.names,
            for (final entry in _revisions.entries)
              [entry.key.path, entry.value.contentHash],
            // Which games and sides are theirs; left out where no ID says,
            // as in the reports kept before IDs did.
            if (_corpusPlayer case final player?)
              if (PlayerIds.of(player) case final ids
                  when ids.fide.isNotEmpty || ids.unnumbered.isNotEmpty)
                [ids.fide.toList()..sort(), ids.unnumbered.toList()..sort()],
          ]),
        ),
      )
      .toString();
  Revision? revisionOf(DocumentRef ref) => _revisions[ref];

  Future<bool> currentSources() async {
    if (busy || corpus == null) return false;
    final ticket = _selections.now;
    final revisions = Map.of(_revisions);
    for (final e in revisions.entries) {
      final read = await documents.open(e.key);
      if (ticket.overtaken || read is! Opened || read.revision != e.value) {
        return false;
      }
    }
    return ticket.current;
  }

  @override
  void dispose() {
    _disposed = true;
    _selections.close();
    super.dispose();
  }
}

/// What is said of [player] when none of their files has a game of theirs,
/// [unmatched] being the games by others that were read.
String _noGames(Player player, int unmatched) => unmatched == 0
    ? 'No games yet. Add an account, master games or a PGN file.'
    : '${unmatched == 1 ? 'The one game read does' : 'The $unmatched games '
                    'read do'} not name ${player.name}. Edit player ▸ Names used in '
          'PGN files takes the name they use.';

/// The games of [text], split off the UI isolate once the file is large, as
/// the saved-games count does. Top-level, so the closure sends only the text.
Future<List<String>> _gameTexts(String text) {
  List<String> split() => [
    for (final game in splitChapterText(text).games) game.text,
  ];
  return text.length < readOffThreadFrom
      ? Future.value(split())
      : Isolate.run(split);
}
