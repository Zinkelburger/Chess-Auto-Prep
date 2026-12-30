import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../chess/book/book_check.dart';
import '../../chess/book/played_game.dart';
import '../../chess/pgn/chapter.dart' show readOffThreadFrom;
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/time_class.dart';
import '../../diagnostics/log.dart';
import '../../storage/book_list.dart' show Book;
import '../../storage/chapter_files.dart';
import '../../storage/document_repository.dart';
import '../../storage/my_accounts.dart';
import '../../storage/my_games_files.dart';
import '../../storage/settings_store.dart';
import '../../workspace/book/book_verdict_view.dart' show bookMoment;
import '../../workspace/book/books.dart';
import '../../workspace/book/repertoire_shelf.dart';
import '../../workspace/latest.dart';
import 'book_words.dart' show matchesSearch;

/// One of the user's games and what their books say about it.
final class CheckedGame {
  const CheckedGame({
    required this.file,
    required this.site,
    required this.game,
    required this.verdict,
  });

  /// The saved-games file it is in; [PlayedGame.index] is where.
  final ChapterRef file;
  final GameSite site;
  final PlayedGame game;
  final BookVerdict verdict;

  /// How many of the game's moves to show when it is opened for its
  /// verdict ([bookMoment]).
  int get moment => bookMoment(verdict, game);
}

/// Games that left the book the same way — the same move at the same
/// place, or the same place where the book ends — newest first.
final class SameWay {
  const SameWay(this.games);

  final List<CheckedGame> games;

  /// The newest game's verdict, which speaks for all of them.
  LeftBook get verdict => games.first.verdict as LeftBook;
}

sealed class BookState {
  const BookState();
}

/// The games or the books are being read; nothing to show yet.
final class BookReading extends BookState {
  const BookReading();
}

/// No username is saved, so there are no games to check.
final class BookNoAccounts extends BookState {
  const BookNoAccounts();
}

/// Every saved game of the accounts, checked, newest first after the ones
/// that just came; and the ways they left the book, most often first.
final class BookChecked extends BookState {
  const BookChecked({
    required this.games,
    required this.ways,
    this.fresh = const {},
  });

  /// The new ones, then the others.
  final List<CheckedGame> games;

  /// The ids of the games that came the last time any did; none where that
  /// is all of them.
  final Set<String> fresh;

  bool isNew(CheckedGame checked) => fresh.contains(checked.game.id);

  final List<SameWay> ways;

  /// The ways games left the book of [kind], most often first.
  List<SameWay> waysOf(Deviation kind) => [
    for (final way in ways)
      if (way.verdict.kind == kind) way,
  ];
}

/// The user's own games read against the book in use ([Books]): for each saved
/// game of their accounts, the newest [bookCheckWindow] of each, where it
/// left the book and how; and across them, the places it keeps happening.
///
/// It reads only while a pane showing it is up ([watch]): opening the mode
/// reads the games and the books again, and so does a download or a change
/// to the repertoires while it is open. A later read overtakes an earlier
/// one, whose result is dropped.
///
/// The search over the list is the book's too ([search]): the list shows
/// the games it finds and ↑ and ↓ walk them, so the keys never open a game
/// the list is hiding.
final class GameBook extends ChangeNotifier {
  GameBook({
    required this._accounts,
    required this._cache,
    required this._shelf,
    required this._books,
    required SettingsStore settings,
    required this._mistakes,
    required this._readMistakes,
  }) : _settings = settings,
       _speedsSeen = settings.value.myGameSpeeds {
    _books.addListener(_bookChanged);
    _settings.addListener(_settingsChanged);
    _mistakes.addListener(_countsChanged);
  }

  final AccountStore _accounts;
  final GamesCache _cache;
  final RepertoireShelf _shelf;
  final Books _books;
  final SettingsStore _settings;

  /// The review's counts by game id, owned by the puzzle set.
  final ValueListenable<Map<String, MistakeCounts>> _mistakes;

  /// Asks the set to read its counts again, as a pane comes up.
  final Future<void> Function() _readMistakes;

  /// The time controls the last read was for.
  Set<GameSpeed> _speedsSeen;

  /// The book as the last read saw it: another book in use, an edit to
  /// this one, or the books becoming readable again, reads again.
  (Book, int, bool, String?)? _bookSeen;
  (Book, int, bool, String?) get _bookInput =>
      (_books.active, _books.revision, _books.current, _books.problem);

  BookState _state = const BookReading();
  String _query = '';
  final _reads = Latest();
  int _watching = 0;
  bool _disposed = false;
  String? _problem;

  /// Why the games could not be compared at all, when they could not; the
  /// last comparison stays on screen meanwhile.
  String? get problem => _problem;

  BookState get state => _state;

  /// What the list is narrowed to, trimmed and in lower case; empty while
  /// it shows every game.
  String get query => _query;

