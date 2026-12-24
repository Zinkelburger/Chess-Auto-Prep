import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../chess/explorer_answer.dart' show ExplorerGame;
import '../chess/explorer_choice.dart' show ExplorerSource;
import '../chess/fen.dart';
import '../chess/lichess_game_link.dart';
import '../chess/pgn/analysis_board.dart' as boards;
import '../chess/pgn/chapter.dart';
import '../chess/pgn/game_tree.dart' show NodePath;
import '../chess/pgn/study.dart' show ChapterDraft;
import '../chess/pgn/tree_edit.dart' show pathAlong;
import '../diagnostics/log.dart';
import '../features/library/library.dart';
import '../features/library/library_messages.dart';
import '../features/library/library_state.dart';
import '../features/my_games/my_games_part.dart';
import '../features/pgn_viewer/pgn_viewer.dart';
import '../features/study/studies.dart';
import '../features/study/studies_state.dart';
import '../features/study/study_actions.dart';
import '../storage/chapter_files.dart';
import '../storage/document_repository.dart';
import '../storage/saved_place.dart';
import '../ui/status_bar.dart' show StatusAction;
import '../workspace/book/books.dart';
import '../workspace/document/chapter_commands.dart';
import '../workspace/document/document_actions.dart' show gameText;
import '../workspace/document/document_history.dart' show KeptBoard;
import '../workspace/document/document_session.dart';
import '../workspace/document/draft_keeper.dart';
import '../workspace/document/save_copy.dart';
import '../workspace/document/session_results.dart';
import '../workspace/explorer/game_fetcher.dart';
import '../workspace/latest.dart';
import 'document_tabs.dart';
import 'exit_guard.dart';
import 'mode.dart';
import 'place.dart';
import 'request_result.dart';
import 'window_input.dart';

export 'place.dart';
export 'request_result.dart';

part 'analysis_requests.dart';
part 'import_requests.dart';
part 'my_games_requests.dart';

/// The window's cross-mode requests: which mode fills the left column, the
/// one line the status bar says, and every way a document comes onto the
/// board or leaves it — a list's click, a file from the desktop, the
/// clipboard, a game the explorer lists.
///
/// Each document request goes through the same door, [open]: the draft of
/// the document being left is asked about first ([ExitGuard]), the session
/// opens the file, and what came of it is said. The requests do not queue
/// or refuse repeats: the latest one the user made wins. The session's own
/// ticket settles two reads; a request that waits before it reaches the
/// session — for a download, a copy into Documents, a file dialog, the
/// leave question — goes no further once a later one was made. An
/// overtaken request drops without a word.
final class WorkspaceRequests extends ChangeNotifier {
  WorkspaceRequests({
    required DocumentSession session,
    required DocumentRepository store,
    required this._library,
    required this._viewer,
    required this._games,
    required this._leaving,
    required this._input,
    required this._books,
    required this._studies,
    DraftKeeper? drafts,
    ChapterRef? puzzleSet,
  }) : _session = session {
    myGames = MyGamesRequests._(this, puzzleSet);
    documents = DocumentTabs(
      session: session,
      store: store,
      requests: this,
      drafts: drafts,
    );
  }

  late final DocumentTabs documents;

  /// What My games has up, and the ways between its games and its puzzles.
  late final MyGamesRequests myGames;

  void _partChanged() => notifyListeners();

  /// The analysis board's own requests.
  late final analysis = AnalysisRequests._(this);

  /// The requests that make a repertoire of a file or the clipboard.
  late final imports = ImportRequests._(this);

  final DocumentSession _session;
  final Books _books;
  final Studies _studies;
  final Library _library;
  final PgnViewer _viewer;
  final GameFetcher _games;

  /// Asked before another document takes the screen, so words the file
  /// never took are not carried off it without the user saying so.
  final ExitGuard _leaving;
  final WindowInput _input;

  /// The questions put to the user and the clipboard, for a mode that
  /// reads it on its own, as the Bughouse mode's paste does.
  WindowInput get input => _input;

  var _mode = Mode.repertoires;
  String? _status;
  StatusAction? _statusAction;
  bool _statusIsProblem = true;
  bool _disposed = false;

  /// The requests that put something on the board or take it off, so one
  /// that waited can tell a later one was made meanwhile.
  final _asked = Latest();

  /// Overtaken each time the user chooses a mode; [_sinceChoice] is the
  /// latest request's ticket of it, taken as that request started.
  final _chosen = Latest();
  Ticket? _sinceChoice;

