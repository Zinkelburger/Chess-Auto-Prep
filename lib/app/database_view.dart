import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../chess/fen.dart';
import '../chess/game_filter.dart';
import '../chess/pgn/analysis_board.dart';
import '../chess/pgn/game_tree.dart';
import '../chess/pgn/tree_edit.dart' show nullMoveSan;
import '../features/databases/database_library.dart';
import '../features/databases/databases_screen.dart';
import '../features/databases/position_board.dart';
import '../features/databases/storage_list.dart';
import '../features/databases/twic_download_dialog.dart';
import '../storage/master_corpus.dart';
import '../ui/app_action.dart';
import '../ui/app_keys.dart';
import '../ui/screen_keys.dart';
import '../workspace/board/board_editor.dart';
import '../workspace/latest.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'workspace_requests.dart';

final class DatabasesView extends ModeView {
  DatabasesView(Workspace workspace, this.library, this.requests)
    : super(workspace, readingTabs());

  final DatabaseLibrary library;
  final WorkspaceRequests requests;

  /// The position searched for, and the game looked at, for the life of the
  /// window: coming back to the page finds both.
  late final board = PositionBoard(library);
  final _opens = Latest();

  @override
  void left() => _opens.cancel();

  @override
  Listenable get changes => Listenable.merge([library, board]);

  @override
  void entered() => _read();

  void _read() {
    unawaited(library.refresh());
    unawaited(library.measure());
  }

  @override
  Widget list() => const SizedBox.shrink();

  @override
  bool get onPage => true;

  /// With no games the page has no board.
  @override
  List<TopMenu> get menus => [
    TopMenu.file,
    if (!library.vacant) TopMenu.board,
    TopMenu.view,
  ];

  /// What fills the database and keeps it, which the page itself offers only
  /// while it is empty, and what its board does.
  @override
  List<AppAction> actions(ModeMenu menu) => [
    if (library.offersDownload)
      AppAction(
        'Download TWIC…',
        library.canDownload
            ? () => unawaited(showTwicDownload(menu.context, library))
            : null,
        menu: TopMenu.file,
      ),
    AppAction(
      'Import PGN…',
      library.canImport ? () => unawaited(library.importFile()) : null,
      menu: TopMenu.file,
    ),
    if (board.game case final game?)
      AppAction(
        'Open in PGN Viewer',
        library.opening == null ? () => unawaited(_open(game)) : null,
        menu: TopMenu.file,
      ),
    if (library.places != null)
      AppAction(
        'Storage…',
        () => unawaited(showStorage(menu.context, library)),
        menu: TopMenu.file,
      ),
    AppAction('Refresh', _read, menu: TopMenu.file),
    if (!library.vacant) ..._boardActions(menu),
  ];

  List<AppAction> _boardActions(ModeMenu menu) => [
    AppAction(
      AppKey.flip.action,
      board.flip,
      shortcut: AppKey.flip.label,
      menu: TopMenu.board,
    ),
    AppAction(
      'Edit position…',
      () => unawaited(_edit(menu.context)),
      menu: TopMenu.board,
    ),
    AppAction(
      AppKey.paste.action,
      () => unawaited(_paste()),
      shortcut: AppKey.paste.label,
      menu: TopMenu.board,
    ),
    if (_takeBoard case final take?)
      AppAction('Position from the open board', take, menu: TopMenu.board),
  ];

  /// The board's keys and the list's: ← and → walk what is on the board, ↑
  /// and ↓ the games, as in the PGN Viewer. A click that takes the caret out
  /// of a rule's box leaves the page with the keys, which is what the scope
  /// is for.
  @override
  Widget screen(Map<ShortcutActivator, VoidCallback> windowKeys) => Builder(
    builder: (context) => ScreenKeys(
      bindings: {
        ...windowKeys,
        ...AppKey.back.bind(board.back),
        ...AppKey.forward.bind(board.forward),
        ...AppKey.start.bind(board.toStart),
        ...AppKey.end.bind(board.toEnd),
        ...AppKey.nextGame.bind(() => unawaited(board.walk(1))),
        ...AppKey.previousGame.bind(() => unawaited(board.walk(-1))),
        ...AppKey.flip.bind(board.flip),
        ...AppKey.leave.bind(board.close),
        ...AppKey.paste.bind(() => unawaited(_paste())),
      },
      child: FocusScope(
        child: Focus(
          autofocus: true,
          child: ListenableBuilder(
            listenable: workspace.session,
            builder: (context, _) => DatabasesScreen(
              library: library,
              board: board,
              book: workspace.tree.moves,
              openings: workspace.openings,
              onOpen: (game) => unawaited(_open(game)),
            ),
          ),
        ),
      ),
    ),
  );

  /// Searches for the position on the workspace's board with [rules] in
  /// place of the ones there were: how the explorer hands a position over.
  void searchBoard(GameFilter rules) {
    board.search(_openLine(), rules, side: workspace.session.orientation);
  }

  /// The position the workspace's board is on, wherever the user came from;
  /// null when nothing is open there.
  VoidCallback? get _takeBoard => workspace.session.chapter == null
      ? null
      : () => board.put(_openLine(), side: workspace.session.orientation);

  /// The moves that led to the workspace's board. A line through a ply where
  /// nobody moved starts after it: no game plays one.
  BoardLine _openLine() {
    final session = workspace.session;
    final tree = session.tree;
    final moves = tree?.lineTo(session.cursor.value) ?? const <MoveNode>[];
    final skipped = moves.lastIndexWhere((move) => move.san == nullMoveSan);
    return skipped < 0
        ? BoardLine(tree?.rootFen ?? session.cursor.fen, moves)
        : BoardLine(moves[skipped].fen, moves.sublist(skipped + 1));
  }

  Future<void> _edit(BuildContext context) async {
    final fen = await showBoardEditor(
      context,
      initial: board.line.fen,
      orientation: board.orientation,
    );
    if (fen != null) board.put(BoardLine(fen));
  }

  /// The clipboard's FEN, or its game's main line: bare moves at their end,
  /// a whole game at its start to be walked.
  Future<void> _paste() async {
    // With no games there is no board to put it on.
    if (library.vacant) return;
    final text = await requests.input.clipboard() ?? '';
    if (requests.mode != Mode.databases) return;
    switch (pastedBoard(text, side: board.orientation)) {
      case PasteRefused(:final reason):
        library.refuse(reason);
      case PastedBoard(:final chapter):
        final tree = chapter.tree;
        final line = BoardLine(tree.rootFen, tree.mainLine);
        board.put(
          text.trimLeft().startsWith('[') ? line.to(0) : line,
          side: tree.rootFen == Fen.initial
              ? null
              : tree.rootFen.whiteToMove
              ? Side.white
              : Side.black,
        );
    }
  }

  /// [game] in the PGN Viewer, at the move the board has it on and the same
  /// way up.
  Future<void> _open(CorpusGame game) async {
    final ticket = _opens.begin();
    final ply = board.game?.id == game.id ? board.line.at : 0;
    final side = board.orientation;
    final revision = library.revision;
    final kept = await library.keep(game);
    if (kept == null ||
        ticket.overtaken ||
        requests.mode != Mode.databases ||
        library.revision != revision) {
      return;
    }
    final opened = await requests.openFile(kept, game: 0);
    if (opened is! RequestDone) return;
    final session = workspace.session;
    session.cursor.goTo(NodePath.of(List.filled(ply, 0)));
    if (session.orientation != side) session.flip();
  }

  @override
  void dispose() {
    _opens.close();
    board.dispose();
    super.dispose();
  }
}
