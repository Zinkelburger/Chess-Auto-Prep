import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../ui/menu_entry.dart';
import 'library.dart';
import 'library_messages.dart';
import 'outline_rows.dart' show LineDragChip;

/// The chapters of [folder] with [moved] taken to just before [target], or
/// just after it.
List<ChapterRef> chaptersWith(
  RepertoireFolder folder,
  ChapterRef moved, {
  required ChapterRef target,
  required bool after,
}) => [
  for (final ref in folder.chapters) ...[
    if (ref == target && !after) moved,
    if (ref != moved) ref,
    if (ref == target && after) moved,
  ],
];

/// `Move up` and `Move down` for [chapter]; none where its repertoire keeps no
/// order.
List<Widget> chapterOrderActions(
  BuildContext context,
  Library library,
  RepertoireFolder? folder,
  ChapterRef chapter,
) {
  if (folder == null || !library.ordersChapters(folder)) return const [];
  final at = folder.chapters.indexOf(chapter);
  Widget step(String label, int to) => rowAction(
    label,
    to < 0 || to >= folder.chapters.length
        ? null
        : () => unawaited(
            _arrange(
              context,
              library,
              folder,
              chaptersWith(
                folder,
                chapter,
                target: folder.chapters[to],
                after: to > at,
              ),
            ),
          ),
    busy: library.busy,
  );
  return [step('Move up', at - 1), step('Move down', at + 1)];
}

Future<void> _arrange(
  BuildContext context,
  Library library,
  RepertoireFolder folder,
  List<ChapterRef> chapters,
) => announce(
  context,
  library.arrangeChapters(folder, chapters),
  thing: 'repertoire',
  name: folder.name,
  failed: 'Could not keep the new order.',
);

/// A chapter on its way to another place in [folder].
final class ChapterDrag {
  const ChapterDrag(this.folder, this.chapter);

  final RepertoireFolder folder;
  final ChapterRef chapter;
}

/// A chapter's row that can be dragged up and down among the others of its
/// repertoire: a line shows where it would land.
class OrderedChapter extends StatefulWidget {
  const OrderedChapter({
    super.key,
    required this.library,
    required this.folder,
    required this.chapter,
    required this.child,
  });

  final Library library;

  /// Null where the chapters stay where they are.
  final RepertoireFolder? folder;
  final ChapterRef chapter;
  final Widget child;

  @override
  State<OrderedChapter> createState() => _OrderedChapterState();
}

class _OrderedChapterState extends State<OrderedChapter> {
  /// Whether what is over the row would land below it; null with nothing over
  /// it.
  bool? _after;

  EdgeDraggingAutoScroller? _scroller;

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  bool _takes(ChapterDrag drag) =>
      drag.folder.path == widget.folder?.path && drag.chapter != widget.chapter;

  void _over(DragTargetDetails<ChapterDrag> details, BuildContext row) {
    if (!_takes(details.data)) return;
    final box = row.findRenderObject()! as RenderBox;
    final after = box.globalToLocal(details.offset).dy > box.size.height / 2;
    if (after != _after) setState(() => _after = after);
  }

  void _drop(ChapterDrag drag, BuildContext context) {
    final after = _after ?? false;
    setState(() => _after = null);
    final folder = widget.folder!;
    unawaited(
      _arrange(
        context,
        widget.library,
        folder,
        chaptersWith(
          folder,
          drag.chapter,
          target: widget.chapter,
          after: after,
        ),
      ),
    );
  }

  /// The list goes on under a chapter held at its top or its bottom.
  void _scroll(DragUpdateDetails details) {
    final list = Scrollable.maybeOf(context);
    if (list == null) return;
    (_scroller ??= EdgeDraggingAutoScroller(
      list,
      velocityScalar: 20,
    )).startAutoScrollIfNecessary(
      Rect.fromCenter(center: details.globalPosition, width: 1, height: 48),
    );
  }

  @override
  Widget build(BuildContext context) {
    final folder = widget.folder;
    if (folder == null || !widget.library.ordersChapters(folder)) {
      return widget.child;
    }
    final landing = BorderSide(
      color: Theme.of(context).colorScheme.primary,
      width: 2,
    );
    return Draggable<ChapterDrag>(
      data: ChapterDrag(folder, widget.chapter),
      maxSimultaneousDrags: widget.library.busy ? 0 : 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: LineDragChip(label: widget.chapter.name),
      childWhenDragging: Opacity(opacity: 0.4, child: widget.child),
      onDragUpdate: _scroll,
      onDragEnd: (_) => _scroller?.stopAutoScroll(),
      child: DragTarget<ChapterDrag>(
        onWillAcceptWithDetails: (details) => _takes(details.data),
        onMove: (details) => _over(details, context),
        onLeave: (_) => setState(() => _after = null),
        onAcceptWithDetails: (details) => _drop(details.data, context),
        builder: (context, _, _) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: switch (_after) {
              null => null,
              true => Border(bottom: landing),
              false => Border(top: landing),
            },
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
