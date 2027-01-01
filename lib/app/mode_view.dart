import 'dart:async';

import 'package:flutter/material.dart';

import '../features/databases/database_library.dart';
import '../features/tournaments/tournament_run.dart';
import '../ui/app_action.dart';
import '../ui/pane_tabs.dart';
import '../workspace/action_layout.dart';
import '../workspace/document/document_actions.dart';
import '../workspace/document/game_ordering.dart';
import '../workspace/document/session_results.dart';
import '../workspace/explorer/explorer.dart';
import '../workspace/reading/move_tree_view.dart' show MoveMenu;
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'bughouse_view.dart';
import 'database_view.dart';
import 'document_views.dart';
import 'mode.dart';
import 'my_games_view.dart';
import 'player_views.dart';
import 'player_wiring.dart';
import 'repertoire_views.dart';
import 'tournament_view.dart';
import 'train_doors.dart';
import 'workspace_requests.dart';

/// What the window's own dialogs do, which the shell runs: they need its
/// context. The menus only point at them.
typedef ShellDialogs = ({
  VoidCallback saveCopy,
  VoidCallback search,
  VoidCallback accounts,
  VoidCallback addPgn,
});

/// What the top bar's menus are built from besides the mode: whether the edit
/// strip is open, the analysis board's entries (built only when a mode
/// offers them, since they read the shell's context), the dialogs, and the
/// window's context for the mode's own dialogs: the ones its screen opens
/// from its buttons, which the menus offer too.
typedef ModeMenu = ({
  ValueNotifier<bool> editing,
  List<AppAction> Function() board,
  ShellDialogs dialogs,
  BuildContext context,
});

/// One mode as the window shows it: its list on the left, the tabs of its
/// reading card, its menus, and what it adds to the workspace.
///
/// The shell asks the mode on screen rather than asking which mode is on
/// screen, so a mode's behaviour is in one class and a new mode is a new
/// subclass, not a new arm in every `switch` of the window. Each keeps its
/// own tabs for the life of the window, so what the user opened in one mode
/// is still open when they come back to it.
abstract base class ModeView {
  /// [explorer] is the mode's own, when its Explorer tab starts on a
  /// database of its own instead of the one the settings remember.
  ///
  /// [opensBeside] is for a mode whose first pane reads well at half the
  /// card's height: a tab picked while it is the only pane opens under it.
  ModeView(
    this.workspace,
    PaneTabs<WorkspaceTab> tabs, {
    Explorer? explorer,
    bool opensBeside = false,
    bool analysisInPanes = false,
  }) : _explorer = explorer,
       layout = ActionLayout(
         tabs,
         explorer ?? workspace.explorer,
         opensBeside: opensBeside,
         analysisInPanes: analysisInPanes,
       );

  final Workspace workspace;
  final Explorer? _explorer;

  /// The reading card's tabs in this mode: which are open and which is up.
  final ActionLayout layout;
  PaneTabs<WorkspaceTab> get tabs => layout.tabs;

  /// Brings [tab] up where it is open, else opens it as the layout opens a
  /// picked tab.
  void show(WorkspaceTab tab) => layout.reveal(tab);

  /// The left column.
  Widget list();

  /// The left column when the outline shares its room, a page each: the
  /// list, and what stands over both pages.
  ({Widget? over, Widget list}) get pagedList => (over: null, list: list());

  /// The top bar's menus here, in [TopMenu]'s order: only ones with something
  /// in them. Asked whenever [changes] says so, the engine's lines among it,
  /// so it reads a flag or two and builds nothing.
  List<TopMenu> get menus;

  /// Everything the menus offer in this mode now but View's rows, which are
  /// the window's. Asked when a menu opens.
  List<AppAction> actions(ModeMenu menu);

  /// What [menus] and the entries' enabled states read.
  Listenable get changes;

  /// Whether the mode has a page of its own up in place of the workspace, so
  /// there are no columns or panes to arrange.
  bool get onPage => false;

  /// Whether the moves are headed with the game's players.
  bool get header => true;

  /// Whether the board has the file's game counter under it.
  bool get gameCounter => true;
  GameOrdering? get gameOrdering => null;

  /// Whether the Board menu offers the game on a new analysis tab. The
  /// viewer and Study do not: moves played while reading already stay off
  /// the file.
  bool get offersNewAnalysis => true;

  /// Whether the card has `Read | Edit` at its foot: the modes that read a
  /// document and write in it.
  bool get editSwitch => false;

  /// What an edit made by hand does to the file on the board here: the
  /// window tells the session as the mode comes on screen.
  HandEdits get handEdits => HandEdits.written;

  /// Whether the mode opens on Edit the first time it comes on screen;
  /// after that it keeps the side the user left it on.
  bool get startsEditing => false;

  /// Whether editing offers the quiz markers a study's training reads, once
  /// they are asked for in the settings.
  bool get studyTools => false;

  /// Whether the game on the board is headed by its chapter's name, as the
  /// list beside it calls it.
  bool get chapterHeading => false;

  /// What a right-click on a move offers.
  MoveMenu? get moveMenu => null;

  /// Under the heading: what the mode says about the game before it is
  /// read; null for nothing.
  Widget? get underHeading => null;

  /// Under the moves, whatever tab is up, told whether the moves are in sight; null for
  /// nothing.
  Widget Function({required bool movesUp})? get underMoves => null;

  /// Whether the board has only what is in use under it while reading.
  bool get quietReading => false;

  /// Under the explorer's databases while `This file` is chosen.
  Widget? get explorerFileBar => null;

  /// What every pane's `+` offers under its tabs: what the mode keeps out
  /// of sight until it is asked for.
  List<AppAction> get paneActions => const [];

  /// The body of a tab only this mode has, or null.
  Widget? tab(BuildContext context, WorkspaceTab tab) => null;

  /// ↓ (1) / ↑ (−1) when the mode walks a list of its own; answers whether
  /// it took the key.
  bool walk(int by) => false;

  /// Space, when no puzzle is up: the viewer plays the game forward.
  void space() {}

  /// Esc, once the workspace has nothing left to leave; whether the mode
  /// left anything. My games ends a sitting of puzzles.
  bool leave() => false;

  /// Called when this mode comes on screen in place of another, or its
  /// page in place of its board or the other way, whoever switched to it.
  void entered() {}

  /// Called when what [entered] was called for goes off the screen.
  void left() {}

  /// The whole of the window under the top bar, for a mode on a page of
  /// its own rather than a list beside the workspace; null for the rest.
  /// The page binds [windowKeys] beside its own.
  Widget? screen(Map<ShortcutActivator, VoidCallback> windowKeys) => null;

  void dispose() {
    layout.dispose();
    _explorer?.dispose();
  }

  /// What can be done to the document on the board, in every mode that
  /// shows one as a document.
  /// [board] is false where another position on the board is no part of the
  /// mode.
  List<AppAction> documentEntries(
    ModeMenu menu, {
    bool copy = true,
    bool board = true,
  }) => documentActions(
    session: workspace.session,
    editing: menu.editing,
    editSwitch: editSwitch,
    onSaveCopy: copy ? menu.dialogs.saveCopy : null,
    board: board ? menu.board() : const [],
  );
}

