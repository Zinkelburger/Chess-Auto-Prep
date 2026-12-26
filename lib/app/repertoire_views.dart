import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../features/books/books_panel.dart';
import '../features/library/library_actions.dart';
import '../features/library/library_panel.dart';
import '../features/trainer/due_today.dart';
import '../features/trainer/today_strip.dart';
import '../features/trainer/trainer.dart';
import '../features/trainer/trainer_state.dart';
import '../storage/chapter_files.dart';
import '../ui/app_action.dart';
import '../ui/app_icons.dart';
import '../ui/app_keys.dart';
import '../workspace/book/book_chip.dart';
import '../workspace/book/repertoire_tree.dart' show TreePlace;
import '../workspace/document/chapter_commands.dart';
import '../workspace/document/session_results.dart';
import '../workspace/reading/edit_switch.dart';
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
    requests,
  ]);

  void _open(ChapterRef ref) => unawaited(requests.open(ref));

  @override
  List<AppAction> makes(ModeMenu menu) {
    final context = menu.context;
    final library = _modes.library;
    final books = requests.editingBooks;
    return [
      AppAction(
        'New repertoire…',
        library.busy
            ? null
            : () => unawaited(newRepertoire(context, library, _doors().write)),
        icon: AppIcons.add,
        group: 'File',
      ),
      AppAction(
        'New chapter…',
        library.busy || _modes.outline.repertoire == null
            ? null
            : () => unawaited(
                newChapter(
                  context,
                  library,
                  _modes.outline,
                  workspace.session,
                  _doors().write,
                ),
              ),
        icon: AppIcons.add,
        group: 'File',
      ),
      AppAction(
        books ? 'New opening book…' : 'Edit opening books',
        books ? menu.dialogs.newBook : requests.editBooks,
        icon: books ? AppIcons.add : AppIcons.edit,
        group: 'File',
      ),
    ];
  }

  @override
  Widget list(Widget toggle) => _list(toggle, today: true);

  /// What is due stays in sight over the outline's page too.
  @override
  ({Widget? over, Widget list}) get pagedList => (
    over: ListenableBuilder(
      listenable: Listenable.merge([requests, _modes.library]),
      builder: (context, _) =>
          requests.editingBooks || _modes.library.repertoires.isEmpty
          ? const SizedBox.shrink()
          : _today(),
    ),
    list: _list(const SizedBox.shrink(), today: false),
  );

  /// The list, with its name and what is due over it ([today]) where no page
  /// tab names it already.
  Widget _list(Widget toggle, {required bool today}) => ListenableBuilder(
    listenable: Listenable.merge([workspace.session, _due]),
    builder: (context, _) => requests.editingBooks
        ? BooksPanel(
            books: workspace.books,
            catalog: _modes.library.catalog,
            onOpenChapter: _open,
            onBack: requests.closeBooks,
            trailing: toggle,
          )
        : LibraryPanel(
            library: _modes.library,
            selected: workspace.session.source,
            onOpen: _open,
            onMade: _doors().write,
            today: today ? _today() : null,
            dueIn: _due.inRepertoire,
            dueInChapter: _due.inChapter,
            onTrain: _doors().trainRepertoire,
            headed: today,
            trailing: toggle,
          ),
  );

  Widget _today() => TodayStrip(
    due: _due,
    trainer: _trainer,
    training: requests.training,
    bookChip: BookChip(
      books: workspace.books,
      onEdit: requests.editBooks,
      small: true,
    ),
    onReview: () => unawaited(_doors().startToday(due: true)),
    onLearn: () => unawaited(_doors().startToday(due: false)),
    onResume: _doors().resume,
  );

  @override
  AppAction get fileEntry => AppAction(
    'Paste PGN as repertoire',
    () => unawaited(requests.imports.pasteRepertoire()),
    // On the analysis board Ctrl+V pastes onto the board instead.
    shortcut: workspace.session.isScratch ? null : AppKey.paste.label,
    group: 'File',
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
  ) : _readEdit = ReadEdit(workspace, editing, say: requests.say),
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
  void entered() => _readEdit.enter();

  @override
  void left() => _readEdit.leave();

  /// A gap in another chapter: that chapter, with the replies beside it.
  Future<void> _openGap(TreePlace place) async {
    final opened = await requests.readInRepertoires(place.ref, place.sans);
    if (opened is RequestDone) show(WorkspaceTab.replies);
  }

  /// The chapter as a repertoire — its gaps, its side and the fill — or, on
  /// the analysis board, the search from it.
  @override
  List<AppAction> works(ModeMenu menu) {
    final session = workspace.session;
    return [
      AppAction(
        'Expectimax from here',
        workspace.fill.canStart ? menu.dialogs.search : null,
        group: 'Repertoire',
      ),
      // The Expectimax tab has the button; a draft may open on its moves.
      if (draftOffer(
            session: session,
            library: _modes.library,
            requests: requests,
            fill: workspace.fill,
          )
          case final offer?)
        AppAction('Add to ${offer.chapter}', offer.add, group: 'Repertoire'),
      // The analysis board is no repertoire: nothing to train, no gaps.
      AppAction(
        'Train this chapter',
        session.chapter == null || session.isScratch
            ? null
            : () => unawaited(_doors().turn(CardSide.train)),
        group: 'Repertoire',
      ),
      AppAction(
        'Next gap',
        workspace.gaps.canNextGap && !session.isScratch
            ? () => workspace.gaps.nextGap(
                open: (place) => unawaited(_openGap(place)),
              )
            : null,
        group: 'Repertoire',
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
          group: 'Repertoire',
        ),
      if (session.chapter case final chapter? when chapter.game == null)
        AppAction(
          chapter.side == Side.white ? 'Play as Black' : 'Play as White',
          session.isScratch || !session.takesHandEdits
              ? null
              : () => setSide(session, chapter.side.opposite),
          group: 'Repertoire',
        ),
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
        group: 'Training',
      ),
      AppAction(
        'Review',
        ready && _trainer.queues.reviewCount > 0
            ? () => sit(_trainer.review)
            : null,
        group: 'Training',
      ),
    ];
  }

  /// Editing here is turning the card to Edit.
  @override
  List<AppAction> documentEntries(ModeMenu menu) => [
    for (final action in super.documentEntries(menu))
      if (action.label == 'Edit')
        AppAction(
          'Edit',
          () => unawaited(_doors().turn(CardSide.edit)),
          icon: action.icon,
          group: action.group,
        )
      else
        action,
  ];
}
