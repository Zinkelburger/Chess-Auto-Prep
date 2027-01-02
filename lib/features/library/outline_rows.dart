import 'dart:math' show min;

import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/cut_name.dart';
import '../../ui/file_names.dart';
import '../../ui/list_row.dart';
import '../../ui/move_notation.dart';
import '../../ui/name_in_place.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_outline.dart';

/// One chapter of the outline. The one on the board is bold,
/// because it is where every other panel is pointing.
///
/// A chapter that starts after some moves prints them under its name, so a
/// chapter set up for one opening says which. A draft — proposed lines
/// nobody has accepted yet — is muted and says "Proposed".
class ChapterRow extends StatelessWidget {
  const ChapterRow({
    super.key,
    required this.chapter,
    required this.onOpen,
    this.onDrop,
    this.menu,
    this.onRename,
    this.naming = false,
    this.onNamed,
    this.asking = false,
    this.due = 0,
    this.folded = false,
    this.onFold,
  });

  final OutlineChapter chapter;

  /// Whether the chapters in it are hidden, and what turns that.
  final bool folded;
  final VoidCallback? onFold;

  /// Whether a lesson asks for moves, so the chapter's own are blank.
  final bool asking;

  /// How many of its lines are due.
  final int due;
  final ValueChanged<ChapterRef> onOpen;

  /// Lines dropped on this chapter become lines of it. Null for a chapter
  /// that cannot take them: the one they are being dragged out of.
  final ValueChanged<LineDrag>? onDrop;

  /// What can be done to the chapter; null for nothing.
  final List<Widget>? menu;

  /// Calls the chapter what was typed over its name; null for nothing.
  final ValueChanged<String>? onRename;

  /// Whether its name is to be typed over now, and what is told when that is
  /// done: see [NameInPlace.asked].
  final bool naming;
  final VoidCallback? onNamed;

  @override
  Widget build(BuildContext context) {
    final row = NameInPlace(
      key: ValueKey(chapter.ref),
      name: chapter.name,
      problem: chapter.ref.section == null ? nameProblem : chapterNameProblem,
      onRename: onRename,
      asked: naming,
      onDone: onNamed,
      row: _row,
    );
    final drop = onDrop;
    // The same around the one that takes none, so that a name being typed
    // outlives its chapter's opening.
    return LineDropTarget(
      accepts: (_) => drop != null,
      onDrop: (drag) => drop?.call(drag),
      child: row,
    );
  }

