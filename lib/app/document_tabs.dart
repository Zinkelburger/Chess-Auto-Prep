import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:path/path.dart' as p;

import '../chess/pgn/analysis_board.dart' as boards;
import '../chess/pgn/chapter_sections.dart';
import '../chess/pgn/game_tree.dart';
import '../features/library/library.dart' show Library;
import '../features/my_games/my_games_part.dart';
import '../storage/chapter_files.dart';
import '../storage/document_repository.dart';
import '../storage/saved_place.dart';
import '../storage/undo_reach.dart';
import '../ui/pane_tabs.dart';
import '../workspace/document/document_history.dart';
import '../workspace/document/document_projection.dart' show fileOf;
import '../workspace/document/document_session.dart';
import '../workspace/document/draft_keeper.dart';
import '../workspace/document/undo_history.dart';
import '../workspace/latest.dart';
import 'mode.dart';
import 'tab_names.dart';
import 'workspace_requests.dart';

part 'document_page.dart';

/// The row of tabs over every mode: open files, analysis boards, and the
/// pages of the modes that have one, each under its [Mode]. The session
/// remains the active document; tabs retain navigation, drafts and the undo
/// of saves, while files are reread through its store. A page's tab is only
/// the way to the page: what is on it belongs to its own mode.
///
/// A tab the user has seen goes when they close it or its document is
/// deleted, and no other way. An untouched analysis board is as a browser's
/// new tab: what is opened on it takes its tab.
///
/// Each document belongs to one mode: the one that asked for it, or the one a
/// request handed it to ([carry]). Going to a mode brings up its own most
/// recent tab ([entered]); one with none gets an empty analysis board, the
/// same one from mode to mode while nothing is done on it. So no mode shows,
/// or names, another mode's document.
///
/// A tab is its document, whatever that is called. When its file, the folder
/// that is in or its chapter of a course file goes by another name, the tab
/// does too, where it stood; when the document is no more, neither is the
/// tab. The board's own says so through the session, which stays on the same
/// document under another name ([_goesAlong]) or takes a deleted one down;
/// every other one hears it from the store ([_fileChanged]). What another
/// program renamed or deleted is found out when the tab is asked for.
final class DocumentTabs {
  DocumentTabs({
    required this.session,
    required this.store,
    required this.requests,
    this.drafts,
  }) : _shown = session.source ?? session.analysisPage,
       _generation = session.generation {
    final page = _page(requests.boardMode ?? Mode.repertoires);
    _pages[page.id] = page;
    _recent.add(page.id);
    tabs = PaneTabs([PaneTab(page.id, page.title)]);
    _name();
    session.access
      ..unsavedIn = _unsavedIn
      ..parkedIn = (path) => _parked(path)?.draft;
    session.anyChange.addListener(_follow);
    store.addListener(_fileChanged);
    requests.addListener(_follow);
    UndoReach.hold(this, () sync* {
      for (final page in _pages.values) {
        if (page.undo case SetAsideUndo(:final saves, :final undone)?) {
          yield* versionsPutBack(saves.followedBy(undone));
        }
      }
    });
  }

  final DocumentSession session;
  final DocumentRepository store;
  final WorkspaceRequests requests;
  late final PaneTabs<Object> tabs;

  /// The checkpoint of held viewer edits; a tab holding edits closes only
  /// once they are in it. Null where the viewer keeps no checkpoint.
  final DraftKeeper? drafts;
  final _pages = <Object, _DocumentPage>{};
  late final _words = _TabWords(requests);

  /// The tab of the document last seen on the board, and which document that
  /// was ([DocumentSession.generation]), whatever it is called.
  Object _shown;
  int _generation;

  /// Tabs in the order they were last up, the latest last.
  final _recent = <Object>[];

  /// Whether the user has been on a page since the document on the board was
  /// on screen, so what is opened from there does not take its tab.
  bool _left = false;

  /// The tab [_select] is bringing back, until that is over.
  _BringingBack? _selecting;

  /// Whether a tab is being brought back and nothing newer was asked for.
  bool get bringingBack => _selecting?.wanted ?? false;

  /// Whether [page] is that tab: it keeps its mode while its document comes
  /// up under the mode still on screen, and gets its edits from [_select].
  bool _comesBack(_DocumentPage? page) =>
      page != null && bringingBack && _selecting!.page == page;
  bool _disposed = false;

