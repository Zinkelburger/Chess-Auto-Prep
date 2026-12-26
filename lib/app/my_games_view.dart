import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/widgets.dart';

import '../chess/book/book_check.dart' show BookPlace;
import '../chess/fen.dart';
import '../chess/tactics/puzzle.dart';
import '../chess/tactics/source_game.dart' show studyDraft;
import '../features/my_games/book_pane.dart';
import '../features/my_games/game_book.dart';
import '../features/my_games/games_list.dart';
import '../features/my_games/my_games_actions.dart';
import '../features/my_games/my_games_panel.dart';
import '../features/my_games/my_games_part.dart';
import '../features/my_games/puzzle_list.dart';
import '../features/my_games/puzzle_pane.dart';
import '../features/my_games/puzzle_trainer.dart';
import '../features/my_games/source_game_pane.dart';
import '../ui/app_action.dart';
import '../workspace/book/book_chip.dart';
import '../workspace/book/repertoire_shelf.dart' show BookFileRef;
import '../workspace/document/session_results.dart';
import '../workspace/reading/move_tree_view.dart';
import '../workspace/workspace.dart';
import '../workspace/workspace_tabs.dart';
import 'mode.dart';
import 'mode_view.dart';
import 'workspace_requests.dart';

/// My games: the user's games read against their repertoires, the places
/// they leave the book, and the puzzles made of their mistakes, under one
/// switch in the column ([MyGamesPart]).
///
/// ↑ and ↓ walk its own lists, not the file's order, so the board has no
/// game counter. While the puzzles have the board the card is theirs: it is
/// for solving, so the engine starts off, the moves are not headed — the
/// puzzle says whose game it was — and nothing done on the board writes in
/// the set.
final class MyGamesView extends ModeView {
  MyGamesView(Workspace workspace, this._requests, this._training)
    : super(workspace, myGamesTabs());

  final WorkspaceRequests _requests;
  final TrainingModes _training;

  /// Whether the puzzles were up when last looked, null before the mode was
  /// first seen.
  bool? _puzzling;

  GameBook get _book => _training.book;
  PuzzleTrainer get _puzzles => _training.puzzles;
  MyGamesRequests get _parts => _requests.myGames;

  /// Whether the board has the puzzle set on it, whose games hold the
  /// answers.
  bool get _setUp => _parts.isSet(workspace.session.source);

  @override
  bool get header => !_setUp;

  @override
  bool get gameCounter => false;

  /// The set is changed by solving, rating and the list, never by a move.
  @override
  HandEdits get handEdits => _setUp ? HandEdits.none : HandEdits.written;

  @override
  Listenable get changes => Listenable.merge([
    workspace.session,
    workspace.saver,
    workspace.analysis,
    _requests,
    _puzzles,
    _training.tactics,
    _training.myGames,
    _book,
  ]);

  @override
  void entered() {
    workspace.session.addListener(_hold);
    _requests.addListener(_turned);
    _hold();
    _turned();
  }

  @override
  void left() {
    workspace.session.removeListener(_hold);
    _requests.removeListener(_turned);
  }

  void _hold() => workspace.session.handEdits = handEdits;

  /// The card follows the switch: the puzzle for the puzzles, with the
  /// engine off, the game for the games. The window opens on the tabs it was
  /// left with.
  void _turned() {
    final puzzling = _parts.puzzling;
    if (_requests.mode != Mode.myGames || puzzling == _puzzling) return;
    final opening = _puzzling == null;
    _puzzling = puzzling;
    if (puzzling) {
      if (workspace.analysis.enabled) unawaited(workspace.analysis.disable());
      if (!opening || !layout.isOpen(WorkspaceTab.puzzle)) {
        show(WorkspaceTab.puzzle);
      }
    } else if (!opening && tabs.selected == WorkspaceTab.puzzle) {
      show(WorkspaceTab.moves);
    }
  }

  /// Esc ends the sitting and leaves the puzzle.
  @override
  bool leave() {
    if (!_parts.puzzling || _puzzles.run == null) return false;
    _puzzles.end();
    return true;
  }

