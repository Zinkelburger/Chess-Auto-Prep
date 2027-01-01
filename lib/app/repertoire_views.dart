import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../chess/pgn/line_edits.dart' show startMoves;
import '../features/books/books_panel.dart';
import '../features/library/library_actions.dart';
import '../features/library/library_panel.dart';
import '../features/library/line_actions.dart';
import '../features/library/make_chapters.dart';
import '../features/library/repertoire_menu.dart';
import '../features/library/start_button.dart';
import '../features/trainer/due_today.dart';
import '../features/trainer/trainer.dart';
import '../features/trainer/trainer_state.dart';
import '../features/trainer/training_problem.dart';
import '../storage/chapter_files.dart';
import '../ui/app_action.dart';
import '../ui/app_keys.dart';
import '../workspace/book/gap_strip.dart';
import '../workspace/book/repertoire_tree.dart' show TreePlace;
import '../workspace/book/replies.dart' show RepliesShown;
import '../workspace/document/chapter_commands.dart';
import '../workspace/document/session_results.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'document_views.dart';
import 'draft_lines.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'read_edit.dart';
import 'train_doors.dart';
import 'workspace_requests.dart';

/// Repertoires, seen from one side of `Read | Edit | Train`: the same list
/// on the left and the same documents, with a card of its own for reading
/// and building and one for training. A file opened or pasted here becomes a
/// repertoire. A tool picked over a lesson opens under it, so the lesson stays
/// in view; on Read and Edit it is one more tab.
abstract base class _RepertoireView extends DocumentModeView {
  _RepertoireView(
    super.workspace,
    super.tabs,
    super.requests,
    this._modes,
    this._trainer,
    this._due,
    this._doors, {
    super.analysisInPanes,
  }) : super(opensBeside: true);

  final DocumentModes _modes;
  final Trainer _trainer;
  final DueToday _due;

  /// Where training is started from the list, and the card turned.
  final TrainDoors Function() _doors;

  @override
  bool get editSwitch => true;

  @override
  Listenable get changes => Listenable.merge([
    super.changes,
    _modes.library,
    _modes.outline,
    _trainer,
    _due,
    requests,
  ]);

  void _open(ChapterRef ref) => unawaited(requests.open(ref));

  @override
  List<TopMenu> get menus => const [
    TopMenu.file,
    TopMenu.board,
    TopMenu.repertoire,
    TopMenu.view,
  ];

  @override
  List<AppAction> makes(ModeMenu menu) {
    final context = menu.context;
    final library = _modes.library;
    return [
      AppAction(
        'New repertoire',
        library.busy
            ? null
            : () => unawaited(newRepertoire(context, library, _doors().write)),
        menu: TopMenu.file,
      ),
      if (_modes.outline.repertoire case final into?)
        AppAction(
          'New chapter',
          library.busy
              ? null
              : () => unawaited(
                  newChapter(context, library, into, _doors().write),
                ),
          menu: TopMenu.file,
        ),
    ];
  }

  @override
  Widget list() => _list(headed: true);

  /// The files' own rows come last, the everyday ones first.
  @override
  List<AppAction> actions(ModeMenu menu) => [
    ...super.actions(menu),
    ...repertoireFileActions(
      menu.context,
      _modes.library,
      _modes.outline.repertoire == null ? null : workspace.session.source,
      onRestored: _open,
      onDeleted: () {
        _modes.library.listDeleted(true);
        requests.closeBooks();
      },
    ),
    if (!requests.editingBooks)
      AppAction('Edit opening books', requests.editBooks, menu: TopMenu.file),
  ];

  @override
  void left() => _modes.library.listDeleted(false);

  /// A training file that cannot be read is said over the outline's page too.
  @override
  ({Widget? over, Widget list}) get pagedList => (
    over: _overPages(TrainingProblem(due: _due)),
    list: _list(headed: false),
  );

  /// [child] while the repertoires are listed, and there are some.
  Widget _overPages(Widget child) => ListenableBuilder(
    listenable: Listenable.merge([requests, _modes.library]),
    builder: (context, _) =>
        requests.editingBooks || _modes.library.repertoires.isEmpty
        ? const SizedBox.shrink()
        : child,
  );

  /// The list, [headed] by its name where no page tab names it already.
  Widget _list({required bool headed}) => ListenableBuilder(
    listenable: Listenable.merge([workspace.session, _due, workspace.books]),
    builder: (context, _) => requests.editingBooks
        ? BooksPanel(
            books: workspace.books,
            catalog: _modes.library.catalog,
            onOpenChapter: _open,
            onBack: requests.closeBooks,
          )
        : LibraryPanel(
            library: _modes.library,
            selected: workspace.session.source,
            onOpen: _open,
            onMade: _doors().write,
            problem: headed ? TrainingProblem(due: _due) : null,
            dueIn: _due.inRepertoire,
            dueInChapter: _due.inChapter,
            onTrain: _doors().trainRepertoire,
            headed: headed,
          ),
  );

  @override
  AppAction get fileEntry => AppAction(
    'Paste PGN as repertoire',
    () => unawaited(requests.imports.pasteRepertoire()),
    // On an analysis board, the Analysis tab's too, Ctrl+V pastes onto the
    // board instead.
    shortcut:
        workspace.session.isScratch || workspace.inspection?.active == true
        ? null
        : AppKey.paste.label,
    menu: TopMenu.file,
  );
}