  /// The mode the request under way puts its document up for, which may not
  /// be the one on screen when it arrives; null once it is over ([_ask]).
  Mode? _askedFor;
  Mode? get awaiting => _askedFor;

  Mode get mode => _mode;

  /// The mode a document coming up now is for: the one that asked for it.
  /// Null when nobody did and a page is on screen, which has no documents.
  Mode? get boardMode => _askedFor ?? (onPage ? null : _mode);

  /// Whether Repertoires is on Train: the third state of the switch at the
  /// foot of its card, kept while another mode is up.
  bool _training = false;
  bool get training => _mode == Mode.repertoires && _training;

  /// Whether the list of Repertoires shows an opening book to edit in place
  /// of the repertoires.
  bool get editingBooks => _editingBooks;
  bool _editingBooks = false;

  /// Counts the times the opening books were asked for, so the list column
  /// comes out for them each time.
  int get booksAsked => _booksAsked;
  int _booksAsked = 0;

  /// Whether the last run's file is still on its way to the board. What the
  /// trainer was left on does not follow it.
  bool get resuming => _resuming;
  bool _resuming = false;

  /// Turns Repertoires to Train, or back to its chapter. Like Read and Edit
  /// it is a side of the card, so Back does not stop at it.
  void train(bool on) {
    if (_disposed || _mode != Mode.repertoires || on == _training) return;
    _training = on;
    notifyListeners();
  }

  /// A ticket a newer request overtakes.
  Ticket get navigation => _asked.now;

  /// A ticket the user choosing a mode ([switchTo]) overtakes.
  Ticket get modeChoice => _chosen.now;

  /// What the bar under the top bar says; null when it says nothing.
  String? get status => _status;

  /// The button beside [status], when it names a way out.
  StatusAction? get statusAction => _statusAction;

  /// Whether [status] says what could not be done, rather than where an
  /// outcome the user asked for went.
  bool get statusIsProblem => _statusIsProblem;

  /// What each mode with a page has open from it, by id: the person in
  /// Players. A mode with nothing here is on its page.
  final _opened = <Mode, String>{};

  /// What an id in [_opened] is called; set by the owner of those things.
  String? Function(Mode mode, String id)? openedName;

  /// What [mode] has open from its page, or null while it is on it.
  String? opened(Mode mode) => _opened[mode];

  /// Whether [mode] is on a page rather than the board.
  bool onPageIn(Mode mode) => switch (mode.shape) {
    ModeShape.board => false,
    ModeShape.page => true,
    ModeShape.pageAndBoard => !_opened.containsKey(mode),
  };

  /// Whether a page fills the window rather than the board.
  bool get onPage => onPageIn(_mode);

  /// The user goes to [mode] as they left it, on its page or with the same
  /// thing open: its left column, and on the board the document it had up
  /// last, or an empty analysis board when it had none
  /// ([DocumentTabs.entered]). Another mode's document never comes along;
  /// a draft stays in its tab. Back comes here again, or to [from]: where
  /// the user was before a tab of [mode] put its document up.
  void switchTo(Mode mode, {Place? from}) =>
      _go(mode, _opened[mode], from: from);

  /// The user opens [id] on [mode]'s board, from its page or anywhere else.
  void openFromPage(Mode mode, String id, {Place? from}) =>
      _go(mode, id, from: from);

  /// The user goes to [mode]'s page.
  void showPage(Mode mode) => _go(mode, null);

  void _go(Mode mode, String? opened, {Place? from}) {
    if (_disposed) return;
    // A document still on its way to another mode does not pull the user
    // back from the one they went to, even the one they were in.
    _chosen.cancel();
    // Nor does it come up on the board of another one. Behind a page it
    // does, and is there when they go to its mode.
    final onBoard = opened != null || mode.shape == ModeShape.board;
    if (onBoard && _askedFor != null && _askedFor != mode) cancelPending();
    if (mode == _mode && opened == _opened[mode]) return;
    _remember(from ?? _here);
    _mode = mode;
    _setOpened(mode, opened);
    notifyListeners();
    unawaited(documents.entered(mode));
  }

  void _setOpened(Mode mode, String? id) =>
      id == null ? _opened.remove(mode) : _opened[mode] = id;

  /// What [mode] had open is gone: it is on its page, and there is no going
  /// back to what was open.
  void openedGone(Mode mode) {
    if (_disposed || _opened.remove(mode) == null) return;
    notifyListeners();
  }