  /// The documents' tabs left to right, each with the mode it belongs to.
  Iterable<(Object, Mode)> get modes => [
    for (final id in tabs.open)
      if (_pages[id] case final page?) (id, page.mode),
  ];

  /// The files and pages in the tabs, left to right, for the next launch. An
  /// analysis board is in no file, and the puzzles come back with their
  /// sitting.
  List<SavedPlace> get files => [
    for (final id in tabs.open)
      if (id is Mode)
        SavedPlace(mode: id.name)
      else if (_pages[id] case final page? when !_words.isPuzzles(page))
        if (page.source case final source?)
          SavedPlace(
            mode: page.mode.boardName,
            path: source.path,
            section: source.section,
            game: page.game,
            player: page.opened,
          ),
  ];

  /// The tabs of the last run, left of the board the window starts on. Each
  /// file is read when its tab is picked.
  void bringBack(List<SavedPlace> files) {
    if (_disposed) return;
    final back = <Object>[];
    for (final file in files) {
      final kept = Mode.kept(file.mode);
      final path = file.path;
      if (kept == null || path == null && !kept.page) continue;
      final id = path == null
          ? kept.mode
          : ChapterRef.at(path, section: file.section);
      if (tabs.isOpen(id) || back.contains(id)) continue;
      if (id is ChapterRef) {
        _pages[id] = _DocumentPage.ofLastRun(id, file, kept.mode);
      }
      tabs.tabs.add(PaneTab(id, _words.ways(id, _pages[id]).first));
      back.add(id);
    }
    _recent.insertAll(0, back);
    tabs.restore([...back, ...tabs.open], tabs.selected);
    _name();
  }

  /// Takes away the tab of [file], whose file cannot be read, unless its
  /// document is up all the same.
  void drop(SavedPlace file) {
    final id = ChapterRef.at(file.path!, section: file.section);
    if (_disposed || id == _shown) return;
    final page = _pages[id];
    if (page != null && !_comesBack(page)) _forget(page);
  }

  void _forget(_DocumentPage page) {
    final id = page.id;
    if (_pages[id] != page) return;
    // The row is never empty: the board behind takes its place.
    if (tabs.open.length == 1 && tabs.isOpen(id)) _reveal();
    tabs.remove(id);
    _pages.remove(id);
    _recent.remove(id);
    _sync();
  }

  _DocumentPage _page(Mode mode) => _DocumentPage(
    id: session.source ?? session.analysisPage,
    title: session.source?.name ?? _words.boardName(_pages.values),
    mode: mode,
    source: session.source,
    viewedFile: mode == Mode.pgnViewer && session.game != null,
    board: session.isScratch ? session.analysisPage : null,
  )..remember(session);

  /// The row as it is now: the document on the board has its tab unless it
  /// is out of sight, and a page on screen has one and is the one up. While
  /// a mode waits for its document the tab that was up stays up, until what
  /// is on the board is [settled] on.
  void _sync({bool settled = false}) {
    final shown = _pages[_shown];
    if (shown == null) return;
    if (!shown.hidden) _open(shown.id, shown.title);
    final up = requests.onPage
        ? requests.mode
        : shown.hidden || !settled && shown.mode != requests.mode
        ? null
        : shown.id;
    if (up is Mode) _open(up, up.label);
    _name();
    if (up == null) return;
    tabs.show(up);
    _recent
      ..remove(up)
      ..add(up);
  }

  void _open(Object id, String title) {
    if (!tabs.isOpen(id)) tabs.put(PaneTab(id, title));
  }

  /// What each tab is called now. Alone, an analysis board nothing was done
  /// on cannot be closed: there is nothing to go to but another.
  void _name() {
    final open = tabs.open;
    final names = tabNames([
      for (final id in open) _words.ways(id, _pages[id]),
    ]);
    for (final (at, id) in open.indexed) {
      final page = _pages[id];
      tabs.put(
        PaneTab(
          id,
          names[at],
          hint: page == null ? null : _words.whole(page),
          closes: open.length > 1 || page == null || !_untouched(page),
        ),
      );
    }
  }

