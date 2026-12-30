import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/explorer_answer.dart';
import '../../chess/explorer_choice.dart';
import '../../chess/fen.dart';
import '../../chess/game_filter.dart';
import '../../chess/opening_index.dart' show indexedPlies;
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart';
import '../../chess/uci_move.dart';
import '../../diagnostics/log.dart';
import '../../net/lichess_explorer.dart';
import '../../storage/master_book.dart';
import '../../storage/master_games_import.dart' show bookPlies;
import '../../storage/settings_store.dart';
import '../book/book_moves.dart' show BookMove;
import '../document/document_session.dart';
import '../latest.dart';
import 'local_games.dart';
import 'whole_games.dart';

/// One move of the table: what the database counted, spelled for the
/// position on the board.
final class ExplorerRow {
  const ExplorerRow({
    required this.uci,
    required this.san,
    required this.games,
    required this.share,
    required this.white,
    required this.draws,
    required this.black,
    required this.after,
  });

  /// A move the player's book has here and the database does not list.
  ExplorerRow.unlisted(BookMove move)
    : this(
        uci: move.uci,
        san: move.san,
        games: 0,
        share: '',
        white: 0,
        draws: 0,
        black: 0,
        after: move.after,
      );

  final String uci;
  final String san;

  /// None for a move the database does not list ([ExplorerRow.unlisted]).
  final int games;

  /// `31%`, or `<1%`.
  final String share;

  final int white;
  final int draws;
  final int black;

  /// The position it leaves behind.
  final Fen after;
}

/// [answer]'s moves as rows of the table, each spelled for [fen]; a move that
/// cannot be played there is logged and left out.
List<ExplorerRow> explorerRows(Fen fen, ExplorerAnswer answer) {
  final rows = <ExplorerRow>[];
  for (final move in answer.moves) {
    final parsed = parseUci(move.uci);
    final node = parsed == null ? null : moveNode(fen, parsed);
    if (node == null) {
      log.w('read the explorer move ${move.uci} at ${fen.value}');
      continue;
    }
    rows.add(
      ExplorerRow(
        uci: move.uci,
        san: node.san,
        games: move.games,
        share: formatShare(move.games, answer.total),
        white: move.white,
        draws: move.draws,
        black: move.black,
        after: node.fen,
      ),
    );
  }
  return List.unmodifiable(rows);
}

sealed class ExplorerState {
  const ExplorerState();
}

/// Nothing is open.
final class ExplorerIdle extends ExplorerState {
  const ExplorerIdle();
}

/// The database has been asked and has not answered yet.
final class ExplorerAsking extends ExplorerState {
  const ExplorerAsking(this.source);

  final ExplorerSource source;
}

final class ExplorerShown extends ExplorerState {
  const ExplorerShown(this.rows, this.answer);

  /// Most played first.
  final List<ExplorerRow> rows;

  /// What the rows were made from, for the totals and the games list.
  final ExplorerAnswer answer;
}

/// The games on this machine are being read into a tree. [total] is 0
/// until it is known.
final class ExplorerReading extends ExplorerState {
  const ExplorerReading(this.done, this.total);

  final int done;
  final int total;
}

/// The database answered and had nothing, or was not asked because it
/// would have nothing.
final class ExplorerNothing extends ExplorerState {
  const ExplorerNothing(this.sentence);

  final String sentence;
}

enum ExplorerRecovery { login, download }

final class ExplorerFailed extends ExplorerState {
  const ExplorerFailed(this.sentence);

  final String sentence;
}