  /// Narrows the list to the games a search for [words] finds.
  void search(String words) {
    final query = words.trim().toLowerCase();
    if (query == _query) return;
    _query = query;
    notifyListeners();
  }

  /// The checked games the search finds, newest first: every game while
  /// nothing is typed, and none before the games are read.
  List<CheckedGame> get shown => switch (_state) {
    BookChecked(:final games) => [
      for (final checked in games)
        if (_found(checked)) checked,
    ],
    _ => const [],
  };

  /// The checked game [file] holds at [game], or null when it is not one.
  CheckedGame? find(ChapterRef? file, int? game) {
    final state = _state;
    if (state is! BookChecked || file == null || game == null) return null;
    for (final checked in state.games) {
      if (checked.file == file && checked.game.index == game) return checked;
    }
    return null;
  }

  /// Whether [path] is a file of the user's own games, some of which the
  /// last read compared.
  bool reads(String path) => switch (_state) {
    BookChecked(:final games) => games.any((c) => c.file.path == path),
    _ => false,
  };

  /// The game [by] places after the one [file] holds at [game] among the
  /// games the search finds, newest first, counted from where that game
  /// sits in the list even when the search hides it; null past either end
  /// or when that is not a checked game.
  CheckedGame? step(ChapterRef? file, int? game, int by) {
    final state = _state;
    final here = find(file, game);
    if (state is! BookChecked || here == null) return null;
    final games = state.games;
    var at = games.indexOf(here);
    var left = by.abs();
    while (left > 0) {
      at += by.sign;
      if (at < 0 || at >= games.length) return null;
      if (_found(games[at])) left--;
    }
    return games[at];
  }

  /// How many of the user's moves in [checked] the review marked,
  /// or null when it has not reviewed the game.
  MistakeCounts? mistakesOf(CheckedGame checked) =>
      checked.game.id.isEmpty ? null : _mistakes.value[checked.game.id];

  /// The review wrote new counts: the rows show them, nothing is read again.
  void _countsChanged() {
    if (_state is BookChecked) notifyListeners();
  }

  bool _found(CheckedGame checked) =>
      _query.isEmpty || matchesSearch(checked, _query);

  /// A pane showing the book is up: read the games, the books and the
  /// review's counts now, and the games and books again whenever either
  /// changes while it is; the counts follow the set on their own.
  void watch() {
    if (_watching++ > 0) return;
    unawaited(_read());
    unawaited(_readMistakes());
  }

  void unwatch() {
    if (_watching > 0 && --_watching == 0) _reads.cancel();
  }

  /// New games were saved, the usernames changed or a repertoire file was
  /// written: read again now if a pane is up, else when one comes up.
  void recheck() {
    if (_watching > 0) unawaited(_read());
  }

  /// A catalog publication only changes the comparison when one of the
  /// selected book's native inputs changed (or the user explicitly refreshed).
  void repertoiresChanged(List<DocumentChange> changes, {required bool all}) {
    final inputs = _books.inputs(_books.active);
    if (all || changes.any((change) => inputs.any(change.touches))) recheck();
  }

  /// Refreshes the persisted selection too: an external book-file change can
  /// invalidate a comparison while the local membership owner is unchanged.
  Future<void> retry() async {
    if (_disposed) return;
    final ticket = _reads.now;
    _books.canRetry ? await _books.retry() : await _books.load();
    // Load notifications already start the current comparison when observed.
    if (ticket.current) recheck();
  }

  /// Other time controls were chosen: the games are read again.
  void _settingsChanged() {
    final speeds = _settings.value.myGameSpeeds;
    if (setEquals(speeds, _speedsSeen)) return;
    _speedsSeen = speeds;
    recheck();
  }

  /// Another book is in use, or the one in use was edited.
  void _bookChanged() {
    final inputs = _bookInput;
    if (inputs == _bookSeen) return;
    _bookSeen = inputs;
    recheck();
  }

  Future<void> _read() async {
    final ticket = _reads.begin();
    bool overtaken() => ticket.overtaken || _watching == 0;
    final book = _books.active;
    _bookSeen = _bookInput;
    try {
      final accountRead = await _accounts.snapshot();
      if (overtaken()) return;
      if (accountRead is AccountsUnavailable) {
        throw StateError(accountRead.detail);
      }
      final accounts = (accountRead as AccountsSnapshot).accounts;
      if (accounts.isEmpty) return _become(const BookNoAccounts());
      // Books that could not be read, or are still settling, would check
      // the games against every repertoire instead of the chosen book.
      if (!_books.current) {
        if (_books.problem case final detail?) throw StateError(detail);
        return;
      }
      final read = await _readCorpus(accounts, overtaken);
      if (read == null || overtaken()) return;
      final (corpus, failed) = read;
      _shelf.forget();
      await _shelf.read(gone: overtaken);
      if (overtaken()) return;
      // A listing that could not be read leaves an empty or old index, which
      // would call every game out of book.
      if (_shelf.stale) {
        throw StateError(
          _shelf.problem ?? 'The repertoires could not be read.',
        );
      }
      final notes = await _cache.notes.read();
      if (overtaken()) return;
      _become(_checked(corpus, book, notes.fresh));
      if (failed.isNotEmpty && !_disposed) {
        final sites = failed.map((site) => site.label).join(' and ');
        _problem = 'Could not read your $sites games.';
        notifyListeners();
      }
    } on Object catch (error) {
      if (overtaken()) return;
      _problem = '$error';
      log.w('compare downloaded games with the repertoire', error);
      notifyListeners();
    }
  }