/// Repertoires on Read and Edit ([ReadEdit]). It opens on Edit, a repertoire
/// being written in; on Read the moves tried stay off the file. The board
/// keeps its tools on both.
final class RepertoiresView extends _RepertoireView {
  RepertoiresView(
    Workspace workspace,
    WorkspaceRequests requests,
    DocumentModes modes,
    TrainingModes training,
    ValueNotifier<bool> editing,
    TrainDoors Function() doors,
  ) : _readEdit = ReadEdit(workspace, editing, say: requests.status.say),
      super(
        workspace,
        newWorkspaceTabs(),
        requests,
        modes,
        training.lines,
        training.due,
        doors,
      ) {
    layout.startBuilding();
  }

  final ReadEdit _readEdit;

  @override
  HandEdits get handEdits => _readEdit.handEdits;

  @override
  bool get startsEditing => true;

  @override
  Widget? get underHeading => !_readEdit.editing.value
      ? null
      : StartButton(
          library: _modes.library,
          outline: _modes.outline,
          session: workspace.session,
        );

  /// The gaps of the chapter being written, and the round through them.
  @override
  Widget Function({required bool movesUp})? get underMoves =>
      !_readEdit.editing.value
      ? null
      : ({required movesUp}) => GapStrip(
          session: workspace.session,
          gaps: workspace.gaps,
          round: workspace.round,
          atRest: movesUp,
          onOpen: _openPlace,
          onMakeChapters: _makeChapters,
        );

  Future<bool> _openPlace(TreePlace place) async =>
      await requests.readInRepertoires(place.ref, place.sans) is RequestDone;

  /// What makes chapters of the moves at the board's position; null where
  /// there are none to offer or the moves to it are not known.
  VoidCallback? _makeChapters(BuildContext context) {
    final into = _modes.outline.repertoire;
    final session = workspace.session;
    final open = session.source;
    final chapter = session.chapter;
    if (into == null || open == null || chapter == null) return null;
    if (chapter.game != null || !session.takesHandEdits) return null;
    if (_modes.library.busy || startMoves(chapter) == null) return null;
    final options = _chapterMoves();
    if (options.isEmpty) return null;
    return () => unawaited(
      makeChapters(
        context,
        _modes.library,
        into,
        open,
        moves: _modes.library.boardIn(into)?.moves ?? const [],
        options: options,
      ),
    );
  }

  /// The moves played at the board's position that lead to nothing the book
  /// holds, most often played first. Those ticked are the replies that need
  /// an answer, or of our own the ones often played.
  List<ChapterMove> _chapterMoves() {
    final walk = workspace.gaps.walk;
    final RepliesShown(:rows, :ourMove) = switch (workspace.replies.table) {
      final RepliesShown shown => shown,
      _ => const RepliesShown([], ourMove: false),
    };
    return [
      for (final row in rows)
        if (walk != null && !walk.book.holds(row.after.position))
          ChapterMove(
            san: row.san,
            share: row.share,
            likely: ourMove ? row.share >= _oftenPlayed : row.gap,
          ),
    ];
  }

  static const _oftenPlayed = 0.1;

  @override
  void entered() => _readEdit.enter();

  @override
  void left() {
    super.left();
    _readEdit.leave();
  }