/// What the databases say about the position on the board.
///
/// Owns the choice of database (kept in the settings), the answers it has
/// had ([ExplorerAnswers], in memory for the session) and the state of the
/// one it is waiting for. Reads the [DocumentSession] for the position and
/// the chapter's moves; never holds a copy of either. Keeping a listed game
/// as a file is the [GameFetcher]'s.
///
/// A cursor that moves is answered from the cache at once or asked about a
/// quarter of a second after it comes to rest, so walking a line does not
/// send a request per ply. An online database is not asked past move 25, nor
/// deeper on a line where three positions in a row had nothing. TWIC is on
/// this machine and is asked everywhere; its table counts the games' first
/// [bookPlies] plies only, so past them the games themselves are gone
/// through ([WholeGames]), and until they are indexed an empty answer says
/// where the table stops. [everyGame] is the way on to the games. A fetch
/// that fails takes nothing away: what was cached stays cached, and a
/// retry that fails leaves the rows it was refreshing on the screen with
/// one line saying what went wrong.
///
/// `This file` and `My games` are trees of games on this machine
/// ([LocalGames]): the first look builds one, and after that every
/// position is answered at once, with no rest, no cache and no limit on
/// empty answers, since asking costs nothing.
final class Explorer extends ChangeNotifier {
  Explorer({
    required this._session,
    required this._settings,
    required this._databases,
    this.debounce = const Duration(milliseconds: 250),
    this.rememberChoice = true,
    this.first,
    ExplorerChoice? initialChoice,
  }) {
    _choiceNow = initialChoice ?? _settings.value.explorer;
    _session.anyChange.addListener(_followTheBoard);
    if (rememberChoice) _settings.addListener(_followTheSettings);
    _databases.thisFile.addListener(_followTheLocalGames);
    _databases.myGames.addListener(_followTheLocalGames);
    _databases.twicChanged?.addListener(_followTheMasterGames);
    _followTheBoard();
  }

  /// How long the cursor must rest before a database is asked.
  final Duration debounce;
  final bool rememberChoice;

  /// The database listed first, when not the book: a mode that is about
  /// one of them leads with it.
  final ExplorerSource? first;

  /// A second pane shares data access and the board, but owns its filters.
  /// A mode that starts on a database of its own passes it as [starting],
  /// and it is then the first one listed.
  Explorer independent({ExplorerSource? starting}) => Explorer(
    session: _session,
    settings: _settings,
    databases: _databases,
    debounce: debounce,
    rememberChoice: false,
    first: starting ?? first,
    initialChoice: starting == null
        ? choice
        : choice.copyWith(source: starting),
  );

  /// The deepest ply an online database is asked about.
  static const deepestPly = 50;

  /// How many moves of each game TWIC's table counts.
  static const countedMoves = bookPlies ~/ 2;

  final DocumentSession _session;
  final SettingsStore _settings;
  final ExplorerDatabases _databases;

  final _answers = ExplorerAnswers();
  var _choiceNow = ExplorerChoice.defaults;
  ExplorerState _state = const ExplorerIdle();
  String? _notice;
  ExplorerRecovery? _recovery;
  Timer? _rest;
  final _asks = Latest();
  ({GameTree? tree, NodePath at})? _board;

  /// Completed when what is being looked for is no longer wanted.
  var _dropped = Completer<void>();
  bool _disposed = false;

  ExplorerState get state => _state;

  /// One line beside the rows: a refresh that failed while they stayed.
  String? get notice => _notice;

  ExplorerRecovery? get recovery => _recovery;

  ExplorerChoice get choice => _choiceNow;

  /// TWIC stays discoverable when absent so its download can be offered.
  List<ExplorerSource> get sources => [
    ?first,
    for (final source in const [
      ExplorerSource.book,
      ExplorerSource.masters,
      ExplorerSource.lichess,
      ExplorerSource.twic,
      ExplorerSource.thisFile,
      ExplorerSource.myGames,
    ])
      if (source != first) source,
  ];

  /// What the chosen source's answers are over, when it is games on this
  /// machine: `40 games`, `12 of 40 games`. Null for the other databases.
  String? get summary => _databases.local(_choiceNow.source)?.summary;

  /// A retained widget must recheck local provenance at activation, including
  /// account admission that happened before the next listener notification.
  bool canPlay(ExplorerRow row) {
    if (_disposed || _state is! ExplorerShown) return false;
    if (!(_state as ExplorerShown).rows.contains(row)) return false;
    final local = _databases.local(_choiceNow.source);
    return local == null ||
        (local
                .answerAt(_session.cursor.fen)
                ?.moves
                .any((move) => move.uci == row.uci) ??
            false);
  }

  /// How many plies deep the position on the board is.
  int get ply => _session.cursor.fen.ply;

  /// The rules for the Databases page to find every game that reached the
  /// board's position, while TWIC is on show; null for the others.
  GameFilter? get everyGame =>
      _choiceNow.source != ExplorerSource.twic ||
          _state is! ExplorerNothing && _state is! ExplorerShown
      ? null
      : _choiceNow.classicalOnly
      ? classicalGames
      : GameFilter.none;

