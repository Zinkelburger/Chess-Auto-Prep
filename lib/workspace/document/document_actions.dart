import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/pgn/board_shapes.dart' show shapesIn;
import '../../chess/pgn/chapter.dart';
import '../../ui/app_action.dart';
import '../../ui/app_keys.dart';
import '../../ui/confirm_dialog.dart';
import 'chapter_commands.dart' show removeShapes;
import 'document_session.dart';

/// What can be done to the document on the board, whatever mode opened it:
/// the copy in the File menu, and the Board menu with [board], the mode's
/// ways to put another position up, after the turning of it.
///
/// Saving, undoing and the engine have their controls beside the moves and
/// the board. Undo and Redo are here too, for the strip that has them is not
/// always out, and Edit only where the card has no `Read | Edit` ([editSwitch]).
List<AppAction> documentActions({
  required DocumentSession session,
  required ValueNotifier<bool> editing,
  required bool editSwitch,
  VoidCallback? onSaveCopy,
  List<AppAction> board = const [],
}) {
  final open = session.chapter != null;
  VoidCallback? whenOpen(VoidCallback run) => open ? run : null;
  return [
    if (onSaveCopy != null && session.source != null)
      AppAction('Save a copy', onSaveCopy, menu: TopMenu.file),
    AppAction(
      AppKey.flip.action,
      open && !session.cursorStays ? session.flip : null,
      shortcut: AppKey.flip.label,
      menu: TopMenu.board,
    ),
    ...board,
    AppAction(
      'Copy FEN',
      whenOpen(() => _copy(session.cursor.fen.value)),
      menu: TopMenu.board,
    ),
    AppAction(
      'Copy game PGN',
      whenOpen(() => _copy(gameText(session))),
      menu: TopMenu.board,
    ),
    if (shapesIn(session.cursor.currentMove?.comment).isNotEmpty &&
        session.takesHandEdits)
      AppAction(
        'Remove arrows',
        () => removeShapes(session, session.cursor.value),
        menu: TopMenu.board,
      ),
    if (!editing.value && !editSwitch && session.takesHandEdits)
      AppAction(
        'Edit moves',
        whenOpen(() => editing.value = true),
        menu: TopMenu.board,
      ),
    if (session.canUndo)
      AppAction(
        AppKey.undo.action,
        () => unawaited(session.undo()),
        shortcut: AppKey.undo.label,
        menu: TopMenu.board,
      ),
    if (session.canRedo)
      AppAction(
        AppKey.redo.action,
        () => unawaited(session.redo()),
        shortcut: AppKey.redo.label,
        menu: TopMenu.board,
      ),
  ];
}

Future<void> confirmDiscardHeld(
  BuildContext context,
  DocumentSession Function() currentSession,
) async {
  final session = currentSession();
  final chapter = session.chapter;
  if (!session.hasHeldEdits) return;
  final yes = await confirmAction(
    context,
    title: switch (session.source?.fileName) {
      final name? => 'Discard unsaved changes to “$name”?',
      null => 'Discard unsaved changes?',
    },
    message: 'The file goes back to its last save. This cannot be undone.',
    confirm: 'Discard changes',
  );
  if (yes &&
      context.mounted &&
      identical(currentSession(), session) &&
      identical(session.chapter, chapter)) {
    session.discardHeld();
  }
}

/// The text of the game on the board: the one game of a viewed file, or
/// the whole file when a chapter's games are merged.
String gameText(DocumentSession session) {
  final chapter = session.chapter;
  if (chapter == null) return '';
  final index = chapter.game;
  if (index != null && index < chapter.lines.length) {
    return chapter.lines[index].text;
  }
  return writeChapter(chapter);
}

void _copy(String text) =>
    unawaited(Clipboard.setData(ClipboardData(text: text)));