  /// Follows the session and the mode. Only a document coming up changes
  /// which mode a tab belongs to: switching mode never retitles a tab.
  void _follow() {
    if (_disposed) return;
    final id = session.source ?? session.analysisPage;
    if (id != _shown && session.generation == _generation) _goesAlong(id);
    _generation = session.generation;
    final left = _pages[_shown];
    final mode = requests.boardMode ?? left?.mode ?? Mode.repertoires;
    final isNew = !_pages.containsKey(id);
    final page = _pages[id] ?? _page(mode);
    final arrived = id != _shown;
    page.remember(session);
    if (arrived) {
      _keepUndo(left);
      if (left?.movedTo case final to?) _rename(left!, to);
      if (page.undo case final undo?) {
        page.undo = null;
        session.restoreUndo(undo);
      }
      if (!_comesBack(page)) page.mode = mode;
      _shown = id;
      _recent
        ..remove(id)
        ..add(id);
      // An empty board nobody asked for, behind a page or in place of a
      // deleted file, is not shown for that alone.
      if (isNew) page.hidden = requests.onPage || (left?.gone ?? false);
    }
    if (!_blankNow) page.hidden = false;
    if (page.mode == requests.mode) {
      page.opened = requests.opened(page.mode) ?? page.opened;
    }
    _pages[id] = page;
    if (arrived && left != null) _makeRoom(left, page, isNew: isNew);
    if (requests.onPage) {
      _left = true;
    } else if (requests.awaiting == null) {
      _left = false;
    }
    _sync();
    if (page.source case final source?) _oneDraft(page, source, arrived);
    if (arrived && left != null && left.gone) {
      unawaited(_afterDeleted(left, emptyIsNew: isNew));
    }
  }

  /// [page] has come up in place of [left]: an empty board that was out of
  /// sight is let go, and one that was up gives its tab to a document that
  /// has none.
  void _makeRoom(
    _DocumentPage left,
    _DocumentPage page, {
    required bool isNew,
  }) {
    if (!left.hidden) {
      if (!isNew || _left || !left.isBlank || _blankNow) return;
      tabs.replace(left.id, PaneTab(page.id, page.title));
    }
    _pages.remove(left.id);
    _recent.remove(left.id);
  }

  /// What is on the board is what is shown, also when it had been out of
  /// sight or is another mode's whose words keep it there.
  void _reveal() {
    if (!requests.onPage) _pages[_shown]?.hidden = false;
    _sync(settled: true);
  }

  /// The board has gone to [id] though no document was put up since: the one
  /// it shows goes by another name, or an edit left nothing of its chapter
  /// and it shows another of the file. Its tab goes along, unless the file
  /// still has what the tab names, as when an undo shows the chapter it was
  /// made in or the edits are not in the file yet.
  void _goesAlong(Object id) {
    final page = _pages[_shown];
    final was = page?.source;
    if (page == null || was == null || id is! ChapterRef) return;
    if (id.path == was.path) {
      if (session.hasHeldEdits) return;
      final sections = chapterSections(fileOf(session.shown!).lines);
      if (namesAChapter(sections, was.section)) return;
      requests.placesMoved((ref) => ref == was ? id : null);
    }
    _rename(page, id);
    _shown = id;
  }

  /// The document of [page] is [to] now, and so is its tab, where it stood.
  void _rename(_DocumentPage page, ChapterRef to) {
    final from = page.id;
    if (from == to) return;
    if (_pages.remove(to) case final other?) {
      page.draft ??= other.draft;
      _recent.remove(to);
      if (_selecting?.page == other) _selecting!.page = page;
    }
    _pages.remove(from);
    page.goesBy(to);
    _pages[to] = page;
    _recent[_recent.indexOf(from)] = to;
    tabs.replace(from, PaneTab(to, page.title));
    _name();
  }

  /// A change the store committed: the tabs that are not up follow it, as
  /// [_goesAlong] does for the one that is.
  void _fileChanged() {
    final change = store.lastChange;
    if (_disposed || change == null) return;
    final path = change.path;
    switch (change.kind) {
      case DocumentChangeKind.created:
        _pages[ChapterRef.at(path)]?.gone = false;
      case DocumentChangeKind.saved:
        _saved(change);
      case DocumentChangeKind.moved:
        ChapterRef? now(ChapterRef ref) {
          final at = change.pathAfter(ref.path);
          return at == ref.path ? null : ref.inFile(at);
        }

        requests.placesMoved(now);
        for (final page in [..._pages.values]) {
          final from = page.movedTo ?? page.source;
          final to = from == null ? null : now(from);
          if (to == null) continue;
          // The one up goes along once the session does, or once it is left.
          page.id == _shown ? page.movedTo = to : _rename(page, to);
        }
      case DocumentChangeKind.deleted:
        for (final page in [..._pages.values]) {
          if (page.source?.path != path) continue;
          // The one up is the session's to take down, which may keep it
          // while it has words its file did not take.
          page.gone = true;
          if (page.id != _shown) unawaited(_goes(page));
        }
    }
  }