/// The view of each mode, made once for the window. Repertoires is seen on
/// Read and Edit here; on Train it is a [TrainingView].
Map<Mode, ModeView> modeViews({
  required Workspace workspace,
  required WorkspaceRequests requests,
  required DocumentModes documents,
  required TrainingModes training,
  required LabModes labs,
  required PlayerModes players,
  required DatabaseLibrary databases,
  required ValueNotifier<bool> editing,
  required TrainDoors Function() trainDoors,
  TournamentRun? tournaments,
  Future<bool> Function(BuildContext)? lichessLogin,
}) {
  final study = StudyView(
    workspace,
    requests,
    documents,
    editing,
    training.lines,
    lichessLogin: lichessLogin,
  );
  return {
    for (final mode in Mode.values)
      mode: switch (mode) {
        Mode.repertoires => RepertoiresView(
          workspace,
          requests,
          documents,
          training,
          editing,
          trainDoors,
        ),
        Mode.pgnViewer => ViewerView(
          workspace,
          requests,
          documents,
          editing,
          training.myGames.accounts,
          training.additions,
        ),
        Mode.study => study,
        Mode.myGames => MyGamesView(workspace, requests, training),
        Mode.bughouse => BughouseView(workspace, labs, requests.input),
        Mode.players => PlayersView(
          workspace,
          requests,
          players,
          onTrainStudy: study.train,
          onTrainLines: (pick) => unawaited(trainDoors().trainChosen(pick)),
        ),
        Mode.databases => DatabasesView(workspace, databases, requests),
        Mode.engineTournament => TournamentView(
          workspace,
          tournaments,
          requests,
        ),
      },
  };
}
