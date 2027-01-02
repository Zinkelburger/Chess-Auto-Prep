import 'dart:async';

import 'package:flutter/material.dart';
import 'package:multi_split_view/multi_split_view.dart';
import 'package:path/path.dart' as p;

import '../chess/game_filter.dart';
import '../features/databases/database_library.dart';
import '../features/library/library.dart';
import '../features/library/outline_panel.dart';
import '../features/library/pgn_drop_region.dart';
import '../features/settings/setting_rows.dart';
import '../features/tournaments/tournament_run.dart';
import '../features/trainer/train_pane.dart';
import '../storage/finds_store.dart';
import '../ui/confirm_dialog.dart';
import '../ui/list_fold.dart';
import '../ui/listening_state.dart';
import '../ui/move_notation.dart';
import '../ui/navigation_pages.dart';
import '../ui/pane_tabs.dart';
import '../ui/screen_keys.dart';
import '../ui/status_bar.dart';
import '../ui/theme.dart';
import '../ui/workspace_sizes.dart';
import '../workspace/board/board_claim.dart';
import '../workspace/board/move_field.dart';
import '../workspace/book/book_chip.dart';
import '../workspace/book/repertoire_tree.dart' show TreePlace;
import '../workspace/document/session_results.dart' show BoardHold;
import '../workspace/search/finds_panel.dart';
import '../workspace/search/search_results.dart' show DraftOffer;
import '../workspace/workspace.dart';
import '../workspace/workspace_hooks.dart';
import '../workspace/workspace_keys.dart';
import '../workspace/workspace_tabs.dart';
import '../workspace/workspace_view.dart';
import 'board_doors.dart';
import 'database_view.dart';
import 'draft_lines.dart';
import 'full_screen.dart';
import 'job_door.dart';
import 'layout_memory.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'player_wiring.dart';
import 'repertoire_views.dart';
import 'search_door.dart';
import 'top_bar.dart';
import 'train_doors.dart';
import 'training_visibility.dart';
import 'trap_lines.dart';
import 'window_actions.dart';
import 'window_columns.dart';
import 'window_keys.dart';
import 'workspace_requests.dart';