  /// The tabs that are not up.
  List<_DocumentPage> get _aside => [
    for (final page in _pages.values)
      if (page.id != _shown) page,
  ];

  /// A course file was saved: the tabs of its other chapters go by the names
  /// it has for them now, back to an earlier one when that was undone, and
  /// one whose chapter it no longer has goes. A tab that holds unsaved
  /// changes to the file stays with them.
  void _saved(DocumentChange change) {
    ChapterRef part(String? section) =>
        ChapterRef.at(change.path, section: section);
    for (final rename in change.renamed) {
      final (from, to) = (part(rename.from), part(rename.to));
      requests.placesMoved((ref) => ref == from ? to : null);
      final page = from == _shown ? null : _pages[from];
      if (page != null) _rename(page, to);
    }
    final parts = [
      for (final page in _aside)
        if (page.source?.path == change.path &&
            page.game == null &&
            page.draft == null)
          page,
    ];
    final text = change.text;
    if (parts.isEmpty || text == null) return;
    final sections = sectionsInText(text);
    for (final page in parts) {
      if (namesAChapter(sections, page.source!.section)) continue;
      final earlier = page.formerly.reversed
          .where((name) => sections.contains(name))
          .map(part)
          .where((ref) => !_pages.containsKey(ref))
          .firstOrNull;
      earlier == null ? _forget(page) : _rename(page, earlier);
    }
  }

  /// The document of [page] is no more: its tab goes, once the unsaved
  /// changes it holds are in their checkpoint.
  Future<void> _goes(_DocumentPage page) async {
    if (page.draft != null && !await _letGo(page)) return;
    if (!_disposed && page.gone && page.id != _shown) _forget(page);
  }

  /// The file of [left] was deleted while it was up, and something else is
  /// now: its tab goes, and when that is the empty board the session put up
  /// for it, the next tab of the mode takes its place, as when one closes.
  Future<void> _afterDeleted(
    _DocumentPage left, {
    required bool emptyIsNew,
  }) async {
    final empty = _pages[_shown];
    final mode = requests.mode;
    final stays =
        empty == null ||
        !_blankNow ||
        requests.onPage ||
        // What the user asked for since takes the board.
        requests.awaiting != null;
    final last =
        !stays &&
        _latest((page) => page.mode == mode && _fits(page), {empty}) == null;
    if (last) _reveal();
    unawaited(_goes(left));
    if (stays || last) return;
    await _bringUp(mode, leaving: empty);
    if (_disposed) return;
    if (_shown == empty.id) {
      _reveal();
    } else if (emptyIsNew && empty.isBlank) {
      _forget(empty);
    }
  }

  /// A file has one set of unsaved changes, whichever of its chapters or
  /// games is up: those on the board now are taken off its other tabs, and
  /// when it [arrived] some other way than by its tab, the ones a tab parked
  /// come back on what was asked for. Made on another version than the file
  /// now has, they stay parked and the checkpoint offers them as a copy.
  void _oneDraft(_DocumentPage page, ChapterRef source, bool arrived) {
    // Kept, or taken back to where the first was made, they are no tab's.
    final over = switch (session.heldEditsEnded) {
      HeldEditsEnded.kept || HeldEditsEnded.discarded => true,
      HeldEditsEnded.dropped || null => false,
    };
    if (session.hasHeldEdits || over) {
      for (final other in _pages.values) {
        if (other != page && other.source?.path == source.path) {
          other.draft = null;
        }
      }
      return;
    }
    if (!arrived || _comesBack(page)) return;
    final draft = _parked(source.path)?.draft;
    if (draft == null || draft.revision != session.persistedRevision) return;
    session.restoreDraft(draft);
  }

  /// The tab holding the unsaved changes to the file at [path], if one does.
  _DocumentPage? _parked(String path) => _pages.values
      .where((page) => page.draft != null && page.source?.path == path)
      .firstOrNull;

  /// What [DocumentAccess.unsavedIn] answers: the document on the board is
  /// the session's own to ask about.
  String? _unsavedIn(String path) => _pages.values
      .where(
        (page) =>
            page.draft != null &&
            page.source?.path != session.source?.path &&
            (page.source!.path == path || p.isWithin(path, page.source!.path)),
      )
      .firstOrNull
      ?.source
      ?.fileName;