  /// [mode] on screen for a document a request is about to put up in it,
  /// and how to put the mode it was asked from, Back and Forward back when
  /// it does not come after all. A mode the user has gone to since stays.
  VoidCallback _showModeFor(Mode mode) {
    final left = _mode;
    _askedFor = mode;
    if (_disposed || mode == left) return () {};
    final back = [..._back];
    final forward = [..._forward];
    final trained = _training;
    _showMode(mode);
    return () {
      if (_disposed || _mode != mode || _modeChosenSince) return;
      _back
        ..clear()
        ..addAll(back);
      _forward
        ..clear()
        ..addAll(forward);
      _mode = left;
      _training = trained;
      notifyListeners();
    };
  }

  /// [mode] on screen for a document a request is about to put up in it,
  /// so the mode's own is not brought back first. A chapter put up in
  /// Repertoires is there to be read.
  void _showMode(Mode mode) {
    if (_disposed || mode == _mode) return;
    _remember(_here);
    _mode = mode;
    if (mode == Mode.repertoires) _training = false;
    notifyListeners();
  }

  /// Where the window is, as the settings keep it for the next launch.
  SavedPlace get place {
    final source = onPage || _session.isScratch ? null : _session.source;
    return SavedPlace(
      mode: onPage
          ? _mode.name
          : training
          ? Mode.trainingName
          : myGames.puzzling
          ? Mode.puzzlesName
          : _mode.boardName,
      path: source?.path,
      section: source?.section,
      game: source == null ? null : _session.game,
      player: _opened[Mode.players],
    );
  }

  /// Opens where the last run was left: its mode at once, so the window
  /// comes up on it, then its file. A file gone since leaves the mode on an
  /// empty board with nothing said, and Back has nowhere to go.
  Future<void> resume(SavedPlace? place) async {
    if (_disposed || place == null) return;
    final kept = Mode.kept(place.mode);
    if (kept == null) return;
    final mode = kept.mode;
    // Left on its page, Players has nobody open, whoever was before.
    final player = kept.page && mode == Mode.players ? null : place.player;
    final path = place.path;
    final puzzles =
        kept.puzzles || path != null && path == myGames.puzzleSet?.path;
    if (mode != _mode ||
        player != _opened[Mode.players] ||
        kept.training ||
        kept.books ||
        mode == Mode.myGames) {
      _mode = mode;
      _training = kept.training;
      _editingBooks = kept.books;
      if (mode == Mode.myGames) {
        myGames._part = puzzles ? MyGamesPart.puzzles : MyGamesPart.games;
      }
      _resuming = kept.training && path != null;
      _setOpened(Mode.players, player);
      notifyListeners();
    }
    try {
      await _resumeFile(place, mode);
    } finally {
      _resuming = false;
    }
  }

  Future<void> _resumeFile(SavedPlace place, Mode mode) async {
    if (onPage) return;
    final path = place.path;
    if (path == null) return documents.startEmpty(mode);
    final ticket = _nextRequest(mode);
    final ref = ChapterRef.at(path, section: place.section);
    // The empty board the window was made with, which the file replaces.
    final blank = documents.tabs.selected;
    // The user may go to another mode while it is read: it waits in its tab.
    documents.bringBack([place]);
    final result = mode == Mode.pgnViewer
        ? await _inViewer(ticket, ref)
        : await _open(ticket, ref, game: place.game);
    if (_disposed || ticket.overtaken) return;
    _askedFor = null;
    if (result is RequestDone) {
      documents.carry(mode);
      // Moves played on it while the file was read keep it open.
      return documents.closeIfBlank(blank);
    }
    if (result is RequestRefused) {
      say(null);
      documents.drop(place);
    }
    documents.startEmpty(mode);
  }

  /// The opening books in the list of Repertoires, at the one in use: where
  /// every "Edit opening books" goes.
  void editBooks() {
    if (_disposed) return;
    if (_books.chosen case final chosen?) _books.edit(chosen);
    _booksAsked++;
    _editingBooks = true;
    if (_mode == Mode.repertoires) notifyListeners();
    switchTo(Mode.repertoires);
  }

  /// The repertoires back in their list, from the opening books.
  void closeBooks() {
    if (_disposed || !_editingBooks) return;
    _editingBooks = false;
    notifyListeners();
  }

