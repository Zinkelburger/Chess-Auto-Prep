import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/collection_player.dart';
import '../../chess/pgn/game_listing.dart';
import '../../chess/pgn/game_order.dart';
import '../../chess/pgn/game_summary.dart';
import '../../chess/pgn/game_text.dart';
import '../../chess/pgn/game_tree.dart' show NodePath;
import '../../chess/pgn/main_line.dart' show mainLineSans;
import '../../chess/pgn/reading_place.dart';
import '../../chess/pgn/shown_names.dart';
import '../../chess/pgn/study.dart' show ChapterDraft;
import '../../storage/chapter_files.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_export.dart';
import '../../storage/pgn_file_import.dart';
import '../../storage/pgn_file_picker.dart';
import '../../storage/recent_pgn_files.dart';
import '../../storage/settings_store.dart';
import '../../storage/viewer_places.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/document/game_ordering.dart';
import '../../workspace/explorer/file_filter.dart';
import 'viewer_reading.dart';

/// The PGN Viewer's own state: the files opened before, which file the
/// viewer has open now, and the search over its games. The list shows the
/// games that pass both the search and the [FileFilter], which the
/// explorer's `This file` reads too.
///
/// The games themselves are not here. A viewed file is the document the
/// workspace has open, one game of it on the board, so the session holds
/// them and switching game is a command over it. This owner knows which
/// file is the viewer's and what to say about each game in the list.
final class PgnViewer extends ChangeNotifier implements GameOrdering {
  PgnViewer({
    required RecentFiles recent,
    this.exporter,
    this.places,
    PendingWrites? pendingWrites,
    required this._picker,
    required this._import,
    required this._settings,
    required this._session,
    required this._filter,
    required this._collections,
  }) : pendingWrites = pendingWrites ?? PendingWrites(),
       _recentFiles = recent {
    _session.addListener(_followTheDocument);
    _filter.addListener(_followTheFilter);
    _reading.start();
  }

  /// How many files the list remembers.
  static const maxRecent = 10;

  /// How many players the follow box suggests.
  static const maxPlayers = GameListing.maxPlayers;

  final ViewerPlaces? places;
  late final _reading = ViewerReading(
    session: _session,
    filter: _filter,
    pending: pendingWrites,
    store: places,
    activePath: () => file?.path,
    sort: () => _sort,
    setSort: sortBy,
    perspective: () => _perspective,
    changed: notifyListeners,
  );
  Future<ReadingPlace?> savedPlace(ChapterRef ref) => _reading.load(ref.path);
  final PgnExport? exporter;
  final PendingWrites pendingWrites;
  final RecentFiles _recentFiles;
  final PgnFilePicker _picker;
  final PgnFileImport _import;
  final SettingsStore _settings;
  final DocumentSession _session;
  final FileFilter _filter;

  /// The `pgn_collections` folder, absolute: where the file dialog starts
  /// when nothing was opened before, and where a copy of a file this app
  /// may not write goes.
  final String _collections;
  String get collections => _collections;

  List<String> _recent = const [];
  String? _recentProblem;
  final _unsavedRecent = <Object, String>{};

  /// Reads and writes of the recent list take turns: the list is kept by
  /// read, change, write, and two of those overlapping would each write
  /// over what the other added.
  Future<void> _recentTurn = Future.value();
  ChapterRef? _file;
  Chapter? _rowsOf;
  List<ChapterLine>? _rowsLines;
  GameListing? _listing;

  /// Every game in the order of [sort], whatever the search and the filter
  /// leave of them; null until asked for.
  List<int>? _sorted;
  List<GameSummary> _rows = const [];

  /// Whether the rows have a second line: where and when each game was
  /// played, as far as that tells them apart.
  bool get detailed => file != null && (_listing?.details.isNotEmpty ?? false);

  /// The second line of game [index], where the rows have one.
  GameDetail? detailOf(int index) => detailed ? _listing!.details[index] : null;

  /// Whether the rows say the opening's code.
  bool get withEco => file != null && (_listing?.withEco ?? false);