  /// The saves [left], whose document was just put aside, can still take
  /// back go with its tab, to be given back when it comes up again.
  void _keepUndo(_DocumentPage? left) {
    final undo = session.takeSetAsideUndo();
    if (left == null || undo == null || left.source?.path != undo.path) {
      return;
    }
    left.undo = undo;
  }

  /// The document on the board now belongs to [mode]: a request put it up
  /// for that mode before the mode came on screen. A tab being brought
  /// back keeps its own mode ([select]).
  void carry(Mode mode) {
    final page = _pages[_shown];
    if (_disposed || page == null) return;
    if (mode.shape == ModeShape.page || _comesBack(page)) return;
    if (page.mode != mode) {
      page
        ..mode = mode
        // What the mode it was put up from had open is not this one's.
        ..opened = requests.opened(mode);
    }
    if (!requests.onPage) page.hidden = false;
    _sync();
  }

  /// [mode] has come on screen because the user went there: unless the
  /// document up is already its own, its most recent tab comes back, or,
  /// with none, the empty analysis board. A mode on a page leaves the
  /// document alone, and one whose document is on its way waits for it.
  /// The bar says [because] of what it was gone to, if something was wrong.
  Future<void> entered(Mode mode, {String? because}) async {
    if (_disposed || requests.onPageIn(mode)) return;
    if (requests.awaiting == mode) return;
    final up = _pages[_shown];
    if (up != null && up.mode == mode && !up.hidden) return;
    await _bringUp(mode, because: because);
    if (_disposed) return;
    if (requests.mode == mode && requests.awaiting == null) _reveal();
    _puzzlesGoOn();
  }

  /// [mode] comes on screen at launch with no file to put up: the empty
  /// board the window was made with is its own, whatever tabs of it are back.
  void startEmpty(Mode mode) {
    if (_disposed || requests.onPageIn(mode)) return;
    if (!_blankNow) return unawaited(entered(mode));
    final already = _pages[_shown]?.mode == mode;
    carry(mode);
    if (!already) _puzzlesGoOn();
  }

  /// The window opens on a page: the empty board it was made with, which
  /// nobody has seen, waits behind it out of sight.
  void startBehind() {
    final page = _pages[_shown];
    if (_disposed || page == null || !requests.onPage || !_blankNow) return;
    page.hidden = true;
    tabs.remove(page.id);
    _name();
  }

  /// My games is back on its puzzles with something else up, their tab
  /// closed since: the sitting that waits brings its puzzle itself.
  void _puzzlesGoOn() {
    final myGames = requests.myGames;
    if (_disposed || !myGames.puzzling || myGames.isSet(session.source)) return;
    myGames.resumeSitting?.call();
  }

  /// The mode the document on the board belongs to.
  Mode get modeOnBoard =>
      _pages[session.source ?? session.analysisPage]?.mode ?? requests.mode;

  /// The chapter [mode] comes back to, when its latest tab has one.
  ChapterRef? latestIn(Mode mode) =>
      _latest((page) => page.mode == mode && _fits(page), const {})?.source;

  /// The puzzles leave the board of My games, or what brought them there is
  /// called off, for the game it last had or an empty board.
  void putSetAway() {
    if (_disposed) return;
    final setUp = requests.myGames.isSet(session.source);
    if (!setUp && _pages[_shown]?.mode == Mode.myGames) return;
    unawaited(_bringUp(Mode.myGames, leaving: setUp ? _pages[_shown] : null));
  }

  /// Whether [page] can come up in its mode as it stands: beside the games
  /// of My games the puzzle set, which holds the answers, never does.
  bool _fits(_DocumentPage page) =>
      requests.myGames.part == MyGamesPart.puzzles ||
      !requests.myGames.isSet(page.source);

  /// [mode]'s latest tab other than [leaving]; else an empty board, the
  /// one up or one in a tab, taken into [mode]; else a new one. A tab whose
  /// document does not come up is passed over and stays, for its file may
  /// only be out of reach for now. The bar says why the first of them did
  /// not, or [because], unless the user asked for something else meanwhile.
  Future<void> _bringUp(
    Mode mode, {
    _DocumentPage? leaving,
    String? because,
  }) async {
    final past = {?leaving};
    var problem = because;
    RequestResult result;
    do {
      final own = _latest((page) => page.mode == mode && _fits(page), past);
      result = own == null
          ? await _bringUpEmpty(mode, past)
          : await _select(own.id);
      if (_disposed) return;
      if (own == null) break;
      past.add(own);
      if (result is RequestRefused) problem ??= result.sentence;
    } while (result is RequestRefused);
    if (result is RequestDone && problem != null) requests.say(problem);
  }

