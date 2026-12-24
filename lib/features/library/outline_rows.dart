import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/list_row.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import '../../workspace/document/document_session.dart';
import 'chapter_outline.dart';

/// One chapter of the outline. The one on the board is bold and accented,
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
    this.asking = false,
    this.due = 0,
  });

  final OutlineChapter chapter;

  /// Whether a lesson asks for moves, so the chapter's own are blank.
  final bool asking;

  /// How many of its lines are due.
  final int due;
  final ValueChanged<ChapterRef> onOpen;

  /// Lines dropped on this chapter become lines of it. Null for a chapter
  /// that cannot take them: the one they are being dragged out of.
  final ValueChanged<LineDrag>? onDrop;

  @override
  Widget build(BuildContext context) {
    final row = _row(context);
    final drop = onDrop;
    if (drop == null) return row;
    return LineDropTarget(accepts: (_) => true, onDrop: drop, child: row);
  }

  Widget _row(BuildContext context) {
    final theme = Theme.of(context);
    final heading = chapter.ref.heading;
    final rooted = !heading.startsAtTheStart;
    return InkWell(
      onTap: () => onOpen(chapter.ref),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: rooted
              ? outlineRowHeight + outlineRootHeight
              : outlineRowHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.m,
            vertical: Space.xs,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _nameRow(theme),
              if (rooted)
                Tooltip(
                  message: asking ? '' : heading.rootText,
                  child: Text(
                    asking ? '' : heading.rootText,
                    overflow: TextOverflow.ellipsis,
                    style: outlineRootText.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _nameRow(ThemeData theme) {
    final draft = chapter.ref.heading.draft;
    return Row(
      children: [
        Expanded(
          child: Tooltip(
            message: chapter.name,
            child: Text(
              chapter.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: chapter.open ? FontWeight.w600 : null,
                color: chapter.open
                    ? theme.colorScheme.primary
                    : draft
                    ? theme.colorScheme.onSurfaceVariant
                    : null,
              ),
            ),
          ),
        ),
        if (draft)
          const RowFact('Proposed')
        else if (due > 0)
          RowFact('$due due')
        else if (chapter.lines case final lines?)
          RowFact(lines == 1 ? '1 line' : '$lines lines'),
      ],
    );
  }
}

/// One line of the open chapter: its name, or its moves when it has none of
/// its own, and the menu of what can be done to it. The moves of a named line
/// are on hover: a few letters of both would tell neither. It can be picked up and dropped on a
/// chapter or on another line, and other lines can be dropped on it.
class LineRow extends StatelessWidget {
  const LineRow({
    super.key,
    required this.line,
    required this.current,
    required this.selected,
    required this.drag,
    required this.onTap,
    required this.onDrop,
    required this.actions,
  });

  final OutlineLine line;

  /// The cursor is on one of this line's moves.
  final bool current;

  /// Picked with Ctrl or Shift, so it moves with the others picked.
  final bool selected;

  /// What a drag starting on this row carries; null when the lines stay
  /// where they are, and none can be dropped here.
  final LineDrag? drag;

  final VoidCallback onTap;

  /// Lines dropped on this one fold into it as variations.
  final ValueChanged<LineDrag> onDrop;

  /// What can be done to the line; null for nothing.
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final drag = this.drag;
    if (drag == null) return _row(context);
    return LineDropTarget(
      accepts: (dropped) => !dropped.games.contains(line.game),
      onDrop: onDrop,
      child: Draggable<LineDrag>(
        data: drag,
        feedback: LineDragChip(label: drag.label),
        childWhenDragging: Opacity(opacity: 0.4, child: _row(context)),
        child: _row(context),
      ),
    );
  }

  Widget _row(BuildContext context) {
    final moves = displaySan(context, line.moves);
    return ListRow(
      selected: current,
      picked: selected,
      onTap: onTap,
      padding: const EdgeInsets.only(left: Space.m + outlineIndent),
      menu: actions,
      child: Tooltip(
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
    Text part(String words) => Text(
      displaySan(context, words),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final ending = _ending.firstMatch(name)?.group(0);
    if (ending == null || ending.length == name.length) return part(name);
    return Row(
      children: [
        Flexible(child: part(name.substring(0, name.length - ending.length))),
        part(ending),
      ],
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
