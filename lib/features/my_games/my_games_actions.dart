import 'dart:async';

import 'package:flutter/services.dart';

import '../../ui/app_action.dart';
import '../../ui/app_keys.dart';
import '../../workspace/document/document_session.dart';
import 'my_games.dart';

/// What the Board menu offers while a puzzle is on it: none of the file work
/// a game or a chapter takes.
List<AppAction> puzzleBoardActions(DocumentSession session) {
  final open = session.chapter != null;
  return [
    AppAction(
      AppKey.flip.action,
      open ? session.flip : null,
      shortcut: AppKey.flip.label,
      menu: TopMenu.board,
    ),
    AppAction(
      'Copy FEN',
      open
          ? () => unawaited(
              Clipboard.setData(ClipboardData(text: session.cursor.fen.value)),
            )
          : null,
      menu: TopMenu.board,
    ),
  ];
}

/// Getting the user's games, pausing that, and their usernames, in the File
/// menu.
List<AppAction> myGamesActions(
  MyGames games, {
  required VoidCallback onAccounts,
  required VoidCallback onAddPgn,
}) => [
  // The same three states as the button: Pause while it runs, Resume
  // after a pause, else Get games. With no account there is nowhere to get
  // them from.
  if (games.running)
    AppAction('Pause', games.pause, menu: TopMenu.file)
  else if (games.accounts.isNotEmpty)
    AppAction(
      games.queued > 0 ? 'Resume' : 'Get games',
      games.savingAccounts ? null : () => unawaited(games.start()),
      menu: TopMenu.file,
    ),
  AppAction(
    'Add PGN…',
    games.running || games.savingAccounts ? null : onAddPgn,
    menu: TopMenu.file,
  ),
  AppAction(
    games.accounts.isEmpty ? 'Add accounts…' : 'My accounts…',
    games.running ? null : onAccounts,
    menu: TopMenu.file,
  ),
];