  /// The documents Back and Forward know go by other names now, those
  /// [nowAt] has one for.
  void placesMoved(ChapterRef? Function(ChapterRef) nowAt) {
    if (_disposed) return;
    for (final places in [_back, _forward]) {
      for (final (i, place) in places.indexed) {
        final to = place.source == null ? null : nowAt(place.source!);
        if (to != null) places[i] = place.at(to);
      }
    }
  }

  /// How many places Back and Forward keep.
  static const historyLimit = 30;

  final _back = <Place>[];
  final _forward = <Place>[];

  /// Where Back goes, or null when there is nowhere.
  Place? get backTo => _back.lastOrNull;

  /// Where Forward goes, or null when there is nowhere.
  Place? get forwardTo => _forward.lastOrNull;

  /// Where the user is now, for a jump that changes the mode only once its
  /// document is up ([switchTo]'s `from`).
  Place get here => _here;

  Place get _here => onPage ? Place(mode: _mode) : _onBoard;

  /// The mode on screen and the document up in it. While the mode waits for
  /// one, the board still shows another mode's, which is no part of it.
  Place get _onBoard {
    final own = documents.modeOnBoard == _mode;
    final source = own ? _session.source : null;
    return Place(
      mode: _mode,
      training: training,
      gamesPart: _mode == Mode.myGames ? myGames.part : null,
      opened: _opened[_mode],
      openedName: switch (_opened[_mode]) {
        final id? => openedName?.call(_mode, id),
        null when _mode == Mode.myGames && myGames.isSet(source) =>
          MyGamesPart.puzzles.label,
        null => null,
      },
      source: source,
      game: own ? _session.game : null,
      cursor: own ? _session.cursor.value : const NodePath.root(),
      scratch: own && _session.isScratch,
      board: own && _session.isScratch ? _session.analysisPage : null,
    );
  }

  /// Keeps where the user is before a jump takes them elsewhere. Going
  /// somewhere new forgets the places Forward had.
  void _remember(Place here) {
    if (_back.lastOrNull case final last? when last.sameAs(here)) {
      _back.removeLast();
    }
    _back.add(here);
    if (_back.length > historyLimit) _back.removeAt(0);
    _forward.clear();
  }

  /// Back to the place before the last jump: its mode, its document and
  /// where in it. A file gone since is left out and the mode alone comes.
  Future<RequestResult> back() => _travel(_back, _forward);

  /// Forward again, after Back.
  Future<RequestResult> forward() => _travel(_forward, _back);

  Future<RequestResult> _travel(List<Place> from, List<Place> to) async {
    if (_disposed || from.isEmpty) return const RequestDropped();
    return _ask((ticket) => _travelled(ticket, from, to));
  }

  Future<RequestResult> _travelled(
    Ticket ticket,
    List<Place> from,
    List<Place> to,
  ) async {
    final place = from.last;
    // The draft question comes before anything moves, so staying with an
    // unsaved draft leaves the window, its mode and both lists as they were.
    Go? leave;
    if (!_alreadyAt(place)) {
      // A note still in its editor is part of the draft asked about.
      _session.snapshot();
      final answer = await _leaving.mayLeaveDocument();
      if (ticket.overtaken ||
          answer is! Go ||
          !identical(from.lastOrNull, place)) {
        return const RequestDropped();
      }
      leave = answer;
    }
    from.removeLast();
    to.add(_here);
    final putBack = _showModeOf(place);
    // A page, and what was open found gone, leave the board as it is.
    if (onPage) return const RequestDone();
    // Dropped and not overtaken, the document did not come after all — the
    // file will not take words typed since the question — and the window
    // and both lists are put back. A file gone since is refused, and the
    // mode comes with what it has up.
    RequestResult stayed(RequestResult result) {
      if (result is! RequestDropped || ticket.overtaken) return result;
      if (_modeChosenSince) return result;
      to.removeLast();
      from.add(place);
      putBack();
      return result;
    }

    if (place.scratch) return stayed(await _boardAgain(ticket, place, leave));
    final source = place.source;
    if (source == null) return _nothingUp(const RequestDone());
    // The viewer is told its file again, as when it was read there first,
    // so its game list and reading place come back with it.
    // A file the viewer still names but the board left (for a repertoire,
    // say) lost its filter with the board: its reading place restores it.
    final viewing = place.mode == Mode.pgnViewer;
    final away = _session.source != source;
    final saved = viewing ? await _viewer.savedPlace(source) : null;
    if (_disposed || ticket.overtaken) return const RequestDropped();
    final game = documents.onFile(source, place.game);
    final result = await _open(ticket, source, game: game, left: leave);
    if (_disposed || result is! RequestDone) return stayed(result);
    await documents.restoreParked(source);
    if (_disposed || ticket.overtaken) return const RequestDropped();
    if (viewing && ticket.current && (away || _viewer.file != source)) {
      await _viewer.opened(
        source,
        place: saved,
        keepQuery: true,
        currentRequest: () => ticket.current,
      );
      if (_disposed || ticket.overtaken) return const RequestDropped();
    }
    if (place.game case final game? when _session.game != game) {
      _session.showGame(game);
    }
    documents.carry(place.mode);
    _session.cursor.goTo(place.cursor);
    return result;
  }