  /// Whether the rows on show are only of the games that got here by move
  /// [countedMoves].
  bool get countsFirstMoves => switch (_state) {
    ExplorerShown(:final answer) =>
      _choiceNow.source == ExplorerSource.twic &&
          ply >= bookPlies &&
          !answer.whole,
    _ => false,
  };

  /// Changes what is asked; the settings remember it.
  void choose(ExplorerChoice choice) {
    if (rememberChoice) {
      unawaited(_settings.update(_settings.value.copyWith(explorer: choice)));
    } else {
      _choiceNow = choice;
      _answers.resetEmpties();
      _followTheSession();
    }
  }

  /// Asks again, now, whatever the cache holds: the user's `Try again`.
  Future<void> retry() async {
    _notice = null;
    _recovery = null;
    final fen = _session.cursor.fen;
    if (_session.chapter == null) return;
    if (_databases.local(_choiceNow.source) case final games?) {
      games.forget();
      _followTheSession();
      return;
    }
    final choice = _choiceNow;
    if (choice.source == ExplorerSource.book) return;
    final line = _lineHere();
    // Taken now, while it is still this position's.
    final kept = _state is ExplorerShown ? _state : null;
    _answers
      ..forget(fen, choice)
      ..resetEmpties();
    // One turn of the event loop first: a move made along with the click
    // is asked about where the board went, not the position it left.
    await Future<void>.value();
    if (_disposed || fen != _session.cursor.fen || choice != _choiceNow) return;
    await _ask(fen, line, kept: kept);
  }

  void _followTheSettings() {
    final choice = _settings.value.explorer;
    if (choice == _choiceNow) return;
    _choiceNow = choice;
    _answers.resetEmpties();
    _followTheSession();
  }

  /// Asks again when the board is somewhere else or the document changed; a
  /// refusal, a flip or a save leaves the rows as
  /// they are. A move just written tells this twice, cursor then chapter,
  /// and is asked about once.
  void _followTheBoard() {
    final board = (tree: _session.tree, at: _session.cursor.value);
    final seen = _board;
    if (seen != null &&
        identical(seen.tree, board.tree) &&
        seen.at == board.at) {
      return;
    }
    _board = board;
    _followTheSession();
  }

  void _drop() {
    _rest?.cancel();
    _dropped.complete();
    _dropped = Completer();
  }

  void _followTheSession() {
    if (_disposed) return;
    _drop();
    // No pane shows the table: nothing is sent to a database or built for
    // it. The first pane to show it asks about the board then.
    if (!hasListeners) {
      _board = null;
      return;
    }
    // A line beside the rows is about the rows it came with; what is shown
    // next says its own.
    _notice = null;
    _recovery = null;
    // The book is the Book pane's own ([RepertoireTree]): nothing to ask.
    if (_session.chapter == null || _choiceNow.source == ExplorerSource.book) {
      _show(const ExplorerIdle());
      return;
    }
    final fen = _session.cursor.fen;
    if (_databases.local(_choiceNow.source) case final games?) {
      _showLocal(fen, games);
      return;
    }
    final cached = _answers.at(fen, _choiceNow);
    if (cached != null) {
      _show(_shown(fen, cached));
      return;
    }
    final line = _lineHere();
    final online = _choiceNow.source != ExplorerSource.twic;
    if (online && fen.ply > deepestPly) {
      _show(const ExplorerNothing('The database is not asked past move 25.'));
      return;
    }
    if (online && _answers.pastEmpties(line)) {
      _show(const ExplorerNothing('No games found for this position.'));
      return;
    }
    _show(ExplorerAsking(_choiceNow.source));
    // No rest is no timer: a test's clock has nothing left pending.
    if (debounce == Duration.zero) {
      unawaited(_ask(fen, line));
    } else {
      _rest = Timer(debounce, () => unawaited(_ask(fen, line)));
    }
  }

  /// How the board got where it is, from the document's root.
  ExplorerLine _lineHere() {
    final tree = _session.tree;
    return ExplorerLine(tree?.rootFen ?? _session.cursor.fen, [
      for (final move
          in tree?.lineTo(_session.cursor.value) ?? const <MoveNode>[])
        move.uci,
    ]);
  }

