import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../chess/explorer_choice.dart';
import '../chess/pgn/game_tree.dart' show NodePath;
import '../chess/tactics/reviewed_game.dart';
import '../features/my_games/my_games.dart';
import '../features/my_games/my_games_part.dart';
import '../features/pgn_viewer/export_dialog.dart';
import '../features/pgn_viewer/filter_pane.dart';
import '../features/pgn_viewer/list_choices.dart';
import '../features/pgn_viewer/pgn_viewer_panel.dart';
import '../features/pgn_viewer/player_side_choice.dart';
import '../features/study/quiz_menu.dart';
import '../features/study/studies_state.dart';
import '../features/study/study_actions.dart';
import '../features/study/study_panel.dart';
import '../features/trainer/trainer.dart';
import '../ui/app_action.dart';
import '../ui/app_icons.dart';
import '../ui/app_keys.dart';
import '../workspace/book/board_book.dart';
import '../workspace/book/board_book_pane.dart';
import '../workspace/book/book_chip.dart';
import '../workspace/book/repertoire_shelf.dart' show BookFileRef;
import '../workspace/document/game_ordering.dart';
import '../workspace/document/session_results.dart';
import '../workspace/document/study_drafts.dart';
import '../workspace/reading/move_tree_view.dart' show MoveMenu;
import '../workspace/review/solitaire.dart';
import '../workspace/review/solitaire_pane.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'read_edit.dart';
import 'workspace_requests.dart';

/// The three modes whose list opens a document: Repertoires, the viewer and
/// Study. They share the File and Board menus and differ in the list and in
/// the one file entry.
abstract base class DocumentModeView extends ModeView {
  DocumentModeView(
    super.workspace,
    super.tabs,
    this.requests, {
    super.explorer,
    super.opensBeside,
    super.analysisInPanes,
  });

  final WorkspaceRequests requests;

  /// Pasting a repertoire in Repertoires, closing the file elsewhere; null
  /// with none to close.
  AppAction? get fileEntry;

  @override
  Listenable get changes => Listenable.merge([
    workspace.session,
    workspace.saver,
    workspace.analysis,
    workspace.gaps,
    workspace.fill,
  ]);

  /// What the mode's list makes or brings in, as its buttons do: first in
  /// the File menu.
  List<AppAction> makes(ModeMenu menu) => const [];

  /// What the mode does with the document, after the file entries.
  List<AppAction> works(ModeMenu menu) => const [];

  @override
  List<AppAction> actions(ModeMenu menu) => [
    ...makes(menu),
    AppAction(
      AppKey.openFile.action,
      () => unawaited(requests.openPgnFile()),
      shortcut: AppKey.openFile.label,
      menu: TopMenu.file,
    ),
    ?fileEntry,
    ...works(menu),
    ...documentEntries(menu, copy: keepsCopies),
  ];

  /// Whether the File menu keeps a copy of what is open.
  bool get keepsCopies => true;
}