  /// The newest saved games of each account and the sites whose saved games
  /// could not be read, or null when overtaken. One unreadable file leaves
  /// out its own account; only when every account fails is nothing compared.
  Future<(List<(ChapterRef, GameSite, PlayedGame)>, List<GameSite>)?>
  _readCorpus(
    Map<GameSite, Account> accounts,
    bool Function() overtaken,
  ) async {
    final played = <(ChapterRef, GameSite, PlayedGame)>[];
    final failed = <GameSite>[];
    final seen = <String>{};
    String? detail;
    for (final MapEntry(key: site, value: account) in accounts.entries) {
      final saved = await _cache.snapshotNewest(
        site,
        account.username,
        max: bookCheckWindow,
        speeds: _speedsSeen,
      );
      if (overtaken()) return null;
      if (saved is CachedGamesUnavailable) {
        log.w('read the saved ${site.label} games', saved.detail);
        failed.add(site);
        detail = saved.detail;
        continue;
      }
      final snapshot = saved as CachedGamesSnapshot;
      final file = ChapterRef.at(snapshot.ref.path);
      for (final game in await _readGames(snapshot.games, account.username)) {
        // A downloaded game can be in a PGN file of the user's too.
        if (game.id.isEmpty || seen.add(game.id)) {
          played.add((file, site, game));
        }
      }
      if (overtaken()) return null;
    }
    if (failed.length == accounts.length) throw StateError(detail!);
    return (played, failed);
  }

  BookChecked _checked(
    List<(ChapterRef, GameSite, PlayedGame)> played,
    Book selected,
    Set<String> fresh,
  ) {
    final books = _shelf.bookFiles((ref) => _books.contains(selected, ref));
    final games = [
      for (final (file, site, game) in played)
        CheckedGame(
          file: file,
          site: site,
          game: game,
          verdict: checkGame(game, books),
        ),
    ]..sort((a, b) => b.game.playedAt.compareTo(a.game.playedAt));
    final came = {
      for (final checked in games)
        if (fresh.contains(checked.game.id)) checked.game.id,
    };
    if (came.length == games.length) came.clear();
    return BookChecked(
      games: List.unmodifiable([
        ...games.where((checked) => came.contains(checked.game.id)),
        ...games.where((checked) => !came.contains(checked.game.id)),
      ]),
      ways: _ways(games, came),
      fresh: came,
    );
  }

  /// The games that left the book, grouped by how: the ways a game that just
  /// came did first, then the most games and then the most recent.
  static List<SameWay> _ways(List<CheckedGame> newestFirst, Set<String> fresh) {
    final byWay = <String, List<CheckedGame>>{};
    for (final checked in newestFirst) {
      if (checked.verdict case final LeftBook left) {
        (byWay[left.sameWay] ??= []).add(checked);
      }
    }
    final ways = [for (final games in byWay.values) SameWay(games)];
    // Stable after the sort by size, so a tie keeps the newest first.
    int news(SameWay way) =>
        way.games.any((game) => fresh.contains(game.game.id)) ? 1 : 0;
    mergeSort(
      ways,
      compare: (a, b) {
        final byNews = news(b) - news(a);
        return byNews != 0 ? byNews : b.games.length - a.games.length;
      },
    );
    return List.unmodifiable(ways);
  }

  void _become(BookState state) {
    if (_disposed) return;
    _state = state;
    _problem = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reads.close();
    _books.removeListener(_bookChanged);
    _settings.removeListener(_settingsChanged);
    _mistakes.removeListener(_countsChanged);
    super.dispose();
  }
}

/// [saved] read as [username]'s games, the ones that are not theirs left
/// out; off the calling isolate when there is enough text to be worth it.
Future<List<PlayedGame>> _readGames(List<CachedGame> saved, String username) {
  List<PlayedGame> read() => [
    for (final game in saved)
      ?readPlayedGame(game.text, index: game.index, username: username),
  ];
  final size = saved.fold(0, (sum, game) => sum + game.text.length);
  return size < readOffThreadFrom ? Future.value(read()) : Isolate.run(read);
}