  /// ↑ and ↓ are the sitting's while a puzzle is up, and otherwise walk the
  /// games the search finds.
  @override
  bool walk(int by) {
    if (_parts.puzzling) return _puzzles.up == null;
    final session = workspace.session;
    final next = _book.step(session.source, session.game, by);
    if (next != null) _open(next);
    return true;
  }

  /// The puzzles up with their tab, going on with the sitting that waits.
  void _toPuzzles() {
    _parts.turnTo(MyGamesPart.puzzles);
    show(WorkspaceTab.puzzle);
  }

  /// Starts a sitting, from [first] when the list asked for one, or goes on
  /// with the one under way.
  void _play({Puzzle? first}) {
    _toPuzzles();
    if (first != null) return unawaited(_puzzles.show(first));
    if (_puzzles.up != null) return;
    unawaited(
      _puzzles.run != null ? _puzzles.continueSession() : _puzzles.start(),
    );
  }

  /// A sitting of just the puzzles of the game [gameId].
  void _playGame(String gameId) {
    // Started first, so a sitting that waits is set aside, not gone on with.
    unawaited(_puzzles.startGame(gameId));
    _toPuzzles();
  }

  /// The solved puzzle's answer with the engine on.
  void _analyze() {
    _puzzles.inspectAlternative();
    show(WorkspaceTab.moves);
    unawaited(workspace.analysis.enable());
  }

  /// [puzzle]'s game among the user's, [ply] moves in or at the puzzle, with
  /// the engine on. A game no longer saved comes up from what the puzzle
  /// kept of it, and a puzzle that came from none on its own, both on an
  /// analysis board.
  Future<void> _openSource(Puzzle puzzle, {int? ply}) async {
    final asked = _requests.navigation;
    final choice = _requests.modeChoice;
    bool overtaken() => asked.overtaken || choice.overtaken;
    final sources = _training.sources;
    final place = await sources.placeOf(puzzle);
    if (overtaken()) return;
    final side = puzzle.toMove;
    final RequestResult opened;
    if (place != null) {
      opened = await _parts.openGame(
        place.file,
        game: place.game,
        ply: ply ?? place.ply,
        side: side,
      );
    } else {
      final game = await sources.gameOf(puzzle);
      if (overtaken()) return;
      final (Fen root, List<String> sans, int at) = game == null
          ? (puzzle.fen, puzzle.answer, 0)
          : (game.root, game.sans, game.mistake ?? 0);
      opened = await _requests.analysis.openLine(
        root: root,
        sans: sans,
        ply: ply ?? at,
        side: side,
      );
    }
    if (opened is! RequestDone) return;
    show(WorkspaceTab.moves);
    unawaited(workspace.analysis.enable());
  }

  /// The game on the board, seen from the user's side, at its moment.
  void _open(CheckedGame checked) =>
      _openAt(checked, ply: checked.moment, side: checked.game.side);

  void _openAt(CheckedGame checked, {required int ply, required Side side}) =>
      unawaited(
        _requests.openGame(
          checked.file,
          game: checked.game.index,
          ply: ply,
          side: side,
        ),
      );

  /// The file of the book at [place], in Repertoires.
  void _readBook(BookPlace place) =>
      unawaited(_requests.readInRepertoires(place.file.ref, place.sans));

  /// [puzzle]'s game, or the puzzle alone, as a chapter of a study the
  /// user picks.
  Future<void> _addGameToStudy(Puzzle puzzle) async {
    final game = await _training.sources.gameOf(puzzle);
    await _requests.studies.add([studyDraft(puzzle, game)]);
  }

  int _puzzlesOf(CheckedGame checked) =>
      _training.tactics.ofGame(checked.game.id).length;

  @override
  Widget list(Widget toggle) => ListenableBuilder(
    listenable: _requests,
    builder: (context, _) => MyGamesPanel(
      games: _training.myGames,
      set: _training.tactics,
      trainer: _puzzles,
      shown: _parts.part,
      onPart: _parts.turnTo,
      onPlay: _play,
      bookChip: BookChip(
        books: workspace.books,
        onEdit: _requests.editBooks,
        small: true,
      ),
      trailing: toggle,
      child: _parts.part == MyGamesPart.puzzles ? _puzzleList() : _gamesList(),
    ),
  );