  /// A new analysis board in a tab of its own, for the mode on screen, or
  /// from a page for Repertoires. On Train it is there to be read.
  Future<void> newBoard() async {
    if (_disposed) return;
    final mode = requests.onPage ? Mode.repertoires : requests.mode;
    final board = _DocumentPage.emptyBoard();
    final page = _DocumentPage(
      id: board,
      title: _words.boardName(_pages.values),
      mode: mode,
      board: board,
      asked: true,
    )..opened = requests.opened(mode);
    _pages[board] = page;
    _recent.insert(0, board);
    _open(board, page.title);
    final going = _select(board);
    final asked = requests.navigation;
    await going;
    if (_disposed) return;
    if (_shown == board) return requests.train(false);
    // The user stayed with what was up. One they went on from is theirs.
    if (asked.current) _forget(page);
  }

  /// An empty board for [mode], other than the tabs [past].
  Future<RequestResult> _bringUpEmpty(
    Mode mode,
    Set<_DocumentPage> past,
  ) async {
    final up = _pages[_shown];
    if (up != null &&
        !past.contains(up) &&
        _blankNow &&
        (up.mode == mode || up.wandersTo(mode))) {
      carry(mode);
      return const RequestDone();
    }
    final page = _latest((page) => page.isBlank && page.wandersTo(mode), {
      ...past,
      ?up,
    });
    if (page == null) {
      return requests.analysis.analysisBoard(
        page: _DocumentPage.emptyBoard(),
        mode: mode,
      );
    }
    page
      ..mode = mode
      ..opened = requests.opened(mode);
    return _select(page.id);
  }

  _DocumentPage? _latest(
    bool Function(_DocumentPage) test,
    Set<_DocumentPage> past,
  ) {
    for (final id in _recent.reversed) {
      final page = _pages[id];
      if (page != null &&
          !page.gone &&
          !past.contains(page) &&
          tabs.isOpen(id) &&
          test(page)) {
        return page;
      }
    }
    return null;
  }

  /// Whether the board up is an analysis board nothing was done on.
  bool get _blankNow =>
      session.isScratch && session.analysisPage.isBlank(session.chapter);

  bool _untouched(_DocumentPage page) =>
      page.id == _shown ? _blankNow : page.isBlank;

  /// Whether [board] is an empty one whose tab is gone, so that there is
  /// nothing of it to go back to.
  bool isGone(KeptBoard? board) =>
      board != null && !tabs.isOpen(board) && board.isBlank();

  /// The user picks the tab [id]: its page, or its document in its mode, and
  /// My games turns to the part it belongs to. One whose document is no more
  /// says so and goes, unless it holds unsaved changes. The document already
  /// on the board keeps its place, and its mode comes back from a page, or
  /// when another was shown for a document on its way.
  Future<void> select(Object id) async {
    if (_disposed || !tabs.isOpen(id)) return;
    if (id is Mode) return requests.showPage(id);
    final page = _pages[id]!;
    final result = await _goTo(page);
    if (_disposed || result is! RequestRefused) return;
    if (result.gone && page.draft == null) _forget(page);
    if (modeOnBoard == requests.mode) return;
    await entered(requests.mode, because: result.sentence);
  }

  /// The tab [by] places right of the one up, or of the one on its way,
  /// round the ends of the row.
  Future<void> step(int by) async {
    final open = tabs.open;
    if (_disposed || open.length < 2) return;
    final at = open.indexOf(bringingBack ? _selecting!.page.id : tabs.selected);
    await select(open[(at + by) % open.length]);
  }

  Future<RequestResult> _goTo(_DocumentPage page) async {
    final mode = page.mode;
    if (mode.shape == ModeShape.pageAndBoard &&
        (requests.opened(mode) ?? page.opened) == null) {
      // Nobody is open to show it beside.
      page.mode = page.source == null ? Mode.repertoires : Mode.pgnViewer;
    }
    if (page.id == _shown) {
      requests.cancelPending();
      if (requests.onPage || page.mode != requests.mode) {
        _comeTo(page.mode, page.opened, requests.here);
      }
      return const RequestDone();
    }
    if (page.mode == Mode.myGames) requests.myGames.follow(page.source);
    return _select(page.id);
  }