  /// How much of the chapter's [title] another chapter's starts with.
  int startOf(String title) => _listing?.chapterStarts[title] ?? 0;

  /// The files opened before as they are listed, and the open one.
  Map<String, FileTitle> get fileNames {
    final paths = {...recent, ?file?.path}.toList();
    return Map.fromIterables(
      paths,
      fileTitles([for (final path in paths) p.basename(path)]),
    );
  }

  /// Each game's chapter, when the file has chapters; else null.
  List<String>? _chapterOf;
  String _query = '';
  Perspective _perspective = const FollowCollectionPlayer();

  /// The file's player, when one plays in most of its games; worked out
  /// once per list of games.
  String? _collectionPlayer;
  List<String> _players = const [];

  /// The game the board was last turned for, so an edit to it or a move
  /// through it does not undo the user's own flip.
  (ChapterRef?, int?)? _orientedFor;
  GameOrder _sort = GameOrder.fileOrder;
  GameOrder get sort => _sort;
  List<int>? _order;
  @override
  List<int> get gameOrder => file == null
      ? List.generate(_session.gameCount ?? 0, (i) => i)
      : _order ??= List.unmodifiable(visible.map((row) => row.$1));

  void sortBy(GameOrder order) {
    if (_sort == order) return;
    _sort = order;
    _sorted = null;
    _reading.capture();
    _selection = null;
    _order = null;
    notifyListeners();
  }

  void walk(int by) {
    final indexes = gameOrder;
    final current = indexes.indexOf(this.current ?? -1);
    final next = current < 0 ? (by > 0 ? 0 : indexes.length - 1) : current + by;
    if (next >= 0 && next < indexes.length) showGame(indexes[next]);
  }

  /// Capture the visible draft before a picker can change file or selection.
  String? exportText() {
    if (file == null || _filter.busy || _filter.problem != null) return null;
    final chapter = _session.snapshot();
    if (chapter == null || gameOrder.isEmpty) return null;
    final games = [
      for (final index in gameOrder) chapter.lines[index].text,
    ].join('\n\n');
    return '${chapter.preamble}$games\n';
  }

  /// The games the list shows, in its order, as chapters for a study: each
  /// with its own tags, notes and variations, facing the followed player.
  /// A game reading could not take whole is left out rather than cut short.
  List<ChapterDraft> selectionDrafts() {
    final chapter = _session.snapshot();
    if (file == null || chapter == null || _filter.busy) return const [];
    final theirs = _sidesIn(chapter.lines);
    return [
      for (final index in gameOrder)
        if (chapter.lines[index] case final line
            when line.isWhole && line.tree != null)
          ChapterDraft(
            name: _rows[index].title,
            orientation: theirs?.of(line.tags) ?? Side.white,
            moves: line.tree!,
            tags: line.tags,
            result: line.terminator,
          ),
    ];
  }

  /// Writes [text] to a new file; closing the app waits for it, as it does
  /// for a study's export.
  Future<PgnExportResult> export(String name, String text) {
    final saving = exporter?.save(name, text);
    if (saving == null) {
      return Future.value(const PgnExportFailed('File export is unavailable.'));
    }
    pendingWrites.watch(this, saving);
    return saving;
  }

  int _filterSeen = -1;
  ({List<(int, GameSummary)> games, List<ViewerChapter> chapters})? _selection;
  Map<String, int> _chapterSizes = const {};
  bool _disposed = false;

  /// The files opened before, newest first, as absolute paths.
  List<String> get recent => _recent;

  /// A sentence about the recent list when it could not be read or kept,
  /// or null when it could.
  String? get recentProblem => _recentProblem ?? _reading.problem;

  /// The file the viewer opened, while it is still the document on the
  /// board. Null when the workspace has moved on to a chapter or a study,
  /// or when nothing is open.
  ChapterRef? get file => _file == _session.source ? _file : null;

  /// Which game of [file] is on the board.
  int? get current => file == null ? null : _session.game;

  /// The files opened before are listed in place of [file]'s games, until a
  /// file opens: this one again, or another and then this one by its tab.
  bool get choosing => file != null && _choosing;
  bool _choosing = false;

