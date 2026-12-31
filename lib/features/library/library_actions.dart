import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/name_dialog.dart';
import '../../ui/side_choice.dart';
import '../../ui/theme.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_outline.dart';
import 'library.dart';
import 'library_messages.dart';
import 'library_state.dart';
import 'new_chapter_dialog.dart';

/// The two ways to make something in Repertoires, which the list's buttons and
/// the File menu both run.
///
/// Both things a repertoire needs are asked at once, its name and its side,
/// and it opens.
Future<void> newRepertoire(
  BuildContext context,
  Library library,
  ValueChanged<ChapterRef> onOpen,
) async {
  Side? side;
  final name = await showNameDialog(
    context,
    title: 'Create repertoire',
    label: 'Repertoire name',
    confirm: 'Create',
    extra: (context, changed) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Which side is it for?',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: Space.s),
        SideChoice(
          value: side,
          onChanged: (chosen) {
            side = chosen;
            changed();
          },
        ),
      ],
    ),
    extraProblem: () => side == null ? 'Pick White or Black' : null,
  );
  if (name == null || !context.mounted) return;
  final result = await announce(
    context,
    library.createRepertoire(name, side),
    thing: 'repertoire',
    name: name,
    failed: 'Could not create the repertoire.',
  );
  if (!context.mounted || result is! LibraryAdded) return;
  onOpen(result.first);
}

/// A chapter in the open repertoire, starting from the moves on the board
/// when they are asked for. It opens at once, so the next move played goes
/// into it rather than into the chapter the user just left.
Future<void> newChapter(
  BuildContext context,
  Library library,
  ChapterOutline outline,
  DocumentSession session,
  ValueChanged<ChapterRef> onOpen,
) async {
  final into = outline.repertoire;
  final chapter = session.chapter;
  if (into == null) return;
  final wanted = await showNewChapterDialog(
    context,
    fromBoard: chapter == null
        ? null
        : rootMovesFromBoard(chapter, session.cursor.value),
  );
  if (wanted == null || !context.mounted) return;
  final result = await announce(
    context,
    library.createChapter(into, wanted.name, rootMoves: wanted.rootMoves),
    thing: 'chapter',
    name: wanted.name,
    failed: 'Could not create the chapter.',
  );
  if (!context.mounted || result is! LibraryAdded) return;
  onOpen(result.first);
}

Future<void> renameRepertoire(
  BuildContext context,
  Library library,
  RepertoireFolder folder,
) async {
  final name = await showNameDialog(
    context,
    title: 'Rename repertoire',
    label: 'Repertoire name',
    confirm: 'Rename',
    initial: folder.name,
  );
  if (name == null || name == folder.name || !context.mounted) return;
  await nameRepertoire(context, library, folder, name);
}

/// Calls [folder] [name], which was typed for it.
Future<void> nameRepertoire(
  BuildContext context,
  Library library,
  RepertoireFolder folder,
  String name,
) => announce(
  context,
  library.renameRepertoire(folder, name),
  thing: 'repertoire',
  name: name,
  failed: 'Could not rename the repertoire.',
);

Future<void> deleteRepertoire(
  BuildContext context,
  Library library,
  RepertoireFolder folder,
) async {
  final yes = await confirmAction(
    context,
    title: 'Delete repertoire “${folder.name}”?',
    message: 'Its chapters can be restored from Deleted chapters.',
    confirm: 'Delete',
  );
  if (!yes || !context.mounted) return;
  await announce(
    context,
    library.deleteRepertoire(folder),
    thing: 'repertoire',
    name: folder.name,
    failed: 'Could not delete the repertoire.',
  );
}
