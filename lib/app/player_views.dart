import 'dart:async';

import 'package:flutter/material.dart';

import '../chess/fen.dart';
import '../chess/pgn/game_tree.dart';
import '../features/players/analysis_panel.dart';
import '../features/players/master_games_dialog.dart';
import '../features/players/player_analysis.dart';
import '../features/players/player_book_pane.dart';
import '../features/players/player_dialogs.dart';
import '../features/players/player_games.dart';
import '../features/players/player_tree_pane.dart';
import '../features/players/players_screen.dart';
import '../storage/chapter_files.dart';
import '../ui/app_action.dart';
import '../ui/app_icons.dart';
import '../ui/pane_tabs.dart';
import '../ui/screen_keys.dart';
import '../workspace/book/book_verdict_view.dart' show leftBookMoment;
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'player_wiring.dart';
import 'workspace_requests.dart';

final class PlayerAnalysisView extends ModeView {
  PlayerAnalysisView(Workspace workspace, this.requests, this.players)
    : super(
        workspace,
        PaneTabs(
          const [
            PaneTab(WorkspaceTab.player, 'Player openings', pinned: true),
            PaneTab(WorkspaceTab.moves, 'Game'),
            PaneTab(WorkspaceTab.playerBook, 'My book'),
            PaneTab(WorkspaceTab.explorer, 'Explorer'),
            PaneTab(WorkspaceTab.search, 'Expectimax'),
          ],
          open: const [
            WorkspaceTab.moves,
            WorkspaceTab.playerBook,
            WorkspaceTab.explorer,
          ],
        ),
      );
  final WorkspaceRequests requests;
  final PlayerModes players;
  @override
  Listenable get changes => Listenable.merge([
    players.analysis,
    players.hunt,
    workspace.session,
    workspace.analysis,
  ]);
  @override
  bool get gameCounter => false;
  @override
  void entered() {
    workspace.session.holdsEdits = true;
    unawaited(players.directory.load());
  }

  @override
  void left() {
    workspace.session.holdsEdits = false;
  }

  Future<bool> _open(int index, PlayerPosition? at, {Fen? fen}) async {
    final analysis = players.analysis;
    final corpus = analysis.corpus;
    if (corpus == null || index < 0 || index >= corpus.games.length) {
      return false;
    }
    final game = corpus.games[index];
    fen ??= at?.fen;
    if (!await analysis.currentSources()) {
      requests.say(
        'Games changed. Reload this player before opening a result.',
      );
      return false;
    }
    final result = await requests.openGame(
      ChapterRef.at(game.source.file.path),
      game: game.source.index,
      ply: 0,
      side: game.side,
    );
    if (result is! RequestDone || !identical(corpus, analysis.corpus)) {
      return false;
    }
    if (workspace.session.persistedRevision !=
        analysis.revisionOf(game.source.file)) {
      requests.say(
        'This file changed. Reload the player before opening a result.',
      );
      return false;
    }
    if (fen != null) {
      final path = workspace.session.tree?.mainLineTo(fen);
      if (path != null) workspace.session.cursor.goTo(path);
    }
    return true;
  }

  /// The chosen player's games out of the master games database.
  Future<void> _masterGames(BuildContext context) async {
    final player = players.analysis.player;
    if (player == null) return;
    await showMasterGames(
      context,
      player,
      games: players.master,
      onAdd: (chosen) => players.addMasterGames(player, chosen),
      onDatabases: () => requests.switchTo(Mode.databases),
    );
  }

  @override
  Widget list(Widget toggle) => AnalysisPanel(
    players: players.directory,
    analysis: players.analysis,
    hunt: players.hunt,
    onOpen: (i, at) => unawaited(_open(i, at)),
    onChoose: players.choose,
    onImport: () => unawaited(players.importPgn()),
    onMasterGames: (context) => unawaited(_masterGames(context)),
    onDownload: (range) => unawaited(players.download(range)),
    onDirectory: players.showDirectory,
    trailing: toggle,
  );
  @override
  Widget? tab(BuildContext context, WorkspaceTab tab) => switch (tab) {
    WorkspaceTab.player => PlayerTreePane(
      analysis: players.analysis,
      session: workspace.session,
      onSave: () => unawaited(players.saveLine()),
      onOpen: (i) =>
          unawaited(_open(i, null, fen: workspace.session.cursor.fen)),
      onStart: () {
        final first = players.analysis.gameIndexes.firstOrNull;
        if (first != null) unawaited(_open(first, null));
      },
    ),
    WorkspaceTab.playerBook => PlayerBookPane(
      book: players.book,
      onBooks: requests.editBooks,
      onOpen: (gap) async {
        if (!await _open(gap.game, null)) return;
        final game = players.analysis.corpus?.games[gap.game];
        if (game != null &&
            workspace.session.source?.path == game.source.file.path) {
          workspace.session.cursor.goTo(
            NodePath.of(List.filled(leftBookMoment(gap.gap), 0)),
          );
        }
      },
    ),
    _ => null,
  };