/// The PGN Viewer and Study: one card for reading a game and editing it.
/// `Read | Edit` at the foot of the card ([ReadEdit]) is the one difference
/// in what a move does there. Reading also quiets the board; editing gives
/// it its tools.
abstract base class _ReadingView extends DocumentModeView {
  _ReadingView(
    super.workspace,
    super.tabs,
    super.requests,
    this._modes,
    this.editing, {
    super.explorer,
  }) : super(opensBeside: true);

  final DocumentModes _modes;
  final ValueNotifier<bool> editing;
  late final _readEdit = ReadEdit(workspace, editing, say: requests.say);

  Solitaire? get _solitaire => workspace.solitaire;

  @override
  bool get editSwitch => true;

  @override
  HandEdits get handEdits => _readEdit.handEdits;

  @override
  Listenable get changes => Listenable.merge([
    super.changes,
    _modes.autoplay,
    ?workspace.review,
    ?_solitaire,
  ]);

  @override
  void entered() => _readEdit.enter();

  @override
  void left() {
    _modes.autoplay.stop();
    _solitaire?.stop();
    _readEdit.leave();
  }

  @override
  void space() {
    if (_solitaire?.active == true) return;
    _modes.autoplay.toggle();
  }

  /// Shows the Game review tab and starts the engine on the game, or stops
  /// the review that is running.
  void analyze() {
    final review = workspace.review;
    if (review == null) return;
    if (review.running) return review.stop();
    show(WorkspaceTab.review);
    unawaited(review.start());
  }

  /// Shows the Game review tab and reviews every game of the file.
  void _analyzeAll() {
    show(WorkspaceTab.review);
    unawaited(workspace.review?.startAll());
  }

  /// Shows the Solitaire tab with its setup, or ends the session.
  void solitaire() {
    final solitaire = _solitaire;
    if (solitaire == null) return;
    if (solitaire.active) return solitaire.stop();
    _modes.autoplay.stop();
    solitaire.offer();
    show(WorkspaceTab.solitaire);
  }

  /// My books, on the move where the game left the book.
  void _showMyLine() {
    show(WorkspaceTab.book);
    if (workspace.boardBook?.state case BoardBookChecked(
      :final verdict,
      :final game,
    )) {
      showBookMoment(workspace.session, verdict, game);
    }
  }

  @override
  Widget? get underHeading => switch (workspace.boardBook) {
    final book? => BookDeviationLine(book: book, onShowLine: _showMyLine),
    null => null,
  };

  /// Reading, a file is a book: what is not in use is not under the board.
  @override
  bool get quietReading => true;

  /// The engine, which a quiet board has no control on screen for: here,
  /// so it can be found. Off at any time, on only while the whole game is on
  /// view: it would read a hidden answer out.
  @override
  List<AppAction> get paneActions {
    final analysis = workspace.analysis;
    return [
      AppAction(
        analysis.enabled ? 'Engine off' : 'Engine on',
        analysis.enabled || workspace.session.shownTo == null
            ? () => unawaited(analysis.turn(!analysis.enabled))
            : null,
      ),
    ];
  }

  /// After a solitaire game, the next one to play: the next game of the
  /// file, or null when there is none to go to.
  VoidCallback? get _nextGame;

  @override
  Widget? tab(BuildContext context, WorkspaceTab tab) => switch (tab) {
    WorkspaceTab.solitaire when _solitaire != null => SolitairePane(
      solitaire: _solitaire!,
      onNextGame: _nextGame,
      onAddToStudy: () {
        final draft = _solitaire!.reviewDraft;
        if (draft != null) unawaited(requests.studies.add([draft]));
      },
    ),
    WorkspaceTab.book when workspace.boardBook != null => BoardBookPane(
      book: workspace.boardBook!,
      session: workspace.session,
      onReadBook: (place) =>
          unawaited(requests.readInRepertoires(place.file.ref, place.sans)),
      bookChip: BookChip(books: workspace.books, onEdit: requests.editBooks),
    ),
    _ => null,
  };

  @override
  bool leave() {
    final solitaire = _solitaire;
    if (solitaire == null || !solitaire.active) return false;
    solitaire.stop();
    return true;
  }

  /// Moves played on the board are already off the file while reading,
  /// and the Analysis tab holds a scratch copy of the game.
  @override
  bool get offersNewAnalysis => false;

  /// The same file in the other mode, on the same game; null for one the
  /// other mode does not read.
  AppAction? get _otherMode;

  /// Game only while there is a game to do something with.
  @override
  List<TopMenu> get menus => [
    TopMenu.file,
    TopMenu.board,
    if (workspace.session.chapter != null) TopMenu.game,
    TopMenu.view,
  ];

  @override
  List<AppAction> actions(ModeMenu menu) => [
    ...super.actions(menu),
    ?_otherMode,
    ?closeEntry,
    if (workspace.session.chapter != null) ..._gameActions(),
  ];

  /// Last in the File menu, as Close is.
  AppAction? get closeEntry;

  @override
  AppAction? get fileEntry => null;

  List<AppAction> _gameActions() {
    final autoplay = _modes.autoplay;
    final review = workspace.review;
    final playing = _solitaire?.active == true;
    return [
      AppAction(
        review?.running == true ? 'Stop analysis' : 'Analyze game',
        playing && _solitaire?.finished == false ? null : analyze,
        menu: TopMenu.game,
      ),
      if (review?.canReviewAll == true)
        AppAction('Analyze all games', _analyzeAll, menu: TopMenu.game),
      AppAction(
        playing ? 'Stop solitaire' : 'Solitaire chess',
        review?.running == true ? null : solitaire,
        menu: TopMenu.game,
      ),
      AppAction(
        autoplay.playing ? 'Stop playing' : 'Play through',
        autoplay.toggle,
        shortcut: AppKey.play.label,
        menu: TopMenu.game,
      ),
      AppAction('Add game to study…', _addGame, menu: TopMenu.game),
    ];
  }

  void _addGame() =>
      unawaited(requests.studies.add([?gameDraft(workspace.session)]));

  /// A move's menu adds the line through it to a study.
  List<AppAction> _addLine(NodePath path) => [
    AppAction(
      'Add line to study…',
      () => unawaited(
        requests.studies.add([?lineDraft(workspace.session, path)]),
      ),
      icon: AppIcons.add,
    ),
  ];
}