  /// The analysis board [place] had, up again in its mode.
  Future<RequestResult> _boardAgain(
    Ticket ticket,
    Place place,
    Go? left,
  ) async {
    final result = _atBoard(place)
        ? const RequestDone()
        : await analysis._analysisBoard(ticket, page: place.board, left: left);
    if (!_disposed && result is RequestDone) documents.carry(place.mode);
    return result;
  }

  /// The mode of [place] on screen, with what it had open from its page, and
  /// how to put back what was.
  VoidCallback _showModeOf(Place place) {
    final left = _mode;
    final opened = {..._opened};
    final trained = _training;
    final part = myGames._part;
    _mode = place.mode;
    if (_mode.shape != ModeShape.page) _askedFor = _mode;
    if (_mode == Mode.repertoires) _training = place.training;
    if (place.gamesPart case final shown?) myGames._part = shown;
    if (_mode.shape == ModeShape.pageAndBoard) _setOpened(_mode, place.opened);
    notifyListeners();
    return () {
      _mode = left;
      _training = trained;
      myGames._part = part;
      _opened
        ..clear()
        ..addAll(opened);
      notifyListeners();
    };
  }

  /// Whether going to [place] leaves the document on the board where it is,
  /// so there is no draft to ask about.
  bool _alreadyAt(Place place) => switch (place) {
    Place(scratch: true) => _atBoard(place),
    Place(:final source?) =>
      source == _session.source && place.game == _session.game,
    _ => true,
  };

  /// Whether the analysis board [place] had is the one up.
  bool _atBoard(Place place) =>
      _session.isScratch &&
      (place.board == null || identical(place.board, _session.analysisPage));

  /// Puts [sentence] in the bar, with [action] beside it, or clears it:
  /// what a command came to when it did not do what was asked, or, with
  /// [problem] false, where the result of one that worked went.
  void say(String? sentence, {StatusAction? action, bool problem = true}) {
    if (_disposed ||
        (sentence == _status &&
            action == _statusAction &&
            problem == _statusIsProblem)) {
      return;
    }
    _status = sentence;
    _statusAction = sentence == null ? null : action;
    _statusIsProblem = problem;
    notifyListeners();
  }

  /// Puts [ref] on the board, on [game] for a file read game by game.
  ///
  /// Clicking what is already open is not leaving it, so nothing is asked.
  /// When the user answered the draft question by saving a copy, the bar
  /// says where those words went. It comes up for [mode]: the one that asks,
  /// unless another is named, wherever the user is when it arrives.
  Future<RequestResult> open(ChapterRef ref, {int? game, Mode? mode}) =>
      _ask((ticket) => _open(ticket, ref, game: game), mode: mode);

  /// [ref] up in [mode], whichever mode asked. The draft question comes
  /// first, so staying leaves the window, its mode and Back as they were;
  /// then [mode] comes on screen, so the document comes up as its own; a
  /// document that does not come after all — refused, or overtaken by
  /// nothing the user asked for — puts the mode it was asked from back.
  Future<RequestResult> _openIn(
    Mode mode,
    Ticket ticket,
    ChapterRef ref, {
    int? game,
  }) async {
    bool dropped() => ticket.overtaken || _modeChosenSince && _mode != mode;
    if (dropped()) return const RequestDropped();
    Go? left;
    if (ref != _session.source || game != _session.game) {
      final answer = await _leaving.mayLeaveDocument();
      if (dropped() || answer is! Go) return const RequestDropped();
      left = answer;
    }
    final undo = _showModeFor(mode);
    final result = await _open(ticket, ref, game: game, left: left);
    if (!ticket.current) return result;
    // A document already up was handed over: it is [mode]'s from now on.
    result is RequestDone ? documents.carry(mode) : undo();
    return result;
  }

