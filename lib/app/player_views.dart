import 'dart:async';

import 'package:flutter/material.dart';

import '../chess/fen.dart';
import '../chess/players/player.dart';
import '../features/players/analysis_panel.dart';
import '../features/players/download_dialog.dart';
import '../features/players/likely_lines.dart';
import '../features/players/master_games_dialog.dart';
import '../features/players/person_actions.dart';
import '../features/players/player_analysis.dart';
import '../features/players/player_book.dart';
import '../features/players/player_book_pane.dart';
import '../features/players/player_dialogs.dart';
import '../features/players/player_games.dart';
import '../features/players/player_tree_pane.dart';
import '../features/players/players_screen.dart';
import '../storage/chapter_files.dart';
import '../ui/app_action.dart';
import '../ui/pane_tabs.dart';
import '../ui/screen_keys.dart';
import '../workspace/book/book_chip.dart';
import '../workspace/document/session_results.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'player_wiring.dart';
import 'workspace_requests.dart';

/// Players: a page of everyone the user prepares for and the groups they are
/// in, and, for the person opened from it, the board with what they play.
final class PlayersView extends ModeView {
  PlayersView(
    Workspace workspace,
    this.requests,
    this.players, {
    this.onTrainStudy,
    this.onTrainLines,
  }) : super(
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
  final VoidCallback? onTrainStudy;

  /// Trains the lines picked out of the book in use.
  final ValueChanged<LinePick>? onTrainLines;

  late final _person = PersonActions(
    players: players.directory,
    saved: players.saved,
    onStudy: (p) => unawaited(players.openStudy(p)),
    onLink: (p) => unawaited(players.linkStudy(p)),
    onLinkedStudy: (path, chapter) =>
        unawaited(players.openLinkedStudy(path, chapter)),
    onDeleteGames: players.deleteGames,
  );

  @override
  Listenable get changes => Listenable.merge([
    players.directory,
    players.analysis,
    players.hunt,
    players.book,
    workspace.session,
    workspace.analysis,
  ]);
  @override
  bool get gameCounter => false;
  @override
  HandEdits get handEdits => HandEdits.held;

  /// A download or a changed username since the last visit shows in the
  /// counts.
  @override
  void entered() {
    unawaited(players.directory.load());
    unawaited(players.saved.refresh());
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

  /// [line] in the newest of their games that came to it by those moves.
  Future<bool> _openLine(LikelyLine line) async {
    final game = line.game;
    return game != null && await _open(game, null, fen: line.fen);
  }

  /// How to get more games of the player open: from their accounts, or out of
  /// the master games when they have none.
  ({String label, VoidCallback run})? _moreGames(BuildContext context) {
    final player = players.analysis.player;
    if (player == null || players.analysis.busy) return null;
    return player.accounts.isEmpty
        ? (
            label: 'Add master games',
            run: () => unawaited(_masterGames(context)),
          )
        : (
            label: 'Get games',
            run: () => unawaited(_getGames(context, player)),
          );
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
  Widget list() => AnalysisPanel(
    players: players.directory,
    analysis: players.analysis,
    hunt: players.hunt,
    person: _person,
    onOpen: (i, at) => unawaited(_open(i, at)),
    onStep: players.choose,
    onImport: () => unawaited(players.importPgn()),
    onMasterGames: (context) => unawaited(_masterGames(context)),
    onDownload: (range) => unawaited(players.download(range)),
    onBack: players.showDirectory,
  );
  @override
  Widget? tab(BuildContext context, WorkspaceTab tab) => switch (tab) {
    WorkspaceTab.player => PlayerTreePane(
      book: players.book,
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
      session: workspace.session,
      bookChip: BookChip(books: workspace.books, onEdit: requests.editBooks),
      onOpen: (line) => unawaited(_openLine(line)),
      onBook: (place) =>
          unawaited(requests.readInRepertoires(place.chapter, place.sans)),
      onAddLine: (line) async {
        if (await _openLine(line)) await players.saveLine();
      },
      onTrain: (pick) => onTrainLines?.call(pick),
      onBooks: requests.editBooks,
      onGames: _moreGames,
    ),
    _ => null,
  };

  @override
  List<AppAction> actions(ModeMenu menu) =>
      onPage ? _listActions(menu) : _openActions(menu);

  /// Asks how far back to go, then downloads the open player's games.
  Future<void> _getGames(BuildContext context, Player player) async {
    final range = await downloadRange(context, player);
    if (range != null) await players.download(range);
  }

  @override
  bool get onPage => requests.onPageIn(Mode.players);

  @override
  List<TopMenu> get menus => [
    TopMenu.file,
    if (!onPage) ...[TopMenu.board, TopMenu.player],
    if (onPage && players.directory.group != null) TopMenu.group,
    TopMenu.view,
  ];

  /// What is done with the person open, their games and the board.
  List<AppAction> _openActions(ModeMenu menu) {
    final analysis = players.analysis;
    final player = analysis.player;
    final idle = player != null && !analysis.busy;
    return [
      if (player != null && player.accounts.isNotEmpty)
        AppAction(
          'Get games',
          idle && !analysis.deletingPlayer
              ? () => unawaited(_getGames(menu.context, player))
              : null,
          menu: TopMenu.file,
        ),
      AppAction(
        'Add PGN',
        idle ? () => unawaited(players.importPgn()) : null,
        menu: TopMenu.file,
      ),
      AppAction(
        'Add master games',
        idle ? () => unawaited(_masterGames(menu.context)) : null,
        menu: TopMenu.file,
      ),
      AppAction(
        'Analyze with engine',
        analysis.corpus == null || players.hunt.running
            ? null
            : () {
                analysis.configure(list: PlayerList.weaknesses);
                unawaited(players.hunt.start());
              },
        menu: TopMenu.player,
      ),
      AppAction('Train these lines', switch (players.book.pick) {
        final pick? => () => onTrainLines?.call(pick),
        null => null,
      }, menu: TopMenu.player),
      if (player != null) ...[
        AppAction(
          PersonActions.studyLabel(player),
          () => unawaited(players.openStudy(player)),
          menu: TopMenu.player,
        ),
        AppAction(
          'Add line to prep study',
          () => unawaited(players.saveLine()),
          menu: TopMenu.player,
        ),
      ],
      ...documentEntries(menu),
    ];
  }

  /// Adding to whatever is listed, by hand or pasted, what is done with
  /// all of it, and what is done with the group shown.
  List<AppAction> _listActions(ModeMenu menu) {
    final owner = players.directory;
    final blocked = owner.busy || owner.needsRetry;
    final adds = addToList(menu.context, owner, onAdded: players.openAdded);
    return [
      AppAction(adds.label, blocked ? null : adds.run, menu: TopMenu.file),
      if (!owner.showsGroups)
        AppAction(
          'Paste players',
          blocked ? null : () => unawaited(importPlayers(menu.context, owner)),
          menu: TopMenu.file,
        ),
      // Only where there is a rating service to ask.
      if (!owner.showsGroups && owner.lookupRating != null)
        AppAction(
          'Update US Chess ratings',
          owner.lookingUp ? null : () => unawaited(owner.updateRatings()),
          menu: TopMenu.file,
        ),
      AppAction(
        'Refresh',
        owner.busy ? null : () => unawaited(owner.load()),
        menu: TopMenu.file,
      ),
      if (owner.group case final group?) ..._groupActions(menu, group),
    ];
  }

  /// What is done with [group] seldom; its study and adding to it are on
  /// the page.
  List<AppAction> _groupActions(ModeMenu menu, PlayerGroup group) {
    final owner = players.directory;
    AppAction entry(String label, VoidCallback run, {bool saves = false}) =>
        AppAction(label, saves && owner.busy ? null : run, menu: TopMenu.group);
    return [
      entry(
        'Edit group',
        () => unawaited(saveGroupFrom(menu.context, owner, old: group)),
        saves: true,
      ),
      entry(
        'Copy prep sheet',
        () => unawaited(players.exportGroup(group, copy: true)),
      ),
      entry('Export prep sheet', () => unawaited(players.exportGroup(group))),
      if (group.study.isNotEmpty)
        entry(
          'Unlink prep study',
          () => unawaited(owner.unlinkGroupStudy(group)),
          saves: true,
        ),
      entry(
        'Remove group',
        () => unawaited(removeGroupFrom(menu.context, owner, group)),
        saves: true,
      ),
    ];
  }

  /// The page of everyone and their groups, until someone is opened.
  @override
  Widget? screen(Map<ShortcutActivator, VoidCallback> windowKeys) => onPage
      ? ScreenKeys(
          bindings: windowKeys,
          child: Focus(autofocus: true, child: _page()),
        )
      : null;

  Widget _page() => PlayersScreen(
    players: players.directory,
    person: _person,
    lastOpen: players.analysis.player?.id,
    onOpen: players.choose,
    onAdded: players.openAdded,
    onGroupStudy: (g) => unawaited(players.openGroupStudy(g)),
    onTrainGroup: (g) =>
        unawaited(players.trainGroupStudy(g, onOpened: onTrainStudy)),
  );
}