/// The files the PGN Viewer has open or has had open.
final class ViewerView extends _ReadingView {
  ViewerView(
    Workspace workspace,
    WorkspaceRequests requests,
    DocumentModes modes,
    ValueNotifier<bool> editing,
    this._myGames,
  ) : super(
        workspace,
        viewerTabs(),
        requests,
        modes,
        editing,
        // What is played in the file being read comes first here; the
        // databases are a click away.
        explorer: workspace.explorer.independent(
          starting: ExplorerSource.thisFile,
        ),
      );

  final MyGames _myGames;

  @override
  Listenable get changes => Listenable.merge([super.changes, _modes.viewer]);

  @override
  Widget? get explorerFileBar =>
      PlayerSideChoice(viewer: _modes.viewer, filter: _modes.filter);

  @override
  VoidCallback? get _nextGame =>
      _modes.viewer.file == null ? null : () => walk(1);

  @override
  Widget? tab(BuildContext context, WorkspaceTab tab) => switch (tab) {
    WorkspaceTab.filter => ViewerFilterPane(
      viewer: _modes.viewer,
      filter: _modes.filter,
      say: requests.say,
      onSaveToStudy: _addSelection,
      onPosition: _filterByPosition,
    ),
    _ => super.tab(context, tab),
  };

  @override
  GameOrdering? get gameOrdering => _modes.viewer;
  @override
  bool walk(int by) {
    if (_modes.viewer.file == null) return false;
    _modes.viewer.walk(by);
    return true;
  }

  /// The mistakes a review marked, into the puzzles of My games: those of
  /// the player followed, in every game of theirs in the file. With nobody
  /// followed, or somebody who is not in this file, those of the user's own
  /// side in the game on the board, or of the side at the bottom when the
  /// game is not theirs.
  Future<void> _addMistakes() async {
    final session = workspace.session;
    session.snapshot();
    final lines = session.chapter?.lines ?? const [];
    final viewer = _modes.viewer;
    final theirs = [
      for (final (index, line) in lines.indexed)
        if (viewer.followedIn(index) case (:final side, opponent: _))
          (line: line, side: side),
    ];
    final onBoard = session.game ?? (lines.length == 1 ? 0 : lines.length);
    if (theirs.isEmpty && onBoard < lines.length) {
      final line = lines[onBoard];
      theirs.add((
        line: line,
        side: _myGames.sideIn(line.tags) ?? session.orientation,
      ));
    }
    if (theirs.isEmpty) return;
    final others = <ReviewedMistakes>{};
    final found = <ReviewedMistakes>[];
    for (final (:line, :side) in theirs) {
      final game = mistakesOf(line, side);
      if (game == null) continue;
      found.add(game);
      if (_myGames.sideIn(line.tags) == side.opposite) others.add(game);
    }
    final whose = theirs.length > 1
        ? viewer.followed!
        : theirs.single.side == Side.white
        ? 'White'
        : 'Black';
    if (found.every((game) => game.puzzles.isEmpty)) {
      return requests.say('No mistakes by $whose to add.', problem: false);
    }
    final (:added, :hidden, :problem) = await _myGames.addReviewed(
      found,
      others: others,
    );
    if (problem != null) {
      return requests.say('The puzzles could not be saved: $problem.');
    }
    requests.say(
      switch (added) {
        0 => '$whose’s mistakes are already in your puzzles.',
        1 when hidden > 0 =>
          'Added 1 of $whose’s mistakes. Your filters hide it.',
        1 => 'Added 1 of $whose’s mistakes.',
        _ when hidden == 0 => 'Added $added of $whose’s mistakes.',
        _ when hidden >= added =>
          'Added $added of $whose’s mistakes. Your filters hide them.',
        _ =>
          'Added $added of $whose’s mistakes. Your filters hide $hidden '
              'of them.',
      },
      action: (label: 'Show puzzles', onPressed: _showPuzzles),
      problem: false,
    );
  }