  /// What there is to train now over the opening book in use: the lesson that
  /// is paused, else the lines due, else new ones. Null with nothing to do.
  AppAction? _today() {
    if (_trainer.lesson?.suspended ?? false) {
      return AppAction(
        'Resume the lesson',
        _doors().resume,
        menu: TopMenu.repertoire,
      );
    }
    if (_due.unreadable) return null;
    return switch (_due.inUse) {
      null => null,
      0 when _due.anyNew != true => null,
      0 => AppAction(
        'Learn new lines',
        () => unawaited(_doors().startToday(due: false)),
        menu: TopMenu.repertoire,
      ),
      final lines => AppAction(
        lines == 1 ? 'Review 1 line due' : 'Review $lines lines due',
        () => unawaited(_doors().startToday(due: true)),
        menu: TopMenu.repertoire,
      ),
    };
  }

  /// The chapter as a repertoire — its gaps, its side, the search, and the file
  /// itself — or, on the analysis board, the search from it. Train is the card's own switch.
  @override
  List<AppAction> works(ModeMenu menu) {
    final session = workspace.session;
    final chapter = session.isScratch ? null : session.chapter;
    return [
      ?_today(),
      AppAction(
        'Expectimax from here',
        workspace.search.canStart ? menu.dialogs.search : null,
        menu: TopMenu.repertoire,
      ),
      // The Expectimax tab has the button; a draft may open on its moves.
      if (draftOffer(
            session: session,
            library: _modes.library,
            requests: requests,
            search: workspace.search,
          )
          case final offer?)
        AppAction(
          'Add to ${offer.chapter}',
          offer.add,
          menu: TopMenu.repertoire,
        ),
      // The analysis board is no repertoire: no gaps, no audit and no side.
      if (chapter != null) ...[
        AppAction(
          'Fill gaps',
          workspace.round.canStart
              ? () => workspace.round.start(_openPlace)
              : null,
          menu: TopMenu.repertoire,
        ),
        AppAction(
          'Make chapters',
          _makeChapters(menu.context),
          menu: TopMenu.repertoire,
        ),
        if (workspace.audit case final audit?)
          AppAction(
            'Audit this chapter',
            audit.canStart
                ? () {
                    show(WorkspaceTab.audit);
                    unawaited(audit.start());
                  }
                : null,
            menu: TopMenu.repertoire,
          ),
        if (chapter.game == null && session.takesHandEdits)
          AppAction(
            chapter.side == Side.white ? 'Play as Black' : 'Play as White',
            () => setSide(session, chapter.side.opposite),
            menu: TopMenu.repertoire,
          ),
        ...repertoireMenuActions(
          menu.context,
          _modes.library,
          _modes.outline,
          LineActions(
            library: _modes.library,
            outline: _modes.outline,
            session: session,
          ),
        ),
      ],
    ];
  }
}

/// Repertoires on Train: the Train tab first on the card and always there,
/// with the building put away. Nothing done here changes the file.
final class TrainingView extends _RepertoireView {
  TrainingView(
    Workspace workspace,
    WorkspaceRequests requests,
    DocumentModes modes,
    TrainingModes training,
    TrainDoors Function() doors,
  ) : super(
        workspace,
        trainerTabs(),
        requests,
        modes,
        training.lines,
        training.due,
        doors,
        analysisInPanes: true,
      );

  @override
  HandEdits get handEdits => HandEdits.none;

  /// Coming here is coming to train, whichever tab was left up.
  @override
  void entered() => show(WorkspaceTab.train);

  /// The two sittings, as the card's buttons start them.
  @override
  List<AppAction> works(ModeMenu menu) {
    final ready = switch (_trainer.state) {
      TrainerReady(:final progress) => !progress.stale && !_trainer.underWay,
      _ => false,
    };
    void sit(VoidCallback start) {
      show(WorkspaceTab.train);
      start();
    }

    return [
      AppAction(
        'Learn',
        ready && _trainer.queues.learnCount > 0
            ? () => sit(_trainer.learn)
            : null,
        menu: TopMenu.repertoire,
      ),
      AppAction(
        'Review',
        ready && _trainer.queues.reviewCount > 0
            ? () => sit(_trainer.review)
            : null,
        menu: TopMenu.repertoire,
      ),
    ];
  }
}
