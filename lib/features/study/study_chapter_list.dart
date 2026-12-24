import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/study.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/row_actions.dart';
import '../../ui/theme.dart';

typedef ChapterActions = ({
  VoidCallback rename,
  VoidCallback tags,
  VoidCallback root,
  VoidCallback clearAnnotations,
  VoidCallback clearVariations,
  void Function(Side orientation) face,
  void Function(int by) move,
  VoidCallback copyPgn,
  VoidCallback remove,
  VoidCallback moveTo,
});

/// One chapter of the open study: its place in the file, its name, and the
/// operations that change it.
class ChapterRow extends StatelessWidget {
  const ChapterRow({
    super.key,
    required this.chapter,
    required this.open,
    required this.busy,
    required this.onOpen,
    required this.actions,
    this.dragHandle,
    this.ordinalWidth = Space.xl,
  });

  final StudyChapter chapter;

  /// This is the chapter on the board.
  final bool open;

  final bool busy;
  final VoidCallback onOpen;
  final ChapterActions actions;
  final Widget? dragHandle;

  /// The room of the number, the same on every row of the list.
  final double ordinalWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListRow(
      selected: open,
      onTap: onOpen,
      menu: _menuItems,
      menuTooltip: 'Chapter actions',
      child: Row(
        children: [
          SizedBox(
            width: ordinalWidth,
            child:
                dragHandle ??
                Text('${chapter.ordinal}', style: theme.textTheme.labelSmall),
          ),
          Expanded(
            child: Tooltip(
              message: chapter.name,
              child: Text(chapter.name, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> get _menuItems => [
    rowAction('Rename…', actions.rename, busy: busy, icon: AppIcons.edit),
    rowAction('PGN tags…', actions.tags, busy: busy),
    rowAction('Set starting position…', actions.root, busy: busy),
    const Divider(),
    rowAction(
      'Face White',
      () => actions.face(Side.white),
      busy: busy || chapter.orientation == Side.white,
    ),
    rowAction(
      'Face Black',
      () => actions.face(Side.black),
      busy: busy || chapter.orientation == Side.black,
    ),
    const Divider(),
    rowAction('Move to position…', actions.moveTo, busy: busy),
    rowAction(
      'Move up',
      () => actions.move(-1),
      busy: busy,
      icon: AppIcons.moveUp,
    ),
    rowAction(
      'Move down',
      () => actions.move(1),
      busy: busy,
      icon: AppIcons.moveDown,
    ),
    const Divider(),
    rowAction(
      'Copy chapter PGN',
      actions.copyPgn,
      busy: busy,
      icon: AppIcons.copy,
    ),
    const Divider(),
    rowAction(
      'Clear comments, glyphs and shapes…',
      actions.clearAnnotations,
      busy: busy,
    ),
    rowAction('Clear variations…', actions.clearVariations, busy: busy),
    rowAction(
      'Delete chapter…',
      actions.remove,
      busy: busy,
      icon: AppIcons.delete,
    ),
  ];
}

/// Chapter search never hides the current study or changes its chapter numbers.
class StudyChapterList extends StatefulWidget {
  const StudyChapterList({
    super.key,
    required this.chapters,
    required this.active,
    required this.busy,
    required this.onOpen,
    required this.actionsFor,
    required this.onReorder,
    this.onNew,
  });
  final List<StudyChapter> chapters;
  final int? active;
  final bool busy;
  final ValueChanged<int> onOpen;
  final ChapterActions Function(StudyChapter) actionsFor;
  final void Function(int from, int to) onReorder;

  /// Adds a chapter at the end.
  final VoidCallback? onNew;
  @override
  State<StudyChapterList> createState() => _StudyChapterListState();
}

class _StudyChapterListState extends State<StudyChapterList> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(StudyChapterList old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) _reveal();
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// What was found shows from its start.
  void _toTop() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
  });

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _query.isNotEmpty) return;
    // The rows grow with the system's text size, as the list lays them out.
    revealRow(
      _scroll,
      widget.active ?? 0,
      count: widget.chapters.length,
      extent: rowExtent(context, listRowHeight),
    );
  });
  @override
  Widget build(BuildContext context) {
    final chapters = widget.chapters
        .where((c) => c.name.toLowerCase().contains(_query))
        .toList();
    final canDrag = _query.isEmpty && !widget.busy;
    final ordinals = ordinalWidth(context, widget.chapters.length);
    Widget row(int index) {
      final chapter = chapters[index];
      return ChapterRow(
        key: ValueKey(chapter.index),
        chapter: chapter,
        open: widget.active == chapter.index,
        busy: widget.busy,
        onOpen: () => widget.onOpen(chapter.index),
        actions: widget.actionsFor(chapter),
        ordinalWidth: ordinals,
        dragHandle: canDrag
            ? ReorderableDragStartListener(
                index: index,
                child: Tooltip(
                  message: 'Drag to reorder',
                  child: Text(
                    '${chapter.ordinal}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              )
            : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchLine(
          controller: _search,
          hint: 'Search chapters',
          onChanged: (value) {
            setState(() => _query = value.trim().toLowerCase());
            _query.isEmpty ? _reveal() : _toTop();
          },
          actions: [
            if (widget.onNew case final create?)
              ColumnButton(
                icon: AppIcons.add,
                tooltip: 'New chapter…',
                onPressed: widget.busy ? null : create,
              ),
          ],
        ),
        Expanded(
          child: chapters.isEmpty
              ? ListMessage(
                  _query.isEmpty
                      ? 'No chapters yet.'
                      : 'Nothing matches "${_search.text.trim()}".',
                  inset: Space.m,
                )
              // Dragged by its number's handle, which is there only while
              // every chapter is listed.
              : ReorderableListView.builder(
                  scrollController: _scroll,
                  buildDefaultDragHandles: false,
                  itemCount: chapters.length,
                  itemExtent: rowExtent(context, listRowHeight),
                  itemBuilder: (_, index) => row(index),
                  onReorderItem: (from, to) => widget.onReorder(from, to),
                ),
        ),
      ],
    );
  }
}