  Widget _puzzleList() => PuzzleList(
    set: _training.tactics,
    trainer: _puzzles,
    myGames: _training.myGames,
    sources: _training.sources,
    onPlay: (puzzle) => _play(first: puzzle),
    onOpenGame: (puzzle) => unawaited(_openSource(puzzle)),
    onAddToStudy: (puzzle) => unawaited(_addGameToStudy(puzzle)),
  );

  Widget _gamesList() => GamesList(
    book: _book,
    session: workspace.session,
    byOpening: _parts.part == MyGamesPart.openings,
    games: _training.myGames,
    onOpen: _open,
    puzzlesOf: _puzzlesOf,
    onPuzzles: (checked) => _playGame(checked.game.id),
  );

  @override
  Widget? tab(BuildContext context, WorkspaceTab tab) => switch (tab) {
    WorkspaceTab.puzzle => ListenableBuilder(
      listenable: _training.tactics,
      builder: (context, _) => PuzzlePane(
        trainer: _puzzles,
        onAnalyze: _analyze,
        available: _training.tactics.toPlay.length,
      ),
    ),
    // The set's own moves are the answers: its game stands in for them.
    WorkspaceTab.moves when _setUp => SourceGamePane(
      sources: _training.sources,
      trainer: _puzzles,
      onOpen: (puzzle, {ply}) => unawaited(_openSource(puzzle, ply: ply)),
      answer: MoveTreeView(session: workspace.session),
    ),
    WorkspaceTab.book when _setUp => _notHere('compare it with your book'),
    WorkspaceTab.book => BookPane(
      book: _book,
      session: workspace.session,
      onReadBook: _readBook,
    ),
    WorkspaceTab.review when _setUp => _notHere('review it'),
    _ => null,
  };

  Widget _notHere(String doing) => PuzzleHasNo(
    trainer: _puzzles,
    doing: doing,
    onOpen: (puzzle) => unawaited(_openSource(puzzle)),
  );

  /// Puzzles only once there are some.
  @override
  List<TopMenu> get menus => [
    TopMenu.file,
    TopMenu.board,
    if (_hasPuzzles) TopMenu.puzzles,
    TopMenu.view,
  ];

  bool get _hasPuzzles =>
      _puzzles.run != null ||
      _puzzles.up != null ||
      _training.tactics.puzzles.isNotEmpty;

  /// Solving has its buttons beside the board, with their keys.
  @override
  List<AppAction> actions(ModeMenu menu) {
    final ready = _training.tactics.toPlay.length;
    final up = _puzzles.up;
    return [
      ...myGamesActions(
        _training.myGames,
        onAccounts: menu.dialogs.accounts,
        onAddPgn: menu.dialogs.addPgn,
      ),
      if (_hasPuzzles && up == null)
        AppAction(
          playLabel(_puzzles, ready: ready),
          ready == 0 && _puzzles.run == null ? null : _play,
          menu: TopMenu.puzzles,
        ),
      if (up != null) ..._puzzleGame(up.puzzle, open: up.finished),
      if (!_setUp) ?_gamePuzzles(),
      if (_setUp)
        ...puzzleBoardActions(workspace.session)
      else
        ...documentEntries(menu, board: false),
    ];
  }

  /// What is done with the game the puzzle up came from. It holds the
  /// answer, so it does not [open] before that shows.
  List<AppAction> _puzzleGame(Puzzle puzzle, {required bool open}) => [
    AppAction(
      openGameLabel(puzzle),
      open ? () => unawaited(_openSource(puzzle)) : null,
      menu: TopMenu.puzzles,
    ),
    AppAction(
      'Add game to study…',
      () => unawaited(_addGameToStudy(puzzle)),
      menu: TopMenu.puzzles,
    ),
  ];

  /// The puzzles of the game on the board, when it has any.
  AppAction? _gamePuzzles() {
    final session = workspace.session;
    final checked = _book.find(session.source, session.game);
    if (checked == null || _puzzlesOf(checked) == 0) return null;
    return AppAction(
      'Play the puzzles of this game',
      () => _playGame(checked.game.id),
      menu: TopMenu.puzzles,
    );
  }
}
