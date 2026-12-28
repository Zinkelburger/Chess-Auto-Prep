import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_action.dart';
import '../../ui/options_dialog.dart';
import 'chapter_actions.dart';
import 'chapter_outline.dart';
import 'library.dart';
import 'library_actions.dart';
import 'line_actions.dart';

/// What is done to the line the board is in, its chapter and its repertoire,
/// for the Repertoire menu: each row asks which of them is meant. Nothing for
/// a board that is no chapter of a repertoire.
List<AppAction> repertoireMenuActions(
  BuildContext context,
  Library library,
  ChapterOutline outline,
  LineActions lines,
) {
  final folder = outline.repertoire;
  final chapter = lines.session.source;
  if (folder == null || chapter == null) return const [];
  final line = outline.current;
  final ofRepertoire = 'Repertoire: ${folder.name}';
  final ofChapter = 'Chapter: ${chapter.name}';
  final ofLine = switch (line) {
    null => '',
    _ when line.shared => 'Line: ${line.moves}',
    _ => 'Line: ${line.name}',
  };
  AppAction row(String label, List<(VoidCallback, String)> ways) => AppAction(
    label,
    library.busy
        ? null
        : () => unawaited(chooseWhich(context, title: label, ways: ways)),
    menu: TopMenu.repertoire,
  );
  return [
    row('Rename', [
      if (line != null) (() => lines.rename(context, line), ofLine),
      (() => renameChapterFile(context, library, chapter), ofChapter),
      (() => renameRepertoire(context, library, folder), ofRepertoire),
    ]),
    row('Move', [
      if (line != null)
        (() => lines.moveTo(context, lines.dragOf(line)), ofLine),
      (() => moveChapterFile(context, library, chapter), ofChapter),
    ]),
    row('Delete', [
      if (line != null) (() => lines.delete(line), ofLine),
      (() => deleteChapterFile(context, library, chapter), ofChapter),
      (() => deleteRepertoire(context, library, folder), ofRepertoire),
    ]),
  ];
}

/// The earlier versions of the open chapter and the chapters deleted, for the
/// File menu.
List<AppAction> repertoireFileActions(
  BuildContext context,
  Library library,
  ChapterRef? chapter, {
  required ValueChanged<ChapterRef> onRestored,
  required VoidCallback onDeleted,
}) => [
  if (chapter != null && library.backupHistory != null)
    AppAction(
      'Version history',
      library.busy
          ? null
          : () => unawaited(
              showChapterHistory(context, library, chapter, onRestored),
            ),
      menu: TopMenu.file,
    ),
  AppAction('Deleted chapters', onDeleted, menu: TopMenu.file),
];