  /// Only the panel turns this on, and draws it, so nobody else is told.
  set choosing(bool another) => _choosing = another;

  /// Whether the game on the board is being guessed move by move, so its row
  /// says neither how it ended nor what opening it became.
  bool get concealed => file != null && _concealed;
  bool _concealed = false;

  /// One summary per game of [file], in file order.
  List<GameSummary> get games => file == null ? const [] : _rows;

  /// One cached selection feeds both flat and grouped views. A chapter-name
  /// match includes its games, so the empty state and the rows always agree.
  List<(int, GameSummary)> get visible =>
      file == null ? const [] : (_selection ??= _select()).games;

  List<ViewerChapter> get chapters =>
      file == null ? const [] : (_selection ??= _select()).chapters;

  ({List<(int, GameSummary)> games, List<ViewerChapter> chapters}) _select() {
    final needle = _query.trim().toLowerCase();
    final selected = <(int, GameSummary)>[];
    final grouped = <String, List<(int, GameSummary)>>{};
    final titles = {
      if (needle.isNotEmpty)
        for (final title in _chapterSizes.keys)
          if (title.toLowerCase().contains(needle)) title,
    };
    for (final index in _sorted ??= orderGames(
      _rowsLines ?? const [],
      Iterable.generate(_rows.length),
      _sort,
    )) {
      final game = _rows[index];
      if (!_filter.keeps(index)) continue;
      final title = _chapterOf?[index];
      if (needle.isNotEmpty &&
          !_listing!.searchTexts[index].contains(needle) &&
          !titles.contains(title)) {
        continue;
      }
      final row = (index, game);
      selected.add(row);
      if (title != null) grouped.putIfAbsent(title, () => []).add(row);
    }
    return (
      games: List.unmodifiable(selected),
      chapters: List.unmodifiable([
        for (final MapEntry(key: title, value: games) in grouped.entries)
          ViewerChapter(
            title,
            List.unmodifiable(games),
            size: _chapterSizes[title]!,
          ),
      ]),
    );
  }

  String get query => _query;

  /// The folder of [path] as the user knows it: from their home down when
  /// it is under it, which Documents is, else the whole path.
  String folderShown(String path) {
    final folder = p.dirname(path);
    final home = p.dirname(p.dirname(_collections));
    // Under the file system's root everything is "under home"; that is not
    // a home, and the path is left whole.
    if (p.equals(home, p.rootPrefix(home))) return folder;
    return p.isWithin(home, folder) ? p.relative(folder, from: home) : folder;
  }

  void search(String query) {
    if (query == _query) return;
    _query = query;
    _selection = null;
    _order = null;
    notifyListeners();
  }

  /// Retries accepted additions before reading the list. Failed additions
  /// remain owned by the registry even when this viewer has been replaced.
  Future<void> loadRecent() async {
    await _reading.retry();
    await pendingWrites.retry(_recentFiles);
    await _inTurn(() async {
      final read = await _recentFiles.load();
      if (_disposed) return;
      final unsaved = pendingWrites.unfinished(_recentFiles).firstOrNull;
      switch (read) {
        case RecentFilesListed(:final paths):
          _showRecent(paths);
          _recentProblem = unsaved?.detail;
        case RecentFilesUnreadable():
          _recentProblem = unsaved?.detail ?? _unreadable;
      }
      notifyListeners();
    });
  }

  /// Asks the desktop for a file, starting beside the open one, else beside
  /// the last one, else in the collections folder, and answers the file to
  /// open for it. Null when the user closed the dialog without choosing.
  Future<ChapterRef?> browse() async {
    final near = file?.path ?? _recent.firstOrNull;
    final path = await _picker.pickPgn(
      startIn: near == null ? _collections : p.dirname(near),
    );
    if (path == null || _disposed) return null;
    return fileFor(path);
  }