  /// [open] for the request counted as [ticket]; [left] is the answer to the
  /// draft question when the caller asked it.
  Future<RequestResult> _open(
    Ticket ticket,
    ChapterRef ref, {
    int? game,
    Go? left,
  }) async {
    if (ticket.overtaken) return const RequestDropped();
    if (ref == _session.source && game == _session.game) {
      return const RequestDone();
    }
    final leave = left ?? await _leaving.mayLeaveDocument();
    if (ticket.overtaken || leave is! Go) return const RequestDropped();
    final result = await _session.open(ref, game: game, copy: leave.copy);
    if (ticket.overtaken) return const RequestDropped();
    switch (result) {
      case OpenOvertaken():
        return const RequestDropped();
      case DocumentOpened():
        _saidCopy(leave);
        unawaited(_askTheSide());
        return const RequestDone();
      case OpenFailed(:final reason, :final gone):
        return _refused(reason, gone: gone);
    }
  }

  /// Puts [ref] on the board at the position [sans] reach from its start,
  /// or as far along them as the chapter still goes: a line the trainer
  /// sends to be read, which the file may have changed under since.
  Future<RequestResult> openAt(
    ChapterRef ref,
    List<String> sans, {
    int? game,
    Mode? mode,
  }) async {
    final result = await open(ref, game: game, mode: mode);
    if (_disposed || result is! RequestDone) return result;
    if (_session.tree case final tree?) {
      _session.cursor.goTo(pathAlong(tree, sans));
    }
    return result;
  }

  /// [ref] in Repertoires at the position [sans] reach, to read or edit: a
  /// file another mode found a move in.
  /// Back returns to where the user was, in Repertoires too.
  Future<RequestResult> readInRepertoires(
    ChapterRef ref,
    List<String> sans, {
    int? game,
  }) async {
    final from = _here;
    final opening = openAt(ref, sans, game: game, mode: Mode.repertoires);
    final ticket = _asked.now;
    final result = await opening;
    if (ticket.overtaken) return const RequestDropped();
    if (result is! RequestDone) return result;
    if (_modeChosenSince) {
      if (_mode != Mode.repertoires) return const RequestDropped();
      // They went there while it was read: it is up, and there to be read.
      train(false);
      return result;
    }
    // Back returns to where they were before the read.
    _inRepertoires(from);
    return result;
  }

  /// Repertoires on screen with the document just put up, off Train, Back
  /// going to [from].
  void _inRepertoires(Place from) {
    _remember(from);
    documents.carry(Mode.repertoires);
    _mode = Mode.repertoires;
    _training = false;
    notifyListeners();
  }

  /// Game [game] of [ref] on the board, [ply] moves into it and seen from
  /// [side]: one of the user's own games, opened where something happened.
  Future<RequestResult> openGame(
    ChapterRef ref, {
    required int game,
    required int ply,
    required Side side,
  }) async {
    final result = await open(ref, game: game);
    if (_disposed || result is! RequestDone) return result;
    _session.cursor.goTo(NodePath.of(List.filled(ply, 0)));
    if (_session.orientation != side) _session.flip();
    return result;
  }

  /// A file from the viewer's recent list: brought inside Documents if it
  /// is not, then opened in the viewer. When no copy could be made the
  /// viewer's list says why. A named [game] is a handoff and leaves the
  /// saved reading place aside, unless [keepPlace]: a file's tab coming back
  /// keeps its order, filter rules and followed player.
  Future<RequestResult> openFile(
    ChapterRef ref, {
    int? game,
    bool keepPlace = false,
  }) => _ask(mode: Mode.pgnViewer, (ticket) async {
    final inside = await _viewer.fileFor(ref.path);
    if (ticket.overtaken) return const RequestDropped();
    if (inside == null) return _nothingUp(const RequestDropped());
    return _inViewer(ticket, inside, game: game, keepPlace: keepPlace);
  });

  /// A study's chapter read in the viewer, among the study's games. A study
  /// is the app's own file in Documents, so it opens where it is.
  Future<RequestResult> readInViewer(ChapterRef study, {int? game}) => _ask(
    mode: Mode.pgnViewer,
    (ticket) => _inViewer(ticket, study, game: game),
  );

  /// Ctrl+O and `Open PGN file…` are one door whose other side depends on
  /// the mode: in Repertoires a file becomes a repertoire, everywhere else
  /// it is read in the viewer.
  Future<RequestResult> openPgnFile() =>
      _inLibrary ? imports.importFile() : browse();

  /// A file opened or pasted where the repertoires are listed becomes one.
  bool get _inLibrary => _mode == Mode.repertoires;