  /// A tree being built answers from the one it had, when it had one.
  void _showLocal(Fen fen, LocalGames games) {
    games.want();
    final state = games.state;
    // A rebuild that failed leaves the rows it had, with the failure
    // beside them and Try again.
    _notice = switch (state) {
      TreeBuilt(:final notice) => notice,
      TreeFailed(:final sentence) => sentence,
      _ => null,
    };
    final answer = games.answerAt(fen);
    // No rows to put it beside: the part that could not be read is the
    // answer, with Try again, not "no games".
    if (_notice case final problem? when answer?.isEmpty ?? true) {
      _show(ExplorerFailed(problem));
      return;
    }
    if (answer != null) {
      _show(_shown(fen, answer));
      return;
    }
    _show(switch (state) {
      TreeReading(:final done, :final total) => ExplorerReading(done, total),
      TreeUnbuilt() => const ExplorerReading(0, 0),
      TreeEmpty(:final sentence) => ExplorerNothing(sentence),
      TreeFailed(:final sentence) => ExplorerFailed(sentence),
      TreeBuilt() => ExplorerNothing(_nothingAt(fen)),
    });
  }

  /// A local tree was built, rebuilt or narrowed: the table follows when it
  /// is the one on show.
  void _followTheLocalGames() {
    if (_choiceNow.source.local) _followTheSession();
  }

  /// The master games were added to, indexed or deleted: what TWIC said of
  /// any position may be otherwise now.
  void _followTheMasterGames() {
    _answers.forgetAll(ExplorerSource.twic);
    if (_choiceNow.source == ExplorerSource.twic) _followTheSession();
  }

  /// Asks the chosen database about [fen], reached by [line]; the games on
  /// this machine are answered by [_showLocal] and never come here. [kept]
  /// is what stays on the screen if the answer does not come, with a line
  /// saying so.
  Future<void> _ask(Fen fen, ExplorerLine line, {ExplorerState? kept}) async {
    final ticket = _asks.begin();
    final dropped = _dropped;
    final choice = _choiceNow;
    if (kept == null) _show(ExplorerAsking(choice.source));
    ExplorerAnswer? answer;
    String? problem;
    ExplorerRecovery? recovery;
    try {
      (answer, problem, recovery) = await _databases.ask(
        fen,
        choice,
        cancel: dropped.future,
      );
    } on Object catch (error) {
      log.e('ask ${choice.source.title} about ${fen.value}', error);
      problem = 'Could not ask ${choice.source.title}.';
    }
    if (ticket.overtaken) return;
    // A lookup in the games stopped half way has nothing to remember.
    if (choice.source == ExplorerSource.twic && dropped.isCompleted) return;
    if (answer != null) _answers.remember(fen, choice, answer, line);
    // The board has moved on, or another database was chosen: what is on
    // the screen now is about somewhere else, and a failure here is not.
    if (fen != _session.cursor.fen || choice != _choiceNow) return;
    _recovery = recovery;
    if (answer == null) {
      if (kept != null) {
        _notice = problem;
        _show(kept);
      } else {
        _show(ExplorerFailed(problem ?? 'Could not ask the database.'));
      }
      return;
    }
    // The board came back to [fen] while this was out, and rests there to
    // ask what has just been answered.
    _rest?.cancel();
    _show(_shown(fen, answer));
  }

  ExplorerState _shown(Fen fen, ExplorerAnswer answer) {
    // Every game may have ended here: there are no moves, but there are games.
    if (answer.isEmpty && answer.games.isEmpty) {
      return ExplorerNothing(_nothingAt(fen, whole: answer.whole));
    }
    return ExplorerShown(explorerRows(fen, answer), answer);
  }

  /// What an empty answer means: the tables of games on this machine know
  /// only the games' first moves, so past them they never say that there are
  /// no games.
  String _nothingAt(Fen fen, {bool whole = false}) {
    if (_choiceNow.source != ExplorerSource.twic) {
      return _choiceNow.source.local && fen.ply >= indexedPlies
          ? 'Only the first ${indexedPlies ~/ 2} moves of each game are counted.'
          : 'No games found for this position.';
    }
    final games = _choiceNow.classicalOnly
        ? 'classical TWIC games'
        : 'TWIC games';
    if (whole) return 'No $games reached this position.';
    if (fen.ply >= bookPlies) {
      return 'The TWIC table stops at move $countedMoves.';
    }
    return 'No $games reached this position by move $countedMoves.';
  }

