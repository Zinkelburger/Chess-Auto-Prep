import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/line_edits.dart';
import '../../storage/chapter_files.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/name_dialog.dart';
import '../../ui/side_choice.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import 'chapter_start.dart';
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

/// A chapter in the repertoire [into], or in its chapter [inside]. It opens at
/// once, so the next move played goes into it rather than into the chapter the
/// user just left.
Future<void> newChapter(
  BuildContext context,
  Library library,
  RepertoireFolder into,
  ValueChanged<ChapterRef> onOpen, {
  ChapterRef? inside,
}) async {
  final wanted = await showNewChapterDialog(
    context,
    title: inside == null ? 'New chapter' : 'New chapter in ${inside.name}',
    starts: _startsFor(library, into, inside),
    inside: inside?.heading.rootMoves,
    side: library.boardIn(into)?.side ?? Side.white,
  );
  if (wanted == null || !context.mounted) return;
  final result = await announce(
    context,
    library.createChapter(
      into,
      wanted.name,
      inside: inside,
      rootMoves: wanted.rootMoves,
    ),
    thing: 'chapter',
    name: wanted.name,
    failed: 'Could not create the chapter.',
  );
  if (!context.mounted || result is! LibraryAdded) return;
  onOpen(result.first);
}

/// Where a new chapter of [into] may start, the likeliest first: the position
/// on the board when that is further on than the chapter [inside] starts and no
/// chapter starts there yet, then where that one does, then the initial
/// position.
List<StartChoice> _startsFor(
  Library library,
  RepertoireFolder into,
  ChapterRef? inside,
) {
  final held = inside?.heading.rootMoves ?? const <String>[];
  final board = library.boardIn(into)?.moves;
  final further =
      board != null &&
      board.length > held.length &&
      // Another chapter has that start already.
      !into.chapters.any(
        (ref) => ref.heading.rootMoves.join(' ') == board.join(' '),
      ) &&
      '${board.join(' ')} '.startsWith(
        held.isEmpty ? '' : '${held.join(' ')} ',
      );
  return _apart([
    if (further) (label: 'Board position', moves: board),
    if (held.isNotEmpty) (label: 'Outer chapter', moves: held),
    if (!further && board != null) (label: 'Board position', moves: board),
    (label: 'Initial position', moves: const []),
  ]);
}

/// [starts] without the ones that come to the moves of one before.
List<StartChoice> _apart(List<StartChoice> starts) {
  final seen = <String>{};
  return [
    for (final start in starts)
      if (seen.add(start.moves.join(' '))) start,
  ];
}

/// Asks where [chapter] of [folder] starts, and starts it there.
Future<void> startChapterElsewhere(
  BuildContext context,
  Library library,
  RepertoireFolder folder,
  ChapterRef chapter,
) async {
  final say = StatusScope.of(context);
  final read = await library.chapterAt(chapter);
  if (!context.mounted) return;
  final moves = read == null ? null : startMoves(read);
  if (read == null || moves == null) {
    say(
      read == null
          ? 'Could not read the chapter.'
          : 'Its lines start from a position that no moves lead to.',
    );
    return;
  }
  final board = library.boardIn(folder)?.moves;
  final chosen = await showStartDialog(
    context,
    moves: moves,
    starts: _apart([
      if (board != null) (label: 'Board position', moves: board),
      (label: 'Initial position', moves: const []),
    ]),
    side: read.side,
    refusal: (moves) => switch (startSet(read, moves)) {
      ChapterEditRefused() => 'No line of this chapter goes there.',
      _ => null,
    },
  );
  if (chosen == null || !context.mounted) return;
  await announce(
    context,
    library.startChapter(chapter, chosen),
    thing: 'chapter',
    name: chapter.name,
    failed: 'Could not change where the chapter starts.',
    reload: library.reloadOpenChapter,
  );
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