  /// The desktop's file dialog, then the same door as the recent list.
  Future<RequestResult> browse() => _ask(mode: Mode.pgnViewer, (ticket) async {
    final ref = await _viewer.browse();
    if (ticket.overtaken) return const RequestDropped();
    if (ref == null) return _nothingUp(const RequestDropped());
    return _inViewer(ticket, ref);
  });

  /// A game the explorer listed from [source]: kept as a file in the
  /// collections folder, then opened in the viewer at [ply], the ply the
  /// explorer was showing.
  Future<RequestResult> openExplorerGame(
    ExplorerGame game, {
    required ExplorerSource source,
    required int ply,
  }) => _ask(mode: Mode.pgnViewer, (ticket) async {
    if (source == ExplorerSource.thisFile) return _showFileGame(game);
    // The position explored, not its move counters: a set-up position or a
    // game that got there by another move order is at another ply.
    final explored = _session.cursor.fen;
    final kept = await _games.keep(game, source: source, ply: ply);
    if (ticket.overtaken) return const RequestDropped();
    switch (kept) {
      case GameNotKept(:final sentence):
        return _refused(sentence);
      case GameKept(:final ref, ply: final at):
        final result = await _inViewer(ticket, ref, game: 0);
        if (_disposed || result is! RequestDone) return result;
        _session.cursor.goTo(
          _session.tree?.mainLineTo(explored) ??
              NodePath.of(List.filled(at, 0)),
        );
        return result;
    }
  });

  /// A game of the open file `This file` listed: already in hand, so it is
  /// put on the board without reading anything, at the position the
  /// explorer was showing, where its main line comes to it. A merged
  /// chapter has no other game to show, and the board stays where it is.
  RequestResult _showFileGame(ExplorerGame game) {
    final index = int.tryParse(game.id);
    if (index == null || _session.game == null) return const RequestDropped();
    final at = _session.cursor.fen;
    _session.showGame(index);
    if (_session.tree?.mainLineTo(at) case final path?) {
      _session.cursor.goTo(path);
    }
    return const RequestDone();
  }

  /// [drafts] into a study the user picks — one of theirs, or a new one —
  /// from whatever mode they are in, which stays up: the bar says where
  /// they went, with `Open study` to go there.
  Future<RequestResult> addToStudy(List<ChapterDraft> drafts) async {
    if (drafts.isEmpty || _disposed) return const RequestDropped();
    await _studies.refresh();
    if (_disposed) return const RequestDropped();
    final pick = await _input.studyFor(
      studies: _studies.studies,
      chapter: drafts.length == 1 ? drafts.single.name : null,
      count: drafts.length,
    );
    if (_disposed || pick == null) return const RequestDropped();
    final named = drafts.length == 1
        ? [drafts.single.named(pick.name)]
        : drafts;
    return _added(await _studies.addChapters(pick.into, named), named.length);
  }

  RequestResult _added(StudyResult result, int count) {
    if (_disposed) return const RequestDropped();
    switch (result) {
      case StudyDone(opened: final study?, :final chapter):
        say(
          count == 1
              ? 'Added a chapter to ${study.name}.'
              : 'Added $count chapters to ${study.name}.',
          action: (
            label: 'Open study',
            onPressed: () => unawaited(openStudy(study, chapter: chapter ?? 0)),
          ),
          problem: false,
        );
        return const RequestDone();
      case StudyDone():
        return const RequestDropped();
      case final StudyProblem problem:
        say(
          problem.sentence,
          action: retryAction(problem, (result) => _added(result, count)),
        );
        return RequestRefused(problem.sentence);
    }
  }

  /// [study] in Study, on [chapter] at the position the moves [at] reach.
  Future<RequestResult> openStudy(
    ChapterRef study, {
    int chapter = 0,
    List<String> at = const [],
  }) => _ask(mode: Mode.study, (ticket) async {
    final result = await _openIn(Mode.study, ticket, study, game: chapter);
    if (at.isEmpty || ticket.overtaken || result is! RequestDone) return result;
    if (_session.tree case final tree?) {
      _session.cursor.goTo(pathAlong(tree, at));
    }
    return result;
  });

  /// The answer to the draft question when a file is up, or [Go] at once
  /// when the analysis board is: it has no file to ask about. Null when the
  /// user stayed.
  Future<Go?> _leavingFile() async {
    if (_session.isScratch) return const Go();
    final leave = await _leaving.mayLeaveDocument();
    return leave is Go ? leave : null;
  }

