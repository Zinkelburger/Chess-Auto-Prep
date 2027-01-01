import 'dart:async';

import 'package:flutter/material.dart';

import '../../storage/chapter_files.dart';
import '../../storage/chapter_tree.dart';
import '../../ui/menu_entry.dart';
import '../../ui/theme.dart';
import 'library.dart';
import 'library_messages.dart';
import 'outline_rows.dart' show LineDragChip;

/// `Move up` and `Move down` for [chapter], past the chapters it stands beside;
/// none where its repertoire keeps no order.
List<Widget> chapterOrderActions(
  BuildContext context,
  Library library,
  RepertoireFolder? folder,
  ChapterRef chapter,
) {
  if (folder == null || !library.ordersChapters(folder)) return const [];
  final tree = ChapterTree.of(folder.path, folder.chapters);
  final beside = tree.beside(chapter);
  if (beside.length < 2) return const [];
  final at = beside.indexWhere((node) => node.ref == chapter);
  Widget step(String label, int to) => rowAction(
    label,
    to < 0 || to >= beside.length
        ? null
        : () => _place(
            context,
            library,
            folder,
            chapter,
            inside: tree[chapter]?.parent?.ref,
            beside: beside[to].ref,
            after: to > at,
          ),
    busy: library.busy,
  );
  return [step('Move up', at - 1), step('Move down', at + 1)];
}

void _place(
  BuildContext context,
  Library library,
  RepertoireFolder folder,
  ChapterRef chapter, {
  required ChapterRef? inside,
  ChapterRef? beside,
  bool after = true,
}) => unawaited(
  announce(
    context,
    library.placeChapter(
      folder,
      chapter,
      inside: inside,
      beside: beside,
      after: after,
    ),
    thing: 'chapter',
    name: chapter.name,
    failed: 'Could not move the chapter.',
    reload: library.reloadOpenChapter,
  ),
);

/// A chapter on its way to another place in [folder].
final class ChapterDrag {
  const ChapterDrag(this.folder, this.chapter);

  final RepertoireFolder folder;
  final ChapterRef chapter;
}

/// Where a chapter held over a row would land: beside that row's, or in it.
enum _Landing { before, inside, after }

/// A chapter's row that can be dragged among the others of its repertoire: a
/// line shows where it would land, and the row is tinted where it would go
/// into that chapter.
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
  /// Where what is over the row would land; null with nothing over it.
  _Landing? _landing;

  EdgeDraggingAutoScroller? _scroller;

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  ChapterTree get _tree =>
      ChapterTree.of(widget.folder!.path, widget.folder!.chapters);

  /// Not onto itself, nor into what is in it.
  bool _takes(ChapterDrag drag) {
    if (drag.folder.path != widget.folder?.path) return false;
    final tree = _tree;
    final held = tree[drag.chapter];
    final here = tree[widget.chapter];
    return held != null &&
        here != null &&
        !identical(held, here) &&
        !here.isIn(held);
  }

  /// The top and the bottom of the row are beside the chapter, its middle is
  /// in it. A chapter of a course file keeps to its own level.
  _Landing? _landingFor(ChapterDrag drag, double at) {
    final tree = _tree;
    final level = tree[drag.chapter]?.parent == tree[widget.chapter]?.parent;
    if (widget.library.sharesFile(drag.chapter)) {
      if (!level) return null;
      return at < 0.5 ? _Landing.before : _Landing.after;
    }
    return switch (at) {
      < 0.3 => _Landing.before,
      > 0.7 => _Landing.after,
      _ => _Landing.inside,
    };
  }

  void _over(DragTargetDetails<ChapterDrag> details, BuildContext row) {
    if (!_takes(details.data)) return;
    final box = row.findRenderObject()! as RenderBox;
    final landing = _landingFor(
      details.data,
      box.globalToLocal(details.offset).dy / box.size.height,
    );
    if (landing != _landing) setState(() => _landing = landing);
  }

  void _drop(ChapterDrag drag, BuildContext context) {
    final landing = _landing;
    setState(() => _landing = null);
    if (landing == null) return;
    final into = landing == _Landing.inside;
    if (into) widget.library.fold(widget.chapter, folded: false);
    _place(
      context,
      widget.library,
      widget.folder!,
      drag.chapter,
      inside: into ? widget.chapter : _tree[widget.chapter]?.parent?.ref,
      beside: into ? null : widget.chapter,
      after: landing != _Landing.before,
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
        onLeave: (_) => setState(() => _landing = null),
        onAcceptWithDetails: (details) => _drop(details.data, context),
        builder: (context, _, _) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: _landing == _Landing.inside ? selectedTint : null,
            border: switch (_landing) {
              null || _Landing.inside => null,
              _Landing.after => Border(bottom: landing),
              _Landing.before => Border(top: landing),
            },
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
