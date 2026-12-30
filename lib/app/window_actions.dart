import 'dart:async';

import 'package:flutter/widgets.dart';

import '../features/my_games/add_pgn.dart';
import '../features/my_games/my_games_block.dart';
import '../features/settings/setting_rows.dart';
import '../features/settings/settings_dialog.dart';
import '../ui/app_action.dart';
import '../ui/app_keys.dart';
import '../workspace/document/document_actions.dart';
import '../workspace/document/save_copy.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'board_doors.dart';
import 'document_views.dart';
import 'full_screen.dart';
import 'layout_memory.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'save_held.dart' as held;
import 'search_door.dart';
import 'window_columns.dart';
import 'workspace_requests.dart';

/// What the top bar's menus offer in the mode on screen, and the dialogs they
/// open: the settings, a copy of the file, the held moves saved, the PGN
/// exported.
final class WindowActions {
  WindowActions({
    required this.requests,
    required this.workspace,
    required this.documents,
    required this.training,
    required this.columns,
    required this.layoutMemory,
    required this.doors,
    required this.search,
    required this.fullScreen,
    required this.editing,
    required this.view,
    required this.inspecting,
    required this.settingRows,
    required this.settingsAlso,
  });

  final WorkspaceRequests requests;
  final Workspace workspace;
  final DocumentModes documents;
  final TrainingModes training;
  final WindowColumns columns;
  final LayoutMemory layoutMemory;
  final BoardDoors doors;
  final SearchDoor search;
  final FullScreen fullScreen;
  final ValueNotifier<bool> editing;

  /// The mode on screen, and whether its Analysis tab inspects a board of
  /// its own.
  final ModeView Function() view;
  final bool Function() inspecting;

  /// The settings page's rows, as the app wires them, and the one owner
  /// besides the store they are built from: the Lichess account.
  final List<SettingGroup> Function() settingRows;
  final Listenable settingsAlso;

  ModeView get _view => view();

  /// The menus on screen now. While the Analysis tab holds its own board the
  /// mode's own menu is away: its work is on the document's.
  List<TopMenu> get menus => inspecting()
      ? const [TopMenu.file, TopMenu.board, TopMenu.view]
      : _view.menus;

  /// Everything the menus offer now, in the mode on screen.
  List<AppAction> entries(BuildContext context) => [
    if (inspecting()) ..._inspected(context) else ..._modeActions(context),
    if (!_view.onPage) ...[
      if (_view is! ViewerView)
        AppAction(
          columns.positionsUp ? 'Back to the list' : 'Positions',
          columns.togglePositions,
          menu: TopMenu.view,
        ),
      AppAction('Reset layout', _resetLayout, menu: TopMenu.view),
    ],
    AppAction(
      fullScreen.on ? 'Leave full screen' : 'Full screen',
      fullScreen.toggle,
      shortcut: AppKey.fullScreen.label,
      menu: TopMenu.view,
    ),
  ];

  void _resetLayout() {
    layoutMemory.reset();
    columns.reset();
  }

  /// The files stay the mode's, and the board is the Analysis tab's: what is
  /// done with the mode's own board, which is out of sight, is not offered.
  List<AppAction> _inspected(BuildContext context) => [
    ..._modeActions(context).where((action) => action.menu == TopMenu.file),
    ...documentActions(
      session: workspace.inspecting.session,
      editing: workspace.inspection!.editing,
      editSwitch: false,
      board: doors.entries(context),
    ),
  ];

  List<AppAction> _modeActions(BuildContext context) => _view.actions((
    editing: editing,
    board: () => inspecting()
        ? const []
        : boardActions(
            context,
            doors: doors,
            library: documents.library,
            onAnalyze: _view.offersNewAnalysis
                ? () => unawaited(analyze())
                : null,
          ),
    dialogs: (
      saveCopy: () => unawaited(_saveCopy(context)),
      search: () => unawaited(search.search(_view.layout)),
      accounts: () => unawaited(editAccounts(context, training.myGames)),
      addPgn: () => unawaited(addPgnGames(context, training.myGames)),
    ),
    context: context,
  ));

  Future<void> settings(BuildContext context) => showSettingsDialog(
    context,
    store: workspace.settings,
    groups: settingRows,
    also: settingsAlso,
  );

  /// The settings page with only its Training rows: the Train tab's gear.
  Future<void> trainingSettings(BuildContext context) => showSettingsDialog(
    context,
    store: workspace.settings,
    groups: () => settingRows().where((g) => g.name == 'Training').toList(),
  );

  /// A board of its own in the Analysis tab, from the position on screen.
  Future<void> analyze() async {
    training.puzzles.inspectAlternative();
    documents.autoplay.stop();
    _view.tabs.add(WorkspaceTab.analysis.tab);
  }

  Future<void> _saveCopy(BuildContext context) async {
    final session = workspace.session;
    final source = CopySource(session);
    final name = await askCopyName(context);
    if (name == null || !context.mounted) return;
    if (!source.matches(session)) {
      return sayCopy(requests.status.say, copyOvertaken);
    }
    // A file this app may not write cannot have a copy beside it either.
    final result = await session.saveCopy(
      name,
      into: session.readOnly == null ? null : documents.viewer.collections,
    );
    if (!context.mounted) return;
    sayCopy(requests.status.say, result);
  }

  void saveHeld(BuildContext context) => unawaited(
    held.saveHeld(
      context,
      session: workspace.session,
      requests: requests,
      collections: documents.viewer.collections,
    ),
  );
}
