import 'dart:async';

import 'package:flutter/services.dart';

import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../workspace/analysis/engine_analysis.dart';
import '../../workspace/document/document_session.dart';
import 'my_games.dart';
import 'puzzle_trainer.dart';

/// What the Actions menu offers for the board while a puzzle is on it: none
/// of the file work a game or a chapter takes. The engine cannot be turned
/// on while an answer is hidden.
List<AppAction> puzzleBoardActions({
  required DocumentSession session,
  required EngineAnalysis analysis,
}) {
  final open = session.chapter != null;
  final hidden = session.shownTo != null;
  return [
    AppAction(
      'Flip board',
      open ? session.flip : null,
      shortcut: AppKey.flip.label,
      group: 'Board',
    ),
    AppAction(
      analysis.enabled ? 'Engine off' : 'Engine on',
      analysis.enabled || !hidden
          ? () => unawaited(analysis.turn(!analysis.enabled))
          : null,
      group: 'Board',
    ),
    AppAction(
      'Copy FEN',
      open
          ? () => unawaited(
              Clipboard.setData(ClipboardData(text: session.cursor.fen.value)),
            )
          : null,
      icon: AppIcons.copy,
      group: 'Board',
    ),
  ];
}

/// Getting the user's games, pausing that, and their usernames: the same
/// entries wherever the games are shown.
List<AppAction> myGamesActions(
  MyGames games, {
  required VoidCallback onAccounts,
  required VoidCallback onAddPgn,
}) => [
  // The same three states as the button: Pause while it runs, Resume
  // after a pause, else Get games.
  if (games.running)
    AppAction('Pause', games.pause, icon: AppIcons.pause, group: 'My games')
  else
    AppAction(
      games.queued > 0 ? 'Resume' : 'Get games',
      games.accounts.isEmpty || games.savingAccounts
          ? null
          : () => unawaited(games.start()),
      icon: games.queued > 0 ? AppIcons.run : AppIcons.download,
      group: 'My games',
    ),
  AppAction(
    'Add PGN…',
    games.running || games.savingAccounts ? null : onAddPgn,
    group: 'My games',
  ),
  AppAction(
    games.accounts.isEmpty ? 'Add accounts…' : 'My accounts…',
    games.running ? null : onAccounts,
    group: 'My games',
  ),
];

/// What can be done to the puzzle on the board, while one is.
List<AppAction> puzzleActions(
  PuzzleTrainer trainer, {
  required VoidCallback onResume,
}) {
  final up = trainer.up;
  if (up == null) {
    return trainer.run == null
        ? const []
        : [
            AppAction('Resume puzzles', onResume, group: 'Puzzles'),
            AppAction('End session', trainer.end, group: 'Puzzles'),
          ];
  }
  return [
    AppAction(
      'Show solution',
      up.finished ? null : trainer.showSolution,
      shortcut: AppKey.play.label,
      group: 'Puzzles',
    ),
    AppAction(
      up.finished || up.decided != null ? 'Next puzzle' : 'Skip puzzle',
      () => unawaited(trainer.next()),
      shortcut: AppKey.nextGame.label,
      group: 'Puzzles',
    ),
    AppAction(
      'Previous puzzle',
      trainer.hasPrevious ? () => unawaited(trainer.previous()) : null,
      shortcut: AppKey.previousGame.label,
      group: 'Puzzles',
    ),
    AppAction(
      'End session',
      trainer.end,
      shortcut: AppKey.leave.label,
      group: 'Puzzles',
    ),
  ];
}