/// The window: a top bar with the mode menu and the menus beside it, the
/// mode's list on the left and the workspace filling the rest. What the
/// lists, the explorer and the keys ask for across modes goes to
/// [WorkspaceRequests]; this draws its mode and its status and wires the
/// panels to it.
class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.requests,
    required this.workspace,
    required this.documents,
    required this.training,
    required this.labs,
    required this.players,
    required this.databases,
    this.tournaments,
    required this.fullScreen,
    required this.settingRows,
    required this.settingsAlso,
    this.onExplorerLogin,
    this.onDownloadTwic,
  });

  final WorkspaceRequests requests;
  final Workspace workspace;
  final DocumentModes documents;
  final TrainingModes training;
  final LabModes labs;
  final PlayerModes players;
  final DatabaseLibrary databases;
  final TournamentRun? tournaments;

  /// Whether the window fills the screen: F11, Esc and the View menu.
  final FullScreen fullScreen;

  /// The settings page's rows, as the app wires them, and the one owner
  /// besides the store they are built from: the Lichess account.
  final List<SettingGroup> Function() settingRows;
  final Listenable settingsAlso;
  final Future<bool> Function(BuildContext)? onExplorerLogin;
  final Future<bool> Function(BuildContext)? onDownloadTwic;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with ListeningState<Shell> {
  /// Whether the edit strip is open: `Read | Edit` in Repertoires, the
  /// viewer and Study, Board ▸ Edit moves and the strip's own Done elsewhere.
  /// Each mode keeps its own, in [_editingIn] while another is on screen.
  final _editing = ValueNotifier(false);
  final _editingIn = <ModeView, bool>{};

  /// The move being typed: the workspace's keys and a lesson type it, the
  /// board shows and plays it.
  final _moves = MoveEntry();

  /// Who holds the board: a lesson first, then its recap, a puzzle, and the
  /// explorer Book's free board.
  late final _claim = FirstClaim([
    _train.lines.board,
    _train.lines.recap,
    _train.puzzles.board,
    _ws.tree.board,
  ]);

  /// Each mode's list, tabs, menus and what it adds to the
  /// workspace; the window asks the one on screen.
  late final _views = modeViews(
    workspace: _ws,
    requests: _requests,
    documents: _docs,
    training: _train,
    labs: widget.labs,
    players: widget.players,
    databases: widget.databases,
    editing: _editing,
    trainDoors: () => _trainDoors,
    tournaments: widget.tournaments,
    lichessLogin: widget.onExplorerLogin,
  );

  /// Repertoires on Train: the same mode, with a card of its own.
  late final _training = TrainingView(
    _ws,
    _requests,
    _docs,
    _train,
    () => _trainDoors,
  );
  Iterable<ModeView> get _allViews => [..._views.values, _training];

  late final _layoutMemory = LayoutMemory(_ws.settings, [
    for (final view in _allViews) view.layout,
  ]);

  void _selectLayout() => _layoutMemory.select(
    _requests.training ? Mode.trainingName : _requests.mode.boardName,
    switch (_requests.mode) {
      Mode.repertoires when _requests.training => _train.lines.selection.root,
      Mode.repertoires ||
      Mode.study ||
      Mode.pgnViewer => _ws.session.source?.path,
      _ => null,
    },
    _view.layout,
    before: _requests.mode == Mode.myGames ? Mode.puzzlesName : null,
    among: switch (_ws.session.source) {
      final chapter?
          when _requests.mode == Mode.repertoires && !_requests.training =>
        p.dirname(chapter.path),
      _ => null,
    },
  );

  ModeView get _view =>
      _requests.training ? _training : _views[_requests.mode]!;

  /// What was on screen as last seen, and whether it was the mode's page, so
  /// what is left and what is come to can be told: they change through the
  /// requests, whoever asked — the mode menu, or a list that opens its file
  /// in another mode. A mode's page and its board are left and entered like
  /// two modes, and so are Repertoires on Train and off it.
  (ModeView, bool)? _shown;

  /// The last [WorkspaceRequests.listAsked] the list column answered.
  int _listAnswered = 0;

  void _requestsChanged() {
    _modeMayHaveChanged();
    if (_listAnswered == _requests.listAsked) return;
    _listAnswered = _requests.listAsked;
    _columns.showList();
  }

  void _modeMayHaveChanged() {
    final view = _view;
    final shown = (view, _requests.onPage);
    if (shown == _shown) return;
    final previous = _shown?.$1;
    if (previous != null) {
      if (previous != _training &&
          previous.tabs.selected == WorkspaceTab.analysis) {
        previous.tabs.show(WorkspaceTab.moves);
      }
      previous.left();
      _editingIn[previous] = _editing.value;
    }
    _ws.inspection?.hide();
    _shown = shown;
    _editing.value = _editingIn[view] ?? view.startsEditing;
    _aimTraining();
    _selectLayout();
    // Turning the card of Repertoires leaves the board as wide as it was;
    // the window opening on Train has it as it was left there.
    if (!_requests.resuming &&
        (previous is RepertoiresView && view == _training ||
            previous == _training && view is RepertoiresView)) {
      view.layout.resizeBoard(previous!.layout.boardFraction);
    }
    _ws.session.handEdits = view.handEdits;
    view.entered();
    _train.due.watch(_requests.mode == Mode.repertoires);
    _innerTabChanged();
    _columns.arrangeForMode();
  }

  /// What is trained follows what is on the board, in the two modes that
  /// train, while no sitting is under way.
  void _aimTraining() {
    final lines = _train.lines;
    if (lines.underWay) return;
    final board = _ws.session.source;
    if (_requests.training) {
      if (_requests.resuming) lines.selection.looksAt(board);
      lines.selection.enter(_ws.session.game == null ? board : null);
    } else if (_requests.mode == Mode.study) {
      lines.trainStudy(whole: lines.wholeStudy);
    }
  }

  /// The engine job named in the top bar, and the way back to it.
  late final _job = JobDoor(
    jobs: _ws.jobs,
    requests: _requests,
    views: _views,
    checkedPlayer: () => widget.players.analysis.player?.id,
    tournaments: widget.tournaments,
  );

  void _jobChanged() {
    _job.changed();
    if (mounted) setState(() {});
  }

  /// The reading card's tabs of the mode on screen.
  PaneTabs<WorkspaceTab> get _tabs => _view.tabs;

  bool get _inspecting =>
      !_requests.training &&
      _tabs.selected == WorkspaceTab.analysis &&
      (_ws.inspection?.active ?? false);
  Workspace get _boardWorkspace => _inspecting ? _ws.inspecting : _ws;

  /// Read or Edit for the board on screen: the scratch board's own while
  /// the Analysis tab holds it, so its switch never writes the source.
  ValueNotifier<bool> get _boardEditing =>
      _inspecting ? _ws.inspection!.editing : _editing;

  void _innerTabChanged() {
    if (!mounted) return;
    if (!_requests.training && _tabs.selected == WorkspaceTab.analysis) {
      if (!(_ws.inspection?.active ?? false)) unawaited(_showAnalysis());
    } else {
      _ws.inspection?.hide();
    }
    _tellWhoHasTheBoard();
    setState(() {});
  }

  Future<void> _showAnalysis() async {
    final tabs = _tabs;
    final shown =
        await _ws.inspection?.show(startEditing: _editing.value) ?? false;
    if (!mounted) return;
    if (!shown && tabs.selected == WorkspaceTab.analysis) {
      tabs.show(WorkspaceTab.moves);
    }
    setState(() {});
  }

  /// The document is told what has the board in its place, and takes no
  /// edit by hand meanwhile.
  void _tellWhoHasTheBoard() {
    _ws.session.boardHold = _train.lines.board.value != null
        ? BoardHold.lesson
        : _inspecting || _claim.value != null
        ? BoardHold.aside
        : BoardHold.none;
  }

  void _analysisChanged() {
    if (!mounted) return;
    if (!_requests.training &&
        !(_ws.inspection?.active ?? false) &&
        _tabs.selected == WorkspaceTab.analysis) {
      _tabs.show(WorkspaceTab.moves);
    }
    _tellWhoHasTheBoard();
    setState(() {});
  }

  late final _sitting = SittingInView(
    trainer: _train.lines,
    requests: _requests,
    trainTabOpen: () => _view.layout.visible.any(
      (i) => _view.layout.pane(i).selected == WorkspaceTab.train,
    ),
  );
  late final _puzzle = PuzzleInView(
    puzzles: _train.puzzles,
    requests: _requests,
    session: _ws.session,
  );

  /// Followed for the deleted chapters, whose list takes the column.
  late final Library _library;

  /// Which columns are side by side, and how wide.
  late final _columns = WindowColumns(requests: _requests, workspace: _ws);
  final _listContentKey = GlobalKey();
  final _outlineContentKey = GlobalKey();

  /// What the top bar's menus offer, and the dialogs they open.
  late final _actions = WindowActions(
    requests: _requests,
    workspace: _ws,
    documents: _docs,
    training: _train,
    columns: _columns,
    layoutMemory: _layoutMemory,
    doors: _doors,
    search: _search,
    fullScreen: widget.fullScreen,
    editing: _editing,
    view: () => _view,
    inspecting: () => _inspecting,
    settingRows: widget.settingRows,
    settingsAlso: widget.settingsAlso,
  );

  /// The window's keys over the workspace's, and the mouse's buttons.
  late final _keys = WindowKeys(
    requests: _requests,
    workspace: _ws,
    puzzles: _train.puzzles,
    columns: _columns,
    doors: _doors,
    actions: _actions,
    fullScreen: widget.fullScreen,
    view: () => _view,
    inspecting: () => _inspecting,
  );

  WorkspaceRequests get _requests => widget.requests;
  Workspace get _ws => widget.workspace;
  DocumentModes get _docs => widget.documents;
  TrainingModes get _train => widget.training;

  @override
  void initState() {
    super.initState();
    _selectLayout();
    _columns.arrangeForMode();
    for (final view in _allViews) {
      view.layout.addListener(_sitting.check);
      view.layout.addListener(_innerTabChanged);
    }
    _sitting.check();
    _puzzle.check();
    _shown = (_view, _requests.onPage);
    _listAnswered = _requests.listAsked;
    _aimTraining();
    // The mode the window opens on is entered as one switched to is: its
    // side of `Read | Edit` decides what a move on the board does, and its
    // own start (Bughouse's engine, a page's refresh) runs.
    if (_view.editSwitch) _editing.value = _view.startsEditing;
    _ws.session.handEdits = _view.handEdits;
    _view.entered();
    _train.due.watch(_requests.mode == Mode.repertoires);
    _requests.addListener(_requestsChanged);
    _library = _docs.library..addListener(_columns.followOutline);
    _ws.inspection?.addListener(_analysisChanged);
    _claim.addListener(_tellWhoHasTheBoard);
    _tellWhoHasTheBoard();
    _ws.jobs?.addListener(_jobChanged);
  }

  @override
  void dispose() {
    _requests.removeListener(_requestsChanged);
    _library.removeListener(_columns.followOutline);
    _ws.jobs?.removeListener(_jobChanged);
    _ws.inspection?.removeListener(_analysisChanged);
    _layoutMemory.dispose();
    _sitting.dispose();
    _puzzle.dispose();
    _editing.dispose();
    _moves.dispose();
    _claim.dispose();
    for (final view in _allViews) {
      view.layout.removeListener(_innerTabChanged);
      view.dispose();
    }
    _columns.dispose();
    super.dispose();
  }

  @override
  Listenable listenableOf(Shell widget) => Listenable.merge([
    widget.workspace.session,
    widget.training.lines.board,
    widget.training.lines.selection,
    widget.training.lines.trained,
  ]);

  /// The open chapter decides what is trained, the layout remembered for it
  /// and whether its outline is there.
  @override
  void changed() {
    _aimTraining();
    _selectLayout();
    _columns.followOutline();
  }

  late final _search = SearchDoor(
    search: _ws.search,
    settings: _ws.settings,
    requests: _requests,
  );

  late final _trainDoors = TrainDoors(
    requests: _requests,
    workspace: _ws,
    trainer: _train.lines,
    editing: _editing,
    view: () => _view,
    mounted: () => mounted,
  );

  /// While the explorer's Book is up the board is its free board; otherwise a
  /// move on the board is the puzzle's, or the document's.
  void _boardMove(String uci) {
    if (_ws.solitaire?.play(uci) == true) return;
    _ws.tree.watching ? _ws.tree.play(uci) : _train.puzzles.play(uci);
  }

  /// A clicked engine line goes to the Book's free board, follows stored
  /// moves on a revealed puzzle, or plays into the document. The document is
  /// not what a recap has on the board, so nothing is played there.
  void _engineMove(String uci) {
    if (_train.lines.recap.value != null) return;
    _suggestedMove(uci, book: _ws.tree.watching);
  }

  void _suggestedMove(String uci, {bool book = false}) {
    final puzzle = _train.puzzles.up;
    if (puzzle?.finished == false) return;
    if (book) return _ws.tree.play(uci);
    _ws.session.playMove(uci, existingOnly: puzzle != null);
  }

  /// The body of a tab the workspace does not draw: the mode's own first,
  /// then the Train tab every mode that has it shares.
  Widget? _tabBody(BuildContext context, WorkspaceTab tab) =>
      _view.tab(context, tab) ??
      switch (tab) {
        WorkspaceTab.train => TrainPane(
          trainer: _train.lines,
          onStudy: _requests.training
              ? () => unawaited(_trainDoors.studyLesson())
              : null,
          onImport: _requests.mode == Mode.study
              ? null
              : () => unawaited(_trainDoors.importCourse()),
          onSettings: () => unawaited(_actions.trainingSettings(context)),
          moves: _moves,
          onRead: (line) => unawaited(_trainDoors.readLine(line)),
          onChapter: (ref) => unawaited(_trainDoors.trainChapter(ref)),
          bookChip: BookChip(books: _ws.books, onEdit: _requests.editBooks),
        ),
        _ => null,
      };

  void _addTraps(List<KeptFind> traps) =>
      unawaited(addFinds(traps, requests: _requests, session: _ws.session));

  /// A trap's line trained in Repertoires, put in the draft first when no
  /// chapter plays it yet and the user agrees.
  void _trainFind(KeptFind kept) => unawaited(
    _train.traps.train(
      kept,
      addToDraft: (draft) async =>
          mounted &&
          await confirmAction(
            context,
            title: 'Add this line to “$draft”?',
            message: 'No chapter plays this line yet; training needs one.',
            confirm: 'Add and train',
            destructive: false,
          ),
      showTrain: () {
        if (!mounted) return;
        _requests
          ..switchTo(Mode.repertoires)
          ..train(true);
        _training.show(WorkspaceTab.train);
      },
    ),
  );

  late final _doors = BoardDoors(
    requests: _requests,
    workspace: _ws,
    inspecting: () => mounted && _inspecting,
  );

  /// A gap `Next gap` found in another chapter: that chapter at it, with the
  /// replies beside it.
  Future<void> _openGap(TreePlace place) async {
    final opened = await _requests.readInRepertoires(place.ref, place.sans);
    if (mounted && opened is RequestDone) _view.show(WorkspaceTab.replies);
  }

  void _saveHeld() => _actions.saveHeld(context);

  /// A context under the window's status scope.
  final _statusContext = GlobalKey();

  /// The mode is the requests'; a change to it redraws the window.
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Translucent: the board takes its presses without claiming the hit,
      // and the mouse's back and forward buttons are the window's anywhere.
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _keys.mouseButton,
        child: StatusScope(
          say: _requests.status.say,
          child: ListenableBuilder(
            key: _statusContext,
            // Reading quiets the board and editing gives it its tools back;
            // the columns redraw what they hold.
            listenable: Listenable.merge([_requests, _boardEditing, _columns]),
            builder: (context, _) => _requests.mode == Mode.repertoires
                ? PgnDropRegion(
                    library: _docs.library,
                    onOpen: (ref) => unawaited(_requests.open(ref)),
                    child: _modeWindow(),
                  )
                : _modeWindow(),
          ),
        ),
      ),
    );
  }

  /// The window of the mode on screen: its own screen under the row of
  /// tabs, keeping the window's screen keys, or the workspace under it.
  Widget _modeWindow() {
    final keys = _keys.screen(context);
    final screen = _view.screen(keys);
    return _window(
      screen == null
          ? null
          : _doors.onScreen(
              ScreenKeys(
                bindings: keys,
                child: Column(
                  children: [
                    _documentTabs(),
                    Expanded(child: screen),
                  ],
                ),
              ),
            ),
    );
  }

  /// The top bar with the status sentence in it, and under it [screen] — a
  /// mode's own — or the columns over the workspace.
  Widget _window(Widget? screen) => Column(
    children: [
      TopBar(
        mode: _requests.mode,
        onMode: _requests.switchTo,
        activity: _ws.jobs?.activeKind?.label,
        onActivity: _job.show,
        backTo: _requests.backTo?.label,
        forwardTo: _requests.forwardTo?.label,
        onBack: _keys.back,
        onForward: _keys.forward,
        onSettings: () => unawaited(_actions.settings(context)),
        // Under the status scope: a mode's own dialog run from the menu
        // says what became of it in the bar, as from its button.
        actions: () => _actions.entries(_statusContext.currentContext!),
        menus: () => _actions.menus,
        // What the menus there are and the entries' enabled states read.
        actionsChange: Listenable.merge([
          _view.changes,
          _boardEditing,
          _view.layout,
        ]),
        status: _status(_requests.status),
      ),
      const Divider(height: 1),
      Expanded(
        child:
            screen ??
            WorkspaceKeys(
              session: _boardWorkspace.session,
              editing: _boardEditing,
              moves: _moves,
              extra: _keys.all(context),
              leave: _keys.leave,
              save: _inspecting ? null : _saveHeld,
              escapeEndsEditing: _inspecting || !_view.editSwitch,
              child: Column(
                children: [
                  _documentTabs(),
                  Expanded(child: _split()),
                ],
              ),
            ),
      ),
    ],
  );

  /// The sentence redraws alone: it says nothing of the mode or its board.
  Widget _status(StatusLine line) => ListenableBuilder(
    listenable: line,
    builder: (context, _) => switch (line.text) {
      final text? => StatusBar(
        displaySan(context, text),
        action: line.action,
        problem: line.isProblem,
        onClose: () => line.say(null),
      ),
      null => const SizedBox.shrink(),
    },
  );

  /// Keeps where the row is scrolled to between a page and the board.
  final _tabRow = GlobalKey();

  Widget _documentTabs() => PaneTabStrip(
    key: _tabRow,
    tabs: _requests.documents.tabs,
    onSelect: (id) => unawaited(_requests.documents.select(id)),
    onClose: (id) => unawaited(_requests.documents.close(id)),
    onAdd: () => unawaited(_requests.documents.newBoard()),
    leastWidth: documentTabMinWidth,
    mostWidth: documentTabMaxWidth,
  );

  /// The columns the mode puts side by side, under one set of keys: the
  /// mode's own list, with the outline as its second page when a repertoire
  /// chapter is open, and the workspace filling the rest, with a divider to
  /// drag between them.
  /// A hidden list leaves a rail at the window's edge.
  Widget _split() => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!_columns.listShown) ListRail(onShow: _columns.toggleList),
      Expanded(
        key: const ValueKey('columns'),
        child: LayoutBuilder(
          builder: (context, room) {
            _columns.fit(room.maxWidth);
            return MultiSplitViewTheme(
              data: paneTheme(Theme.of(context).colorScheme),
              child: MultiSplitView(
                controller: _columns.controller,
                onDividerDragStart: (_) => _columns.keepWorkspaceRoom(),
                builder: _pane,
              ),
            );
          },
        ),
      ),
    ],
  );

  Widget _navigationList() => KeyedSubtree(
    key: _listContentKey,
    child: _columns.trapsShown
        ? ValueListenableBuilder(
            valueListenable: _train.lines.board,
            builder: (context, lesson, _) => FindsPanel(
              finds: _ws.finds,
              session: _ws.session,
              onOpen: _doors.openFind,
              onAdd:
                  _requests.mode == Mode.repertoires &&
                      (_ws.session.source ?? _columns.lookedAt) != null
                  ? _addTraps
                  : null,
              onTrain: _trainFind,
              onBack: _columns.leaveTraps,
              paged: _columns.outlineShown,
              backTo: switch (_columns.lookedAt?.from) {
                final from? =>
                  _requests.mode == Mode.repertoires
                      ? from.repertoire
                      : from.name,
                null => null,
              },
              concealed: lesson != null || _ws.session.shownTo != null,
            ),
          )
        : _view.list(),
  );

  /// The list and the outline in one column, a page each.
  Widget _pages() {
    final (:over, :list) = _view.pagedList;
    final traps = _columns.trapsShown;
    return NavigationPages(
      over: traps ? null : over,
      list: traps
          ? _navigationList()
          : KeyedSubtree(key: _listContentKey, child: list),
      outline: _navigationOutline(),
      listLabel: traps ? 'Traps' : 'Repertoires',
      selected: _columns.page,
      onSelected: _columns.showPage,
    );
  }

  Widget _navigationOutline() => ListenableBuilder(
    listenable: Listenable.merge([_train.lines.board, _train.due]),
    builder: (context, _) => OutlinePanel(
      key: _outlineContentKey,
      outline: _docs.outline,
      library: _docs.library,
      session: _ws.session,
      onOpen: (ref) => unawaited(_requests.open(ref)),
      onMade: (ref) => unawaited(_trainDoors.write(ref)),
      fixed: _requests.training,
      asking: _train.lines.board.value != null,
      dueIn: _train.due.inChapter,
    ),
  );

  /// The Databases page on the master games that reach the board's position,
  /// of the ones [rules] keep.
  void _searchGames(GameFilter rules) {
    (_views[Mode.databases]! as DatabasesView).searchBoard(rules);
    _requests.switchTo(Mode.databases);
  }

  /// What a draft chapter on the board offers in the Expectimax tab, in
  /// the mode that keeps repertoires.
  DraftOffer? _draftOffer() => _requests.mode != Mode.repertoires
      ? null
      : draftOffer(
          session: _ws.session,
          library: _docs.library,
          requests: _requests,
          search: _ws.search,
        );

  Widget _pane(BuildContext context, Area area) => switch (area.data) {
    // The mode's list or the Traps.
    WindowPane.list => ListFold(
      hide: _columns.toggleList,
      child: _columns.outlineShown ? _pages() : _navigationList(),
    ),
    _ => WorkspaceView(
      workspace: _boardWorkspace,
      tabs: _tabs,
      layout: _inspecting ? null : _view.layout,
      boardLayout: _view.layout,
      editing: _boardEditing,
      moves: _moves,
      hooks: WorkspaceHooks(
        editSwitch: !_inspecting && _view.editSwitch,
        onTurn: !_inspecting && _requests.mode == Mode.repertoires
            ? (side) => unawaited(_trainDoors.turn(side))
            : null,
        studyTools: !_inspecting && _view.studyTools,
        header: _view.header,
        underHeading: _inspecting ? null : _view.underHeading,
        underMoves: _inspecting ? null : _view.underMoves,
        chapterHeading: () => !_inspecting && _view.chapterHeading,
        // The Analysis tab is there to analyze: its engine is on hand.
        quietBoard: !_inspecting && _view.quietReading && !_boardEditing.value,
        paneActions: _inspecting ? null : () => _view.paneActions,
        explorerFileBar: _inspecting ? null : _view.explorerFileBar,
        gameCounter: !_inspecting && _view.gameCounter,
        gameOrdering: _view.gameOrdering,
        moveMenu: _inspecting ? null : _view.moveMenu,
        tabBody: _tabBody,
        boardClaim: _inspecting ? null : _claim,
        lesson: _inspecting ? null : _train.lines.board,
        trainingTools: _requests.training,
        onStudyLesson: _requests.training
            ? () => unawaited(_trainDoors.studyLesson())
            : null,
        onBoardMove: _inspecting ? null : _boardMove,
        onEngineMove: _inspecting ? null : _engineMove,
        onExplorerMove: _inspecting ? null : _suggestedMove,
        onSaveHeld: _inspecting ? null : _saveHeld,
        onExplorerLogin: widget.onExplorerLogin,
        onDownloadTwic: widget.onDownloadTwic,
        onSearchGames: _searchGames,
        onExplorerGame: (game, source, ply) => unawaited(
          _requests.openExplorerGame(game, source: source, ply: ply),
        ),
        // The draft opens where the search started, its values beside it.
        onOpenChapter: (ref) => unawaited(
          _requests.readInRepertoires(
            ref,
            _ws.search.found?.target.sans ?? const [],
          ),
        ),
        onSaveBoard: _inspecting || _requests.mode != Mode.repertoires
            ? null
            : () => unawaited(
                saveBoardToRepertoire(context, _doors, _docs.library),
              ),
        draftOffer: _inspecting ? null : _draftOffer,
        onShowTraps: _columns.showTraps,
        onToggleTraps: _columns.toggleTraps,
        // In Repertoires, at the position the book's move leads to.
        onOpenPlace: (place) =>
            unawaited(_requests.readInRepertoires(place.ref, place.sans)),
        onOpenGap: _openGap,
        onEditBooks: _requests.editBooks,
      ),
    ),
  };
}
