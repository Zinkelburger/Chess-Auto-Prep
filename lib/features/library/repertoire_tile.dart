import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_dialog.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/list_row.dart';
import '../../ui/name_dialog.dart';
import '../../ui/row_actions.dart';
import '../../ui/theme.dart';
import 'library.dart';
import 'library_messages.dart';
import 'library_state.dart';

/// One repertoire in the list, and its chapters when it is open.
class RepertoireTile extends StatelessWidget {
  const RepertoireTile({
    super.key,
    required this.library,
    required this.folder,
    required this.expanded,
    required this.onToggle,
    required this.selected,
    required this.onOpen,
    required this.onMade,
    this.due = 0,
    this.dueInChapter,
    this.onTrain,
  });

  final Library library;
  final RepertoireFolder folder;
  final bool expanded;
  final VoidCallback onToggle;
  final ChapterRef? selected;
  final ValueChanged<ChapterRef> onOpen;

  /// Opens a chapter just made.
  final ValueChanged<ChapterRef> onMade;

  /// How many of its lines are due.
  final int due;

  /// How many of one of its chapters are; null while that is not known.
  final int? Function(ChapterRef chapter)? dueInChapter;

  /// Trains the repertoire whole; null where nothing is trained.
  final VoidCallback? onTrain;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RepertoireRow(
          library: library,
          folder: folder,
          expanded: expanded,
          holdsOpen: folder.chapters.contains(selected),
          onToggle: onToggle,
          onMade: onMade,
          due: due,
          onTrain: onTrain,
        ),
        if (expanded)
          for (final chapter in folder.chapters)
            _ChapterRow(
              library: library,
              chapter: chapter,
              open: chapter == selected,
              due: dueInChapter?.call(chapter) ?? 0,
              onOpen: () => onOpen(chapter),
            ),
      ],
    );
  }
}

class _RepertoireRow extends StatelessWidget {
  const _RepertoireRow({
    required this.library,
    required this.folder,
    required this.expanded,
    required this.holdsOpen,
    required this.onToggle,
    required this.onMade,
    required this.due,
    required this.onTrain,
  });

  final Library library;
  final RepertoireFolder folder;
  final bool expanded;

  /// The chapter the workspace has open is one of its chapters.
  final bool holdsOpen;
  final VoidCallback onToggle;

  final ValueChanged<ChapterRef> onMade;
  final int due;
  final VoidCallback? onTrain;

  /// What is due first, for that is what is chosen by.
  String get _subtitle {
    final chapters = folder.chapters.length;
    return [
      if (due > 0) '$due due',
      chapters == 1 ? '1 chapter' : '$chapters chapters',
    ].join(' · ');
  }

  Future<void> _rename(BuildContext context) async {
    final name = await showNameDialog(
      context,
      title: 'Rename repertoire',
      label: 'Repertoire name',
      confirm: 'Rename',
      initial: folder.name,
    );
    if (name == null || name == folder.name || !context.mounted) return;
    await announce(
      context,
      library.renameRepertoire(folder, name),
      thing: 'repertoire',
      name: name,
      failed: 'Could not rename the repertoire.',
    );
  }

  Future<void> _newChapter(BuildContext context) async {
    final name = await showNameDialog(
      context,
      title: 'New chapter',
      label: 'Chapter name',
      confirm: 'Create',
    );
    if (name == null || !context.mounted) return;
    final result = await announce(
      context,
      library.createChapter(folder, name),
      thing: 'chapter',
      name: name,
      failed: 'Could not create the chapter.',
    );
    if (context.mounted && result is LibraryAdded) onMade(result.first);
  }

  Future<void> _delete(BuildContext context) async {
    final yes = await confirmAction(
      context,
      title: 'Delete repertoire “${folder.name}”?',
      message:
          'Its chapters can be restored from Deleted chapters under this '
          'list.',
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

  /// What can be done to the repertoire itself, off while a catalog change
  /// is in flight.
  List<Widget> _actions(BuildContext context) => [
    if (onTrain != null) rowAction('Train this repertoire', onTrain),
    rowAction(
      'Rename…',
      () => _rename(context),
      busy: library.busy,
      icon: AppIcons.edit,
    ),
    rowAction(
      'New chapter…',
      () => _newChapter(context),
      busy: library.busy,
      icon: AppIcons.add,
    ),
    rowAction(
      'Delete…',
      () => _delete(context),
      busy: library.busy,
      icon: AppIcons.delete,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListRow(
      onTap: onToggle,
      height: twoLineRowHeight,
      padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.xs, 0),
      menu: _actions(context),
      child: Row(
        children: [
          Icon(
            expanded ? AppIcons.expanded : AppIcons.collapsed,
            size: IconSize.action,
          ),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: folder.name,
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // Folded, it still says that what is open is in it.
                    style: holdsOpen && !expanded
                        ? TextStyle(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          )
                        : null,
                  ),
                ),
                Text(
                  _subtitle,
                  style: theme.textTheme.labelSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    required this.library,
    required this.chapter,
    required this.open,
    required this.due,
    required this.onOpen,
  });

  final Library library;
  final ChapterRef chapter;

  /// This is the chapter the workspace has open.
  final bool open;

  /// How many of its lines are due.
  final int due;

  final VoidCallback onOpen;

  Future<void> _rename(BuildContext context) async {
    final name = await showNameDialog(
      context,
      title: 'Rename chapter',
      label: 'Chapter name',
      confirm: 'Rename',
      initial: chapter.name,
    );
    if (name == null || name == chapter.name || !context.mounted) return;
    await announce(
      context,
      library.renameChapter(chapter, name),
      thing: 'chapter',
      name: name,
      failed: 'Could not rename the chapter.',
      reload: library.reloadOpenChapter,
    );
  }

  /// The repertoires this chapter is not already in, picked from a searchable
  /// list rather than a menu of every one of them.
  Future<void> _move(BuildContext context) async {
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

  Future<void> _delete(BuildContext context) async {
    final yes = await confirmAction(
      context,
      title: 'Delete chapter “${chapter.name}”?',
      message: library.sharesFile(chapter)
          ? 'Its games, including edits you have just made, will be taken '
                'out of the course file they share.'
          : 'The chapter, including edits you have just made, can be '
                'restored from Deleted chapters under this list.',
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

  @override
  Widget build(BuildContext context) {
    return ListRow(
      selected: open,
      onTap: onOpen,
      padding: const EdgeInsets.fromLTRB(Space.xl + Space.xs, 0, Space.xs, 0),
      menu: [
        rowAction(
          'Rename…',
          () => _rename(context),
          busy: library.busy,
          icon: AppIcons.edit,
        ),
        rowAction('Move to…', () => _move(context), busy: library.busy),
        rowAction(
          'Delete…',
          () => _delete(context),
          busy: library.busy,
          icon: AppIcons.delete,
        ),
      ],
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: chapter.name,
              child: Text(chapter.name, overflow: TextOverflow.ellipsis),
            ),
          ),
          if (due > 0) RowFact('$due due'),
        ],
      ),
    );
  }
}