  /// The file to open for [path], whether it came from the dialog or the
  /// recent list: itself when it is inside Documents, otherwise a copy made
  /// in the collections folder, so what goes on the board can be edited and
  /// kept. Null, with [recentProblem] saying why, when no copy could be made.
  /// With copying switched off in the settings the file opens where it is,
  /// to read.
  Future<ChapterRef?> fileFor(String path) =>
      pendingWrites.track(_import, _fileFor(path), label: 'PGN import');

  Future<ChapterRef?> _fileFor(String path) async {
    if (!_settings.value.copyFilesIntoDocuments) return ChapterRef.at(path);
    switch (await _import.insideDocuments(path)) {
      case FileToOpen(path: final inside):
        return ChapterRef.at(inside);
      case ImportFailed(:final detail):
        if (_disposed) return null;
        _recentProblem =
            'Could not copy ${p.basename(path)} into your '
            'Documents: $detail';
        notifyListeners();
        return null;
    }
  }

  /// [ref] is now the viewer's file: it goes to the top of the recent list,
  /// which is then kept. Called once the workspace has it open, so a file
  /// that could not be read is not remembered as one that was. With
  /// [keepQuery], coming back to the viewer's own file keeps its search.
  Future<void> opened(
    ChapterRef ref, {
    ReadingPlace? place,
    bool keepQuery = false,
    bool Function()? currentRequest,
  }) async {
    if (!keepQuery || _file != ref) _query = '';
    _file = ref;
    _choosing = false;
    _summarise(null);
    _sort = GameOrder.fileOrder;
    _sorted = null;
    _perspective = place?.perspective ?? const FollowCollectionPlayer();
    _orientedFor = null;
    _orient();
    _selection = null;
    _order = null;
    // Queue the prepend in open order, before a bookmark lookup can yield.
    final intent = Object();
    _unsavedRecent[intent] = ref.path;
    _recent = _first(ref.path, _recent);
    final accepted = pendingWrites.accept<String?>(
      resource: _recentFiles,
      label: 'Recent files',
      work: () => _inTurn(() => _remember(intent, ref.path)),
      problem: (detail) => detail,
      blocked: () => _recentProblem ?? 'An earlier recent file was not saved.',
    );
    final opening = Future.wait<void>([
      accepted.run().then<void>((_) {}),
      _reading.restore(place, currentRequest ?? () => true),
    ]);
    notifyListeners();
    await opening;
  }

  /// Applies the accepted prepend to the latest persisted list. Disposal only
  /// stops notifications: it cannot abandon the accepted write or its result.
  /// Retrying a prepend is idempotent, including a lost save acknowledgement.
  Future<String?> _remember(Object intent, String path) async {
    try {
      switch (await _recentFiles.load()) {
        case RecentFilesUnreadable():
          _recentProblem = _unreadable;
        case RecentFilesListed(:final paths):
          final next = _first(path, paths);
          _showRecent(next);
          if (await _recentFiles.save(next)) {
            _unsavedRecent.remove(intent);
            _recentProblem = null;
          } else {
            _recentProblem = 'The recent files list was not saved.';
          }
      }
    } on Object catch (error) {
      _recentProblem = 'The recent files list was not saved: $error';
    }
    if (!_disposed) notifyListeners();
    return _recentProblem;
  }

  /// Keep accepted, unsaved additions visible across ordinary list refreshes.
  void _showRecent(List<String> paths) {
    _recent = List.unmodifiable(paths);
    for (final path in _unsavedRecent.values) {
      _recent = _first(path, _recent);
    }
  }