  void _show(ExplorerState state) {
    _state = state;
    notifyListeners();
  }

  /// The first pane to show the table brings it to the board, once the
  /// frame that built it is over: asked while no pane showed it, nothing
  /// was sent.
  @override
  void addListener(VoidCallback listener) {
    final first = !hasListeners;
    super.addListener(listener);
    if (!first) return;
    scheduleMicrotask(() {
      if (_disposed || !hasListeners) return;
      _board = null;
      _followTheBoard();
    });
  }

  /// The last pane gone: a rest still running is not asked about, and what
  /// was on show is not shown again for another board.
  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_disposed || hasListeners) return;
    _drop();
    _board = null;
    _state = const ExplorerIdle();
    _notice = null;
    _recovery = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _asks.close();
    _drop();
    _session.anyChange.removeListener(_followTheBoard);
    _settings.removeListener(_followTheSettings);
    _databases.thisFile.removeListener(_followTheLocalGames);
    _databases.myGames.removeListener(_followTheLocalGames);
    _databases.twicChanged?.removeListener(_followTheMasterGames);
    super.dispose();
  }
}

/// How the board got to a position: the document's root and the moves from
/// it, as UCI. Two positions as deep as each other on different branches
/// are on different lines, which is what the empty answers are counted by.
final class ExplorerLine {
  ExplorerLine(this.root, Iterable<String> moves)
    : moves = List.unmodifiable(moves);

  final Fen root;
  final List<String> moves;

  /// Whether this line goes on past the end of [other]: the same root,
  /// [other]'s moves first, and at least one more.
  bool continues(ExplorerLine other) =>
      root == other.root &&
      moves.length > other.moves.length &&
      listEquals(moves.sublist(0, other.moves.length), other.moves);
}

/// What the databases have answered this session, and what that says about
/// asking deeper.
///
/// Answers are kept by choice and position, the oldest dropped past
/// [cacheSize]. Empty answers are counted along a line: each one further
/// down the line of the last adds to the run, and after
/// [emptiesBeforeStopping] of them nothing further down that line is
/// asked — a line that left the database three positions ago will not come
/// back into it. A non-empty answer, or an empty one off that line, starts
/// the count again.
///
/// Example: empty answers at plies 8, 9 and 10 of one line stop the asking
/// at ply 11 and below on it; the user stepping back to ply 7, or into
/// another branch however deep, is asked about as usual.
final class ExplorerAnswers {
  /// How many answers are kept.
  static const cacheSize = 2000;

  /// How many empty answers in a row, each deeper than the last, stop the
  /// asking on that line.
  static const emptiesBeforeStopping = 3;

  final _cache = <String, ExplorerAnswer>{};
  int _emptyRun = 0;
  ExplorerLine? _emptyLine;

  ExplorerAnswer? at(Fen fen, ExplorerChoice choice) =>
      _cache[_key(fen, choice)];

  /// Keeps [answer] and counts it if it is empty. [line] is how the board
  /// got to [fen].
  void remember(
    Fen fen,
    ExplorerChoice choice,
    ExplorerAnswer answer,
    ExplorerLine line,
  ) {
    _cache[_key(fen, choice)] = answer;
    while (_cache.length > cacheSize) {
      _cache.remove(_cache.keys.first);
    }
    if (!answer.isEmpty) {
      _emptyRun = 0;
      return;
    }
    _emptyRun = _goesOn(line) ? _emptyRun + 1 : 1;
    _emptyLine = line;
  }

  /// Drops the answer for [fen], so the next ask goes to the database.
  void forget(Fen fen, ExplorerChoice choice) =>
      _cache.remove(_key(fen, choice));

  /// Drops everything [source] has answered.
  void forgetAll(ExplorerSource source) =>
      _cache.removeWhere((key, _) => key.startsWith('${source.name}|'));

  /// The line's empty answers no longer stop anything: the user asked again
  /// or asked another database.
  void resetEmpties() => _emptyRun = 0;