  void _showPuzzles() {
    requests.switchTo(Mode.myGames);
    requests.myGames.turnTo(MyGamesPart.puzzles);
  }

  /// A study read here goes to Study on the same chapter.
  @override
  AppAction? get _otherMode => switch (_modes.studies.open) {
    final study? => AppAction(
      'Open in Study',
      () => unawaited(
        requests.openStudy(study, chapter: workspace.session.game ?? 0),
      ),
      menu: TopMenu.file,
    ),
    null => null,
  };

  /// A file is read here, not kept as a copy.
  @override
  bool get keepsCopies => false;

  /// What goes out of the whole file. Filtering, ordering and following a
  /// player are over the games themselves.
  @override
  List<AppAction> works(ModeMenu menu) => _outgoing(menu.context);

  @override
  List<AppAction> _gameActions() => [
    ...super._gameActions(),
    if (workspace.review case final review? when review.annotated)
      AppAction(
        'Add mistakes to puzzles',
        review.running ? null : () => unawaited(_addMistakes()),
        menu: TopMenu.game,
      ),
  ];

  /// Behind the `⋯` beside the file's name: what is done to the games listed.
  List<AppAction> _listActions(BuildContext context) {
    final viewer = _modes.viewer;
    final several = viewer.games.length > 1;
    return [
      AppAction(
        'Order games…',
        several ? () => unawaited(orderGamesOf(context, viewer)) : null,
      ),
      AppAction(
        'Follow a player…',
        several ? () => unawaited(followPlayerOf(context, viewer)) : null,
      ),
      ..._outgoing(context),
    ];
  }

  List<AppAction> _outgoing(BuildContext context) {
    final viewer = _modes.viewer;
    if (viewer.file == null) return const [];
    final busy = _modes.filter.busy;
    return [
      AppAction(
        'Export games…',
        busy
            ? null
            : () => unawaited(exportViewerPgn(context, viewer, requests.say)),
        icon: AppIcons.saveCopy,
        menu: TopMenu.file,
      ),
      AppAction(
        'Add games to study…',
        busy ? null : _addSelection,
        icon: AppIcons.add,
        menu: TopMenu.file,
      ),
    ];
  }

  void _addSelection() =>
      unawaited(requests.studies.add(_modes.viewer.selectionDrafts()));

  @override
  MoveMenu get moveMenu => _addLine;

  /// Keeps the games that reach the position on the board, which is the
  /// analysis board's while that is the one shown.
  void _filterByPosition() => _modes.filter.reaching(
    workspace.inspection?.active == true
        ? workspace.inspection!.session.cursor.boardFen
        : workspace.session.cursor.boardFen,
  );

  @override
  Widget list(Widget toggle) => PgnViewerPanel(
    viewer: _modes.viewer,
    filter: _modes.filter,
    onFilter: () => show(WorkspaceTab.filter),
    onOpen: (file) => unawaited(requests.openFile(file)),
    onBrowse: () => unawaited(requests.browse()),
    fileActions: (context) => [
      AppAction(
        AppKey.openFile.action,
        () => unawaited(requests.openPgnFile()),
        icon: AppIcons.open,
        shortcut: AppKey.openFile.label,
      ),
      ..._listActions(context),
      ?closeEntry,
    ],
    trailing: toggle,
  );

  @override
  AppAction? get closeEntry =>
      _modes.viewer.file == null ? null : _closeFile(requests);
}

