import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../chess/tactics/puzzle.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/status_bar.dart';
import 'puzzle_trainer.dart';
import 'source_games.dart';
import 'tactics_set.dart';

/// What can be done to a puzzle besides playing it, the same from its row in
/// the list and, for the one on the board, from the Puzzle menu.
final class PuzzleActions {
  const PuzzleActions({
    required this.set,
    required this.trainer,
    required this.sources,
    required this.onOpenGame,
    required this.onAddToStudy,
  });

  final TacticsSet set;
  final PuzzleTrainer trainer;

  /// The games the puzzles came from.
  final SourceGames sources;

  /// Opens a puzzle's game at the puzzle, or the puzzle alone when it came
  /// from none.
  final ValueChanged<Puzzle> onOpenGame;

  /// Adds a puzzle's game to a study the user picks.
  final ValueChanged<Puzzle> onAddToStudy;

  /// The menu of [puzzle]'s row.
  List<AppAction> rows(BuildContext context, Puzzle puzzle) => [
    _open(puzzle),
    AppAction(
      'Copy FEN',
      () => unawaited(Clipboard.setData(ClipboardData(text: puzzle.fen.value))),
      icon: AppIcons.copy,
    ),
    ..._game(context, puzzle),
  ];

  /// The Puzzle menu, while one is on the board; its position is copied from
  /// the Board menu.
  List<AppAction> menu(BuildContext context) => switch (trainer.up) {
    final up? => [
      for (final action in [_open(up.puzzle), ..._game(context, up.puzzle)])
        AppAction(action.label, action.run, menu: TopMenu.puzzle),
    ],
    null => const [],
  };

  /// The game would show the answer of the puzzle being solved.
  AppAction _open(Puzzle puzzle) => AppAction(
    openGameLabel(puzzle),
    _solving(puzzle) ? null : () => onOpenGame(puzzle),
  );

  List<AppAction> _game(BuildContext context, Puzzle puzzle) => [
    AppAction(
      'Copy game PGN',
      () => unawaited(_copyGame(puzzle)),
      icon: AppIcons.copy,
    ),
    AppAction(
      'Add game to study',
      () => onAddToStudy(puzzle),
      icon: AppIcons.add,
    ),
    AppAction(
      'Delete puzzle',
      () => unawaited(_delete(context, puzzle)),
      icon: AppIcons.delete,
    ),
  ];

  bool _solving(Puzzle puzzle) {
    final up = trainer.up;
    return up != null && !up.finished && up.puzzle.fen == puzzle.fen;
  }

  /// The game the puzzle came from; the puzzle's own game when it came from
  /// none the app knows.
  Future<void> _copyGame(Puzzle puzzle) async {
    final game = await sources.gameOf(puzzle);
    final text = game?.text ?? set.textOf(puzzle);
    if (text != null) await Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> _delete(BuildContext context, Puzzle puzzle) async {
    final say = StatusScope.of(context);
    final yes = await confirmAction(
      context,
      title: 'Delete this puzzle?',
      message: '${puzzle.label} goes, with its review history.',
      confirm: 'Delete',
    );
    if (!yes) return;
    final problem = await set.delete(puzzle);
    if (problem != null) say('Could not delete the puzzle: $problem');
  }
}

/// What the way from [puzzle] to its game is called; one that came from no
/// game goes on a board of its own.
String openGameLabel(Puzzle puzzle) =>
    puzzle.gameId.isEmpty && puzzle.sourceMoves.isEmpty
    ? 'Open on analysis board'
    : 'Open the game';