  Future<RequestResult> _select(Object id) async {
    if (_disposed) return const RequestDropped();
    if (_shown == id) {
      requests.cancelPending();
      return const RequestDone();
    }
    final page = _pages[id];
    if (page == null) return const RequestDropped();
    // Capture before the read notifies and updates the active page.
    final mode = page.mode;
    final opened = page.opened;
    final cursor = page.cursor;
    final side = page.side;
    final parked = switch (page.source?.path) {
      final path? => _parked(path),
      null => null,
    };
    final draft = parked?.draft;
    final game = page.game;
    final read = page.source == null ? game : onFile(page.source!, game);
    final from = requests.here;
    // The user going to another mode meanwhile keeps them there.
    final choice = requests.modeChoice;
    final bringing = _selecting = _BringingBack(page);
    // Whether the tab's document came up, so it may take its mode.
    var done = true;
    try {
      if (page.source case final source?) {
        final opening = _openAgain(page, source, read);
        // The pick's own request, which anything the user asks next
        // overtakes.
        final asked = bringing.asked = requests.navigation;
        final result = await opening;
        // A newer request (another game, another file) wins over the tab.
        if (_disposed || asked.overtaken) return const RequestDropped();
        if (session.source != source) {
          return await _unopened(page, source, result);
        }
        done = result is RequestDone;
        // The tab's game up before the user chose another mode keeps its
        // edits and place, even though the window stays where they went.
        if (!done && session.game != read) return result;
        if (draft != null &&
            !await _restore(
              parked!,
              source,
              draft,
              wanted: () => asked.current,
            )) {
          return const RequestDropped();
        }
        if (game != null && game != read) session.showGame(game);
        if (!asked.current) return const RequestDropped();
      } else if (page.board case final board?) {
        final opening = requests.analysis.analysisBoard(
          page: board,
          mode: mode,
        );
        bringing.asked = requests.navigation;
        final result = await opening;
        if (_disposed || result is! RequestDone) return result;
      }
    } finally {
      if (_selecting == bringing) _selecting = null;
    }
    if (done && choice.current) _comeTo(mode, opened, from);
    if (cursor != null) session.cursor.goTo(cursor);
    if (side != null && session.orientation != side) session.flip();
    return const RequestDone();
  }

  /// The document of [page] asked for on [game], the way it was last up.
  Future<RequestResult> _openAgain(
    _DocumentPage page,
    ChapterRef source,
    int? game,
  ) => switch (page.mode) {
    _ when page.viewedFile => requests.openFile(
      source,
      game: game,
      keepPlace: true,
    ),
    // Handed to the viewer, it comes back among its games, as then.
    Mode.pgnViewer when page.game != null => requests.readInViewer(
      source,
      game: game,
    ),
    final mode => requests.open(source, game: game, mode: mode),
  };

  /// [source], the document of [page], did not come up, as [result] says.
  /// One renamed while it was read is asked for by its new name.
  Future<RequestResult> _unopened(
    _DocumentPage page,
    ChapterRef source,
    RequestResult result,
  ) async {
    final renamed = page.source != source && _pages[page.id] == page;
    final gone = result is RequestRefused && result.gone;
    return gone && renamed ? _select(page.id) : result;
  }

  /// [mode] for a tab last up beside [opened]: a mode on its page has no
  /// board for the tab until that is open again.
  void _comeTo(Mode mode, String? opened, Place from) =>
      switch (requests.opened(mode) ?? opened) {
        final id? => requests.openFromPage(mode, id, from: from),
        null => requests.switchTo(mode, from: from),
      };

  /// The game to read [source] on to come back to its game [game]: the last
  /// one its file has, when that game is only in the unsaved changes a tab
  /// parked.
  int? onFile(ChapterRef source, int? game) {
    final draft = _parked(source.path)?.draft;
    if (game == null || draft == null || session.source?.path == source.path) {
      return game;
    }
    final last = fileOf(draft.held.original).lines.length - 1;
    return game > last && last >= 0 ? last : game;
  }

  /// Puts back the edits the tab of [source] parked, once Back or Forward
  /// has read its file again, as picking the tab would.
  Future<void> restoreParked(ChapterRef source) async {
    final page = _parked(source.path);
    final draft = page?.draft;
    if (_disposed || page == null || draft == null) return;
    if (session.source == source) await _restore(page, source, draft);
  }