/// Study: the studies and their chapters, and the quiz markers a
/// right-click puts on a move. It opens on Edit: a study is written in.
final class StudyView extends _ReadingView {
  StudyView(
    Workspace workspace,
    WorkspaceRequests requests,
    DocumentModes modes,
    ValueNotifier<bool> editing,
    this._trainer, {
    this.lichessLogin,
  }) : super(workspace, studyTabs(), requests, modes, editing);

  final Trainer _trainer;

  /// The Lichess login a send to Lichess may need.
  final Future<bool> Function(BuildContext)? lichessLogin;

  @override
  bool get startsEditing => true;

  @override
  bool get studyTools => true;

  /// A file that is no study has games, not chapters, wherever it is read.
  @override
  bool get chapterHeading => _modes.studies.open != null;

  void train() {
    _trainer.trainStudy();
    show(WorkspaceTab.train);
  }

  /// The studies are read again each time they come on screen: one
  /// imported or written since is listed.
  @override
  void entered() {
    super.entered();
    _trainer.trainStudy();
    unawaited(_modes.studies.refresh());
  }

  @override
  VoidCallback? get _nextGame {
    final session = workspace.session;
    final at = session.game;
    final count = session.gameCount;
    if (at == null || count == null || at + 1 >= count) return null;
    return session.nextGame;
  }

  /// The chapter in the PGN Viewer, to read it with the file's games list.
  @override
  AppAction? get _otherMode => switch (workspace.session.source) {
    final study? => AppAction(
      'Open in PGN Viewer',
      () =>
          unawaited(requests.readInViewer(study, game: workspace.session.game)),
      menu: TopMenu.file,
    ),
    null => null,
  };

  @override
  MoveMenu get moveMenu =>
      (path) => [...quizMenuItems(workspace.session, path), ..._addLine(path)];

  @override
  Listenable get changes => Listenable.merge([super.changes, _modes.studies]);

  /// The study panel's own buttons, from the menu.
  @override
  List<AppAction> makes(ModeMenu menu) {
    final studies = _modes.studies;
    final busy = studies.busy;
    final context = menu.context;
    return [
      AppAction(
        'New study…',
        busy ? null : () => unawaited(newStudy(context, studies, _became)),
        menu: TopMenu.file,
      ),
      if (studies.open != null)
        AppAction(
          'New chapter…',
          busy
              ? null
              : () => unawaited(
                  newStudyChapter(context, workspace.session, requests.say),
                ),
          menu: TopMenu.file,
        ),
      AppAction(
        'Import chapters…',
        busy
            ? null
            : () => unawaited(importChapters(context, studies, _became)),
        menu: TopMenu.file,
      ),
    ];
  }

  @override
  List<AppAction> works(ModeMenu menu) {
    final studies = _modes.studies;
    return [
      if (studies.sender != null && studies.open != null)
        AppAction(
          'Send to Lichess…',
          studies.busy
              ? null
              : () => unawaited(
                  sendStudyToLichess(
                    menu.context,
                    studies,
                    workspace.session,
                    onLogIn: lichessLogin,
                  ),
                ),
          menu: TopMenu.file,
        ),
    ];
  }

  /// What a change from the menu became: the sentence when it did not
  /// happen, the study it made or filled opened when it did.
  void _became(StudyResult result) => switch (result) {
    final StudyProblem problem => requests.say(
      problem.sentence,
      action: retryAction(problem, _became),
    ),
    StudyDone(:final opened?, :final chapter) => unawaited(
      requests.open(opened, game: chapter ?? 0),
    ),
    StudyDone() => null,
  };

  @override
  Widget list(Widget toggle) => StudyPanel(
    studies: _modes.studies,
    onTrain: train,
    session: workspace.session,
    onOpen: (study, chapter) => unawaited(requests.open(study, game: chapter)),
    onLichessLogin: lichessLogin,
    trailing: toggle,
  );

  /// A study opens from the list beside it, not the viewer's, so whatever
  /// is on the board is what there is to close.
  @override
  AppAction? get closeEntry =>
      workspace.session.source == null ? null : _closeFile(requests);
}

AppAction _closeFile(WorkspaceRequests requests) => AppAction(
  'Close file',
  () => unawaited(requests.closeFile()),
  menu: TopMenu.file,
);