  Widget _row(BuildContext context, {VoidCallback? edit, Widget? field}) {
    final theme = Theme.of(context);
    final heading = chapter.ref.heading;
    final rooted = chapter.start.isNotEmpty;
    return ListRow(
      onTap: () => onOpen(chapter.ref),
      onDoubleTap: edit,
      menu: menu,
      height: rooted ? outlineRowHeight + outlineRootHeight : outlineRowHeight,
      padding: EdgeInsets.only(
        left: chapter.nested ? Space.xs : Space.m,
        right: Space.m,
      ),
      child: Row(
        children: [
          if (chapter.nested)
            ChapterIndent(
              depth: chapter.depth,
              holds: chapter.holds,
              folded: folded,
              onFold: onFold,
            ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                field ?? _nameRow(theme),
                if (rooted)
                  Tooltip(
                    message: asking ? '' : heading.rootText,
                    child: Text(
                      asking ? '' : chapter.start,
                      overflow: TextOverflow.ellipsis,
                      style: outlineRootText.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _nameRow(ThemeData theme) {
    final draft = chapter.ref.heading.draft;
    return Row(
      children: [
        Expanded(
          child: Tooltip(
            message: switch (chapter.lines) {
              final lines? when !asking =>
                '${chapter.name}\n${lines == 1 ? '1 line' : '$lines lines'}',
              _ => chapter.name,
            },
            child: Text(
              chapter.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: chapter.open ? FontWeight.w600 : null,
                color: draft && !chapter.open
                    ? theme.colorScheme.onSurfaceVariant
                    : null,
              ),
            ),
          ),
        ),
        if (draft)
          const RowFact('Proposed')
        else if (due > 0)
          RowFact('$due due'),
      ],
    );
  }
}

/// The room before the name of a chapter that is in others, and the mark that
/// folds the ones in it. From the fourth level on the names go no further in.
class ChapterIndent extends StatelessWidget {
  const ChapterIndent({
    super.key,
    required this.depth,
    required this.holds,
    required this.folded,
    required this.onFold,
  });

  final int depth;
  final int holds;
  final bool folded;
  final VoidCallback? onFold;

  /// How far in the name of a chapter [depth] deep stands.
  static double of(int depth) =>
      min(depth, 4) * outlineIndent + outlineFoldWidth;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: of(depth),
    child: holds == 0
        ? null
        : Align(
            alignment: Alignment.centerRight,
            child: ToolButton(
              icon: folded ? AppIcons.collapsed : AppIcons.expanded,
              size: IconSize.menu,
              extent: const Size.square(outlineFoldWidth),
              tooltip: folded ? 'Show its chapters' : 'Hide its chapters',
              onPressed: onFold,
            ),
          ),
  );
}

/// One line of the open chapter: its name, or its moves when it has none of
/// its own, and the menu of what can be done to it. The moves of a named line
/// are on hover: a few letters of both would tell neither. It can be picked up and dropped on a
/// chapter or on another line, and other lines can be dropped on it.
class LineRow extends StatelessWidget {
  const LineRow({
    super.key,
    required this.line,
    this.current = false,
    this.selected = false,
    this.drag,
    required this.onTap,
    this.onDrop,
    this.onRename,
    this.actions,
    this.indent = Space.m + outlineIndent,
  });

  final OutlineLine line;

  /// How far in it stands under its chapter.
  final double indent;

  /// The cursor is on one of this line's moves.
  final bool current;

  /// Picked with Ctrl or Shift, so it moves with the others picked.
  final bool selected;

  /// What a drag starting on this row carries; null when the lines stay
  /// where they are, and none can be dropped here.
  final LineDrag? drag;

  final VoidCallback onTap;

  /// Lines dropped on this one fold into it as variations.
  final ValueChanged<LineDrag>? onDrop;

  /// Calls the line what was typed over its name; null for nothing.
  final ValueChanged<String>? onRename;

  /// What can be done to the line; null for nothing.
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => NameInPlace(
    key: ValueKey(line.game),
    name: line.name,
    problem: chapterNameProblem,
    onRename: onRename,
    row: _dragged,
  );

  Widget _dragged(BuildContext context, {VoidCallback? edit, Widget? field}) {
    final row = _row(context, edit: edit, field: field);
    final drag = this.drag;
    final onDrop = this.onDrop;
    if (field != null || drag == null || onDrop == null) return row;
    return LineDropTarget(
      accepts: (dropped) => !dropped.games.contains(line.game),
      onDrop: onDrop,
      child: Draggable<LineDrag>(
        data: drag,
        feedback: LineDragChip(label: drag.label),
        childWhenDragging: Opacity(opacity: 0.4, child: row),
        child: row,
      ),
    );
  }

  Widget _row(BuildContext context, {VoidCallback? edit, Widget? field}) {
    final moves = displaySan(context, line.moves);
    return ListRow(
      selected: current,
      picked: selected,
      onTap: onTap,
      onDoubleTap: edit,
      padding: EdgeInsets.only(left: indent, right: Space.m),
      menu: actions,
      child:
          field ??
          Tooltip(
            message: line.shared ? moves : '${line.name}\n$moves',
            child: line.shared
                ? Text(
                    moves,
                    overflow: TextOverflow.ellipsis,
                    style: monoText.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  )
                : _LineName(line.name),
          ),
    );
  }
}

/// A line's name, cut before the ending that tells it from its neighbours:
/// a course numbers its lines (`3.f4 d5 4.exd5 #7`), and one played from
/// another line is called after it and its own first move
/// (`Classical — 6...Be7`).
class _LineName extends StatelessWidget {
  const _LineName(this.name);

  final String name;

  static final _ending = RegExp(r' (#\d+|— \S{1,12})$');

  @override
  Widget build(BuildContext context) {
    final ending = _ending.firstMatch(name)?.group(0);
    if (ending == null || ending.length == name.length) {
      return Text(
        displaySan(context, name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    return CutName(
      displaySan(context, name.substring(0, name.length - ending.length)),
      displaySan(context, ending),
    );
  }
}

/// What a drag out of the outline carries: which games of the open chapter
/// are on the move. Dropped on a chapter they become lines of their own
/// there; dropped on a line they fold into it as variations.
///
/// A game is a place in the file, so the drag remembers which chapter and
/// arrangement its games were picked in: once another chapter is open, or a
/// line is deleted, put back or moved, the same numbers name other lines.
final class LineDrag {
  LineDrag(this.games, {required this.label, required DocumentSession session})
    : _session = session,
      _source = session.source,
      _arrangement = session.arrangement;

  final DocumentSession _session;
  final ChapterRef? _source;
  final int _arrangement;

  /// Whether [session] still shows the lines this drag picked.
  bool stillIn(DocumentSession session) =>
      identical(session, _session) &&
      session.source == _source &&
      session.arrangement == _arrangement;

  final Set<int> games;

  /// What the chip under the pointer says: the line's moves, or `3 lines`.
  final String label;
}

/// The chip that follows the pointer while lines are dragged.
class LineDragChip extends StatelessWidget {
  const LineDragChip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: scheme.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.m,
          vertical: Space.xs,
        ),
        child: Text(
          label,
          style: monoText.copyWith(color: scheme.onSurface),
          maxLines: 1,
        ),
      ),
    );
  }
}

/// A row that takes dragged lines: tinted while they hover over it, and
/// [onDrop] when they land. [accepts] says whether this row can take them
/// at all — a line cannot be dropped on itself, nor a chapter's lines on
/// the chapter they are already in.
class LineDropTarget extends StatelessWidget {
  const LineDropTarget({
    super.key,
    required this.accepts,
    required this.onDrop,
    required this.child,
  });

  final bool Function(LineDrag drag) accepts;
  final ValueChanged<LineDrag> onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragTarget<LineDrag>(
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, candidates, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isEmpty ? Colors.transparent : hoverTint,
        ),
        child: child,
      ),
    );
  }
}