  /// Takes the document off the board by closing its tab, for the next one
  /// of the mode or an empty board: with the same question about a draft the
  /// file never took as opening another one asks.
  Future<RequestResult> closeFile() async {
    if (_session.source == null) return const RequestDropped();
    cancelPending();
    final closed = await documents.close(documents.tabs.selected);
    if (_disposed || !closed) return const RequestDropped();
    // The viewer's next file is up with its own list of games.
    if (_viewer.file == null) _viewer.closed();
    return const RequestDone();
  }

  /// The viewer is the mode that shows files, so it comes to the front
  /// whichever mode asked, and the file is remembered once it is on the
  /// board.
  Future<RequestResult> _inViewer(
    Ticket ticket,
    ChapterRef ref, {
    int? game,
    bool keepPlace = false,
  }) async {
    final place = game == null || keepPlace
        ? await _viewer.savedPlace(ref)
        : null;
    if (ticket.overtaken) return const RequestDropped();
    final result = await _openIn(Mode.pgnViewer, ticket, ref, game: game ?? 0);
    if (ticket.current && result is RequestDone) {
      await _viewer.opened(
        ref,
        place: place,
        currentRequest: () => ticket.current,
      );
    }
    return ticket.overtaken ? const RequestDropped() : result;
  }

  /// [result] of a request that came to no document. It may have called off
  /// one that was on its way: the mode shown for that one then comes with
  /// its own, rather than with the board of the mode before it. A tab that
  /// asked sees to that itself.
  Future<RequestResult> _nothingUp(RequestResult result) async {
    if (_disposed || onPage || documents.bringingBack) return result;
    if (documents.modeOnBoard == _mode) return result;
    _askedFor = null;
    final said = result is RequestRefused ? result.sentence : null;
    await documents.entered(_mode, because: said);
    return result;
  }

  /// A repertoire chapter whose file does not say which side it is for is
  /// asked about once, and the answer is written into the file, so the
  /// question never comes back — on Read too, unless the tab brought back
  /// unsaved changes, which the answer then joins. Dismissing it leaves the
  /// file as it was, read as White, and it is asked again the next time the
  /// chapter opens.
  Future<void> _askTheSide() async {
    final chapter = _session.chapter;
    if (chapter == null || chapter.game != null || chapter.sideStated) return;
    // A file this app may not write has nowhere to keep the answer.
    if (_session.readOnly != null) return;
    final source = _session.source;
    final side = await _input.sideFor(chapter.name);
    if (_disposed || side == null || _session.source != source) return;
    setSide(_session, side, writes: !_session.hasHeldEdits);
  }

  /// The bar after a document came or went: where a copy the leave question
  /// wrote went, or nothing.
  void _saidCopy(Go leave) => switch (leave.copy) {
    final copy? => sayCopy(say, copy),
    null => say(null),
  };

  /// Supersedes navigation already in flight, including a read in the session.
  void cancelPending() {
    _asked.cancel();
    _askedFor = null;
    _session.cancelOpening();
  }

  /// Whether the user chose a mode, to stay in, since a request began.
  bool get _modeChosenSince => _sinceChoice?.overtaken ?? false;

  /// Runs one request from its ticket to its end, when nothing is on its way
  /// any more: [mode] as in [_nextRequest]. One refused leaves the mode on
  /// screen with a document of its own.
  Future<RequestResult> _ask(
    Future<RequestResult> Function(Ticket ticket) run, {
    Mode? mode,
  }) async {
    final ticket = _nextRequest(mode);
    final RequestResult result;
    try {
      result = await run(ticket);
    } finally {
      if (ticket.current) _askedFor = null;
    }
    final refused = ticket.current && result is RequestRefused;
    return refused ? _nothingUp(result) : result;
  }

  /// A request of its own, putting its document up for [mode] or the one on
  /// screen. A page asks for Repertoires.
  Ticket _nextRequest(Mode? mode) {
    cancelPending();
    final asking = mode ?? _mode;
    _askedFor = asking.shape == ModeShape.page ? Mode.repertoires : asking;
    _sinceChoice = _chosen.now;
    return _asked.now;
  }

  RequestRefused _refused(String sentence, {bool gone = false}) {
    say(sentence);
    return RequestRefused(sentence, gone: gone);
  }

  @override
  void dispose() {
    _disposed = true;
    _asked.close();
    _chosen.close();
    documents.dispose();
    super.dispose();
  }
}
