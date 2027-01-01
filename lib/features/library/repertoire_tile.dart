import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../storage/chapter_tree.dart';
import '../../ui/app_icons.dart';
import '../../ui/file_names.dart';
import '../../ui/list_row.dart';
import '../../ui/menu_entry.dart';
import '../../ui/name_in_place.dart';
import '../../ui/theme.dart';
import 'chapter_actions.dart';
import 'chapter_order_drag.dart';
import 'library.dart';
import 'library_actions.dart';
import 'outline_rows.dart' show ChapterIndent;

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
          for (final node in library.shownIn(folder))
            OrderedChapter(
              key: ValueKey(node.ref),
              library: library,
              folder: folder,
              chapter: node.ref,
              child: _ChapterRow(
                library: library,
                folder: folder,
                node: node,
                open: node.ref == selected,
                due: dueInChapter?.call(node.ref) ?? 0,
                onOpen: () => onOpen(node.ref),
                onRestored: onOpen,
                onMade: onMade,
              ),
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

  /// The whole name, with what the row has no room to say.
  String get _more {
    final chapters = folder.chapters.length;
    return '${folder.name}\n'
        '${chapters == 1 ? '1 chapter' : '$chapters chapters'}';
  }

  /// What can be done to the repertoire itself, off while a catalog change
  /// is in flight.
  List<Widget> _actions(BuildContext context) => [
    if (onTrain != null) rowAction('Train this repertoire', onTrain),
    rowAction(
      'Rename',
      () => renameRepertoire(context, library, folder),
      busy: library.busy,
      icon: AppIcons.edit,
    ),
    rowAction(
      'New chapter',
      () => newChapter(context, library, folder, onMade),
      busy: library.busy,
      icon: AppIcons.add,
    ),
    rowAction(
      'Delete',
      () => deleteRepertoire(context, library, folder),
      busy: library.busy,
      icon: AppIcons.delete,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return NameInPlace(
      key: ValueKey(folder.path),
      name: folder.name,
      problem: nameProblem,
      onRename: library.busy
          ? null
          : (name) => unawaited(nameRepertoire(context, library, folder, name)),
      row: _row,
    );
  }

  Widget _row(BuildContext context, {VoidCallback? edit, Widget? field}) {
    return ListRow(
      onTap: onToggle,
      onDoubleTap: edit,
      padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.m, 0),
      menu: _actions(context),
      child: Row(
        children: [
          Icon(
            expanded ? AppIcons.expanded : AppIcons.collapsed,
            size: IconSize.action,
          ),
          const SizedBox(width: Space.xs),
          Expanded(
            child:
                field ??
                Tooltip(
                  message: _more,
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // Folded, it still says that what is open is in it.
                    style: holdsOpen && !expanded
                        ? const TextStyle(fontWeight: FontWeight.w600)
                        : null,
                  ),
                ),
          ),
          if (due > 0) RowFact('$due due'),
        ],
      ),
    );
  }
}

class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    required this.library,
    required this.folder,
    required this.node,
    required this.open,
    required this.due,
    required this.onOpen,
    required this.onRestored,
    required this.onMade,
  });

  final Library library;
  final RepertoireFolder folder;
  final ChapterNode node;

  /// This is the chapter the workspace has open.
  final bool open;

  /// How many of its lines are due.
  final int due;

  final VoidCallback onOpen;

  /// See [chapterActions].
  final ValueChanged<ChapterRef> onRestored;
  final ValueChanged<ChapterRef> onMade;

  @override
  Widget build(BuildContext context) {
    final chapter = node.ref;
    final folded = library.folded(chapter);
    return ListRow(
      selected: open,
      onTap: onOpen,
      padding: const EdgeInsets.fromLTRB(Space.l + Space.xs, 0, Space.m, 0),
      menu: chapterActions(
        context,
        library,
        chapter,
        folder: folder,
        onRestored: onRestored,
        onMade: onMade,
      ),
      child: Row(
        children: [
          ChapterIndent(
            depth: node.depth,
            holds: node.children.length,
            folded: folded,
            onFold: () => library.fold(chapter, folded: !folded),
          ),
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