  /// Puts the edits [page] parked back on the file just read, and answers
  /// whether the tab may carry on. A draft of a file that changed since is
  /// not put back over it when its checkpoint holds it: the keeper offers it
  /// as a copy.
  /// [wanted] answers false once something newer took the tab's place.
  Future<bool> _restore(
    _DocumentPage page,
    ChapterRef source,
    RetainedDraft draft, {
    bool Function()? wanted,
  }) async {
    bool stays() =>
        !_disposed && session.source == source && (wanted?.call() ?? true);
    if (draft.revision != session.persistedRevision &&
        (await drafts?.keeps(source.path, draft) ?? false)) {
      page.draft = null;
      return stays();
    }
    if (!stays() || session.hasHeldEdits) return false;
    session.restoreDraft(draft);
    return true;
  }

  /// Closes the tab [id] only while it is an analysis board nothing was
  /// done on, such as the one the window starts with.
  Future<void> closeIfBlank(Object id) async {
    if (_pages[id]?.isBlank ?? false) await close(id);
  }

  /// Closes the tab [id], whatever its document is called by the time it
  /// can; answers whether it is closed. What was up before it comes up, in
  /// whichever mode that is. A page keeps what is on it and goes on with its
  /// work.
  Future<bool> close(Object id) async {
    if (_disposed || !tabs.isOpen(id) || !tabs.tabOf(id).closes) return false;
    final page = _pages[id]?..closing = true;
    final problem = tabs.selected == id ? await _upNext(id) : null;
    final closed = !_disposed && await _close(id, page);
    page?.closing = false;
    if (problem != null && !_disposed) requests.say(problem);
    return closed;
  }

  Future<bool> _close(Object id, _DocumentPage? page) async {
    if (page == null) {
      if (tabs.selected == id) return false;
      tabs.remove(id);
      _recent.remove(id);
      _name();
      return true;
    }
    // Its document may still be on the board, behind a page.
    if (_shown == page.id && requests.onPage) {
      await requests.analysis.analysisBoard(
        page: _DocumentPage.emptyBoard(),
        mode: page.boardMode,
      );
    }
    // Still up: the user kept it, or asked for something newer meanwhile,
    // which is on its way.
    if (_disposed || _shown == page.id) return false;
    if (!await _letGo(page) || _disposed || _shown == page.id) return false;
    _forget(page);
    return true;
  }

  /// The tab that was up last before [leaving], in its mode; one whose
  /// document does not come up is passed over, as in [_bringUp]. With no
  /// other tab an empty board comes up where the user is, or, from a page,
  /// where they were. Answers why the first one passed over did not come up.
  Future<String?> _upNext(Object leaving) async {
    final past = {leaving};
    String? problem;
    while (true) {
      final next = _recent.reversed
          .where((id) => !past.contains(id) && tabs.isOpen(id))
          .firstOrNull;
      if (next is Mode) {
        requests.showPage(next);
        return problem;
      }
      final result = switch (_pages[next]) {
        final page? => await _goTo(page),
        null => await _nothingNext(),
      };
      if (_disposed) return null;
      if (next == null || result is! RequestRefused) {
        return result is RequestDone ? problem : null;
      }
      problem ??= result.sentence;
      past.add(next);
    }
  }

  Future<RequestResult> _nothingNext() async {
    final up = _pages[_shown]!;
    if (!requests.onPage) return _bringUpEmpty(requests.mode, {up});
    up
      ..mode = up.boardMode
      ..hidden = false;
    return _goTo(up);
  }

  /// Whether the tab of [page] may close: the edits it holds, if any, are in
  /// their checkpoint. When they cannot be written the tab stays open with
  /// them, and the bar says why.
  Future<bool> _letGo(_DocumentPage page) async {
    final path = page.source?.path;
    final drafts = this.drafts;
    if (page.draft == null || path == null || drafts == null) return true;
    final problem = await drafts.kept(path);
    if (problem == null) return true;
    if (!_disposed) requests.say('$problem Its tab stays open.');
    return false;
  }

  void dispose() {
    _disposed = true;
    UndoReach.release(this);
    session.anyChange.removeListener(_follow);
    store.removeListener(_fileChanged);
    requests.removeListener(_follow);
    tabs.dispose();
  }
}