  /// Reads and writes take turns. Only accepted mutations enter PendingWrites;
  /// a successful read must never acknowledge an earlier failed write.
  Future<T> _inTurn<T>(Future<T> Function() job) {
    final run = _recentTurn.then((_) => job());
    _recentTurn = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  static const _unreadable = 'The recent files could not be read.';

  /// [paths] with [path] at the top, once, as many as the list keeps.
  static List<String> _first(String path, List<String> paths) =>
      List.unmodifiable(
        [path, ...paths.where((other) => other != path)].take(maxRecent),
      );

  /// The viewer's file was closed, so the list of games goes with it.
  void closed() {
    _file = null;
    _query = '';
    _selection = null;
    _order = null;
    notifyListeners();
  }

  /// Puts game [index] on the board where the filter found it: at the
  /// position it searched for, or after the moves it asked for.
  void showGame(int index) {
    _session.showGame(index);
    final applied = _filter.applied;
    if (applied.position case final position?) {
      if (_session.tree?.mainLineTo(position) case final path?) {
        _session.cursor.goTo(path);
      }
    } else if (applied.readsMoves) {
      if (applied.reachIn(mainLineSans(_session.tree)) case final plies?) {
        _session.cursor.goTo(NodePath.of(List.filled(plies, 0)));
      }
    }
  }

  /// The rows follow the document. A new chapter value is told to the
  /// list, which shows which game is on the board; the games are
  /// summarised again, once for every reader, only when the chapter holds
  /// another list of them, which a move to another game of the file need
  /// not.
  void _followTheDocument() {
    final chapter = _session.chapter;
    final concealed = _session.shownTo != null;
    final revealed = concealed != _concealed;
    _concealed = concealed;
    if (identical(chapter, _rowsOf)) {
      if (revealed) notifyListeners();
      return;
    }
    _rowsOf = chapter;
    if (file == null) _choosing = false;
    final lines = chapter?.lines;
    if (!identical(lines, _rowsLines)) {
      final before = _rowsLines;
      _rowsLines = lines;
      _summarise(before);
    }
    _orient();
    notifyListeners();
  }

  /// Whose side the games are shown from.
  Perspective get perspective => _perspective;

  /// The player the board follows now, or null for none: the one chosen,
  /// else the file's own player unless the user chose nobody.
  String? get followed => switch (_perspective) {
    FollowPlayer(:final name) => name,
    FollowNobody() => null,
    FollowCollectionPlayer() => _collectionPlayer,
  };

  /// The file's players, those in the most games first: what the follow
  /// box suggests.
  List<String> get players => file == null ? const [] : _players;

  /// The side the followed player had in the game at [index] of the file
  /// and who they played, as a row calls them, or null when nobody is
  /// followed or they are not one of its two players: what a row of their
  /// collection says instead of repeating their name.
  ({Side side, String opponent})? followedIn(int index) {
    final lines = _rowsLines;
    if (file == null || lines == null || index >= lines.length) return null;
    final tags = lines[index].tags;
    final side = _sidesIn(lines)?.of(tags);
    if (side == null) return null;
    final opponent = tagValue(
      tags,
      side == Side.white ? 'Black' : 'White',
    )?.trim();
    if (opponent == null || opponent.isEmpty || opponent == '?') return null;
    final names = _listing?.names;
    return (side: side, opponent: names?.short(opponent) ?? opponent);
  }

  /// How many of the file's games the followed player had White in and how
  /// many Black, worked out once per player and list of games.
  ({int white, int black}) get followedSides {
    final lines = _rowsLines;
    final theirs = file == null || lines == null ? null : _sidesIn(lines);
    if (theirs == null) return (white: 0, black: 0);
    final known = _sides;
    if (known != null && identical(known.theirs, theirs)) return known.count;
    var white = 0, black = 0;
    for (final line in lines!) {
      switch (theirs.of(line.tags)) {
        case Side.white:
          white++;
        case Side.black:
          black++;
        case null:
      }
    }
    final count = (white: white, black: black);
    _sides = (theirs: theirs, count: count);
    return count;
  }

  ({PlayerSides theirs, ({int white, int black}) count})? _sides;

  /// The sides the followed player had in the games of [lines], or null
  /// when nobody is followed; worked out once per player and list of games.
  PlayerSides? _sidesIn(List<ChapterLine> lines) {
    final player = followed;
    if (player == null) return null;
    final known = _theirs;
    if (known != null &&
        known.player == player &&
        identical(known.lines, lines)) {
      return known.sides;
    }
    final sides = PlayerSides(player, [for (final line in lines) line.tags]);
    _theirs = (player: player, lines: lines, sides: sides);
    return sides;
  }

  ({String player, List<ChapterLine> lines, PlayerSides sides})? _theirs;

  /// How the followed player did in the games the list shows, or null when
  /// nobody is followed or none of them is theirs. Worked out once for each
  /// list and player.
  PlayerScore? get followedScore {
    final lines = _rowsLines;
    final theirs = file == null || lines == null ? null : _sidesIn(lines);
    if (theirs == null) return null;
    final shown = visible;
    final known = _score;
    if (known != null &&
        identical(known.theirs, theirs) &&
        identical(known.games, shown)) {
      return known.score;
    }
    var games = 0, wins = 0, draws = 0, losses = 0;
    for (final (index, game) in shown) {
      final side = theirs.of(lines![index].tags);
      if (side == null) continue;
      games++;
      switch (game.result) {
        case '½-½':
          draws++;
        case '1-0':
          side == Side.white ? wins++ : losses++;
        case '0-1':
          side == Side.black ? wins++ : losses++;
      }
    }
    final score = games == 0
        ? null
        : PlayerScore(games: games, wins: wins, draws: draws, losses: losses);
    _score = (theirs: theirs, games: shown, score: score);
    return score;
  }

  ({PlayerSides theirs, List<(int, GameSummary)> games, PlayerScore? score})?
  _score;

  /// Follows the player [typed] names from now on, or nobody when it is
  /// empty; the game on the board turns at once. Called with a name picked
  /// or submitted, never one half typed.
  void follow(String typed) {
    final name = typed.trim();
    final next = name.isEmpty ? const FollowNobody() : FollowPlayer(name);
    if (next == _perspective) return;
    _perspective = next;
    _orientedFor = null;
    // Following nobody gives the board back its own way round.
    if (next is FollowNobody && _session.flipped) _session.flip();
    _orient();
    _reading.capture();
    notifyListeners();
  }

  /// Turns the board to the followed player's side of the game on it, once
  /// per game: a flip the user makes afterwards stands.
  void _orient() {
    final lines = _session.chapter?.lines;
    final game = current;
    final key = (file, game);
    if (key == _orientedFor) return;
    _orientedFor = key;
    if (lines == null || game == null || game >= lines.length) return;
    final side = _sidesIn(lines)?.of(lines[game].tags);
    if (side != null && _session.orientation != side) _session.flip();
  }

  /// Another mode's document is not listed: a book of ten thousand lines
  /// would be summarised for a list nobody can see. Its games are when the
  /// viewer opens it ([opened]).
  void _summarise(List<ChapterLine>? before) {
    final lines = file == null ? null : _rowsLines;
    final listing = GameListing.of(lines ?? const [], before: before);
    if (!identical(listing, _listing)) _sorted = null;
    _listing = listing;
    _collectionPlayer = listing.player;
    _players = listing.players;
    _chapterOf = listing.chapterOf;
    _chapterSizes = listing.chapterSizes;
    _rows = listing.rows;
    _selection = null;
    _order = null;
  }

  /// The filter applied: the list is another list.
  void _followTheFilter() {
    if (_filter.revision == _filterSeen) return;
    _filterSeen = _filter.revision;
    _selection = null;
    _order = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reading.dispose();
    _session.removeListener(_followTheDocument);
    _filter.removeListener(_followTheFilter);
    super.dispose();
  }
}

/// How a player did over some games. A game with no result counts among the
/// [games] and nowhere else.
final class PlayerScore {
  const PlayerScore({
    required this.games,
    required this.wins,
    required this.draws,
    required this.losses,
  });

  final int games;
  final int wins;
  final int draws;
  final int losses;

  int get finished => wins + draws + losses;

  /// Points out of a hundred, a draw being half of one; null with no game
  /// finished.
  int? get percent =>
      finished == 0 ? null : ((wins + draws / 2) / finished * 100).round();
}

/// One chapter of the viewed file: its title and the games in it that match
/// the search, each with its place in the file.
final class ViewerChapter {
  const ViewerChapter(this.title, this.games, {required this.size});

  final String title;
  final List<(int, GameSummary)> games;

  /// How many games the chapter holds, whatever the search shows of it.
  final int size;
}