  /// Whether the position [line] reaches is past the empty answers on it,
  /// and so not worth asking about.
  bool pastEmpties(ExplorerLine line) =>
      _emptyRun >= emptiesBeforeStopping && _goesOn(line);

  bool _goesOn(ExplorerLine line) {
    final last = _emptyLine;
    return last != null && line.continues(last);
  }

  String _key(Fen fen, ExplorerChoice choice) =>
      '${choice.key}|${fen.position}';
}

/// The databases the explorer can ask: Lichess's two over the network, the
/// master book (TWIC) on this machine, and the two trees built from games
/// on this machine — the open file's and the user's own. Says how to reach
/// each one for a position or for one game's moves, and puts what went
/// wrong in a sentence; the network and the book hold nothing between
/// asks.
final class ExplorerDatabases {
  const ExplorerDatabases({
    required this._lichess,
    required this._book,
    required this.thisFile,
    required this.myGames,
    this._whole,
    this.twicChanged,
  });

  final LichessExplorer _lichess;
  final MasterBook _book;

  /// The master games read whole, where [_book] stops; null for none.
  final WholeGames? _whole;

  /// Notifies when the games on this machine that TWIC's answers are over
  /// change; null when they never do.
  final Listenable? twicChanged;

  /// `This file`: the open document's games ([FileTree]).
  final LocalGames thisFile;

  /// `My games`: the user's saved games ([MyGamesTree]).
  final SavedGames myGames;

  /// The tree [source] is answered from, when it is one on this machine.
  LocalGames? local(ExplorerSource source) => switch (source) {
    ExplorerSource.thisFile => thisFile,
    ExplorerSource.myGames => myGames,
    _ => null,
  };

  /// What [choice] says about [fen], or the sentence saying why there is
  /// no answer: the online databases and TWIC, not the trees on this
  /// machine. A network failure names TWIC when the book is here.
  ///
  /// Past the first [bookPlies] plies, which are all TWIC's table counts,
  /// and at a position none of its games had reached by then, the games
  /// themselves are gone through when they are indexed; [cancel] stops that.
  Future<(ExplorerAnswer?, String?, ExplorerRecovery?)> ask(
    Fen fen,
    ExplorerChoice choice, {
    Future<void>? cancel,
  }) async {
    if (choice.source == ExplorerSource.twic) {
      return switch (await _book.lookup(
        fen,
        classicalOnly: choice.classicalOnly,
      )) {
        BookFound(:final answer) => (
          answer.isEmpty || fen.ply >= bookPlies
              ? await _whole?.lookup(
                      fen,
                      classicalOnly: choice.classicalOnly,
                      cancel: cancel,
                    ) ??
                    answer
              : answer,
          null,
          null,
        ),
        BookAbsent() => (
          null,
          'Download the TWIC database to explore master games offline.',
          ExplorerRecovery.download,
        ),
        BookUnreadable() => (
          null,
          'The master database could not be read.',
          null,
        ),
        BookClassicalIncomplete() => (
          null,
          'The classical index for this database is not built. '
              'Turn off Classical OTB only to see all games.',
          null,
        ),
      };
    }
    switch (await _lichess.fetch(ExplorerQuery(fen, choice))) {
      case ExplorerFetched(:final answer):
        return (answer, null, null);
      case ExplorerNotFetched(:final problem, :final sentence):
        final offline =
            problem == ExplorerProblem.unreachable && await _book.available();
        return (
          null,
          offline ? '$sentence TWIC works offline.' : sentence,
          problem == ExplorerProblem.rejected ? ExplorerRecovery.login : null,
        );
    }
  }

  /// The PGN of [game] from the database that listed it, or null when it
  /// could not be had. A game of `This file` is already open, and is not
  /// fetched.
  Future<String?> gamePgn(ExplorerGame game, ExplorerSource source) async =>
      switch (source) {
        ExplorerSource.twic => _book.gamePgn(game.id),
        ExplorerSource.masters || ExplorerSource.lichess => _lichess.gamePgn(
          game.id,
          masters: source == ExplorerSource.masters,
        ),
        ExplorerSource.myGames => myGames.gamePgn(game.id),
        ExplorerSource.thisFile || ExplorerSource.book => null,
      };
}