  @override
  List<AppAction> actions(ModeMenu menu) => [
    AppAction('Players & prep', players.showDirectory, group: 'Player'),
    AppAction(
      'Get games',
      icon: AppIcons.download,
      players.analysis.player?.accounts.isNotEmpty == true &&
              !players.analysis.busy &&
              !players.analysis.deletingPlayer
          ? () => unawaited(
              players.analysis.select(players.analysis.player!, download: true),
            )
          : null,
      group: 'Player',
    ),
    AppAction(
      'Add PGN…',
      icon: AppIcons.open,
      players.analysis.player == null
          ? null
          : () => unawaited(players.importPgn()),
      group: 'Player',
    ),
    AppAction(
      'Add master games…',
      icon: AppIcons.add,
      players.analysis.player == null || players.analysis.busy
          ? null
          : () => unawaited(_masterGames(menu.context)),
      group: 'Player',
    ),
    AppAction(
      'Analyze with engine',
      players.analysis.corpus == null || players.hunt.running
          ? null
          : () {
              players.analysis.configure(list: PlayerList.weaknesses);
              unawaited(players.hunt.start());
            },
      group: 'Analysis',
    ),
    AppAction(
      'Check against my book',
      players.analysis.corpus == null
          ? null
          : () {
              tabs.show(WorkspaceTab.playerBook);
              unawaited(players.book.check());
            },
      group: 'Analysis',
    ),
    AppAction(
      'Add line to prep study',
      players.analysis.player == null
          ? null
          : () => unawaited(players.saveLine()),
      group: 'Study',
    ),
    ...documentEntries(menu),
    ...menu.board(),
    ...tabActions(tabs, layout: layout),
  ];
}

final class PlayersView extends ModeView {
  PlayersView(Workspace workspace, this.players, {this.onTrainStudy})
    : super(workspace, readingTabs());
  final PlayerModes players;
  final VoidCallback? onTrainStudy;
  @override
  Widget list(Widget toggle) => const SizedBox.shrink();

  /// A download or a changed username since the last visit shows in the
  /// counts.
  @override
  void entered() {
    unawaited(players.directory.load());
    unawaited(players.saved.refresh());
  }

  @override
  Listenable get changes =>
      Listenable.merge([players.directory, players.saved]);

  /// The page's own buttons: adding to whatever is listed, pasting a list
  /// of people, and reading it all again.
  @override
  List<AppAction> actions(ModeMenu menu) {
    final owner = players.directory;
    final blocked = owner.busy || owner.needsRetry;
    final groups = owner.showingGroups;
    final group = owner.group;
    final context = menu.context;
    return [
      AppAction(
        groups
            ? 'New group…'
            : group != null
            ? 'Add players…'
            : 'Add player…',
        blocked
            ? null
            : groups
            ? () => unawaited(saveGroupFrom(context, owner))
            : group != null
            ? () => unawaited(addToGroup(context, owner, group))
            : () => unawaited(editPlayer(context, owner)),
        icon: AppIcons.add,
        group: 'Players',
      ),
      if (!groups)
        AppAction(
          'Paste players…',
          blocked ? null : () => unawaited(importPlayers(context, owner)),
          icon: AppIcons.paste,
          group: 'Players',
        ),
      AppAction(
        'Refresh',
        () => unawaited(owner.load()),
        icon: AppIcons.refresh,
        group: 'Players',
      ),
    ];
  }

  @override
  Widget screen(Map<ShortcutActivator, VoidCallback> windowKeys) => ScreenKeys(
    bindings: windowKeys,
    child: Focus(
      autofocus: true,
      child: PlayersScreen(
        players: players.directory,
        saved: players.saved,
        onAnalyze: players.choose,
        onDeleteGames: players.deleteGames,
        onStudy: (p) => unawaited(players.openStudy(p)),
        onLink: (p) => unawaited(players.linkStudy(p)),
        onLinkedStudy: (path, chapter) =>
            unawaited(players.openLinkedStudy(path, chapter)),
        onGroupStudy: (g) => unawaited(players.openGroupStudy(g)),
        onTrainGroup: (g) =>
            unawaited(players.trainGroupStudy(g, onOpened: onTrainStudy)),
        onCopy: (g) => unawaited(players.exportGroup(g, copy: true)),
        onExport: (g) => unawaited(players.exportGroup(g)),
      ),
    ),
  );
}
