import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/menu_entry.dart';
import '../../ui/name_dialog.dart';
import 'backup_history_dialog.dart';
import 'chapter_order_drag.dart';
import 'library.dart';
import 'library_messages.dart';
import 'library_state.dart';

/// What can be done to [chapter], the same in the list of repertoires and in
/// the outline; off while a catalog change is in flight. An earlier version
/// restored is a repertoire of its own, which goes to [onRestored].
///
/// [folder] is the repertoire it is in, for its place among the chapters.
///
/// [context] outlives the dialogs these open, so it is a row's own or its
/// panel's.
List<Widget> chapterActions(
  BuildContext context,
  Library library,
  ChapterRef chapter, {
  required RepertoireFolder? folder,
  required ValueChanged<ChapterRef> onRestored,
}) => [
  rowAction(
    'Rename',
    () => renameChapterFile(context, library, chapter),
    busy: library.busy,
    icon: AppIcons.edit,
  ),
  ...chapterOrderActions(context, library, folder, chapter),
  rowAction(
    'Move to',
    () => moveChapterFile(context, library, chapter),
    busy: library.busy,
  ),
  ?chapterHistory(context, library, chapter, onRestored: onRestored),
  rowAction(
    'Delete',
    () => deleteChapterFile(context, library, chapter),
    busy: library.busy,
    icon: AppIcons.delete,
  ),
];

/// The way to the earlier versions of [chapter]'s file; null where none are
/// kept.
Widget? chapterHistory(
  BuildContext context,
  Library library,
  ChapterRef chapter, {
  required ValueChanged<ChapterRef> onRestored,
}) => library.backupHistory == null
    ? null
    : rowAction(
        'Version history',
        () => showChapterHistory(context, library, chapter, onRestored),
        busy: library.busy,
        icon: AppIcons.history,
      );

Future<void> renameChapterFile(
  BuildContext context,
  Library library,
  ChapterRef chapter,
) async {
  final name = await showNameDialog(
    context,
    title: 'Rename chapter',
    label: 'Chapter name',
    confirm: 'Rename',
    initial: chapter.name,
  );
  if (name == null || name == chapter.name || !context.mounted) return;
  await nameChapter(context, library, chapter, name);
}

/// Calls [chapter] [name], which was typed for it.
Future<void> nameChapter(
  BuildContext context,
  Library library,
  ChapterRef chapter,
  String name,
) => announce(
  context,
  library.renameChapter(chapter, name),
  thing: 'chapter',
  name: name,
  failed: 'Could not rename the chapter.',
  reload: library.reloadOpenChapter,
);

/// The repertoires this chapter is not already in, picked from a searchable
/// list rather than a menu of every one of them.
Future<void> moveChapterFile(
  BuildContext context,
  Library library,
  ChapterRef chapter,
) async {
  final to = await showChoiceDialog<RepertoireFolder>(
    context,
    title: 'Move "${chapter.name}" to',
    options: [
      for (final folder in library.repertoires)
        if (folder.name != chapter.repertoire) folder,
    ],
    label: (folder) => folder.name,
    hint: 'Search repertoires',
    empty: 'There is no other repertoire to move it to.',
  );
  if (to == null || !context.mounted) return;
  await announce(
    context,
    library.moveChapter(chapter, to),
    thing: 'chapter',
    name: chapter.name,
    failed: 'Could not move the chapter.',
    reload: library.reloadOpenChapter,
  );
}

Future<void> deleteChapterFile(
  BuildContext context,
  Library library,
  ChapterRef chapter,
) async {
  final yes = await confirmAction(
    context,
    title: 'Delete chapter “${chapter.name}”?',
    message: library.sharesFile(chapter)
        ? 'Its games, including edits you have just made, will be taken '
              'out of the course file they share.'
        : 'The chapter, including edits you have just made, can be '
              'restored from Deleted chapters.',
    confirm: 'Delete',
  );
  if (!yes || !context.mounted) return;
  await announce(
    context,
    library.deleteChapter(chapter),
    thing: 'chapter',
    name: chapter.name,
    failed: 'Could not delete the chapter.',
    reload: library.reloadOpenChapter,
  );
}

Future<void> showChapterHistory(
  BuildContext context,
  Library library,
  ChapterRef chapter,
  ValueChanged<ChapterRef> onRestored,
) async {
  final history = library.backupHistory;
  if (history == null) return;
  final text = await showBackupHistory(context, history, chapter);
  if (text == null || !context.mounted) return;
  final result = await announce(
    context,
    library.importText(text, name: '${chapter.name} (restored)'),
    thing: 'repertoire',
    name: chapter.name,
    failed: 'The archived version could not be restored.',
  );
  if (context.mounted && result is LibraryAdded) onRestored(result.first);
}
