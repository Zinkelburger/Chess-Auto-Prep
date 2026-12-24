import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../chess/pgn/game_tree.dart';

/// Marks where the move at [move] is written on the page, for the page to be
/// held by it while lines fold around it. A folded line's name has the mark
/// of its first move.
class MoveMark extends SingleChildRenderObjectWidget {
  const MoveMark({super.key, required this.move, super.child});

  final NodePath move;

  @override
  RenderMoveMark createRenderObject(BuildContext context) =>
      RenderMoveMark(move);

  @override
  void updateRenderObject(BuildContext context, RenderMoveMark renderObject) =>
      renderObject.move = move;
}

class RenderMoveMark extends RenderProxyBox {
  RenderMoveMark(this.move);

  NodePath move;
  double _middle = 0;

  @override
  void performLayout() {
    super.performLayout();
    _middle = size.height / 2;
  }

  /// How far down [page] the middle of the move's line is. Unlike its size,
  /// this may be asked while [page] is being laid out.
  double middleIn(RenderBox page) =>
      localToGlobal(Offset(0, _middle), ancestor: page).dy;
}

/// The marks in [box], in reading order.
List<RenderMoveMark> marksIn(RenderObject box) {
  final marks = <RenderMoveMark>[];
  void visit(RenderObject at) =>
      at is RenderMoveMark ? marks.add(at) : at.visitChildren(visit);
  visit(box);
  return marks;
}

/// A sliver that, once laid out, asks how far the page has to scroll for what
/// it is held by to be in its place, and lays it out again there: all before
/// anything is drawn. [correction] answers null when nothing is held.
class HeldSliver extends SingleChildRenderObjectWidget {
  const HeldSliver({super.key, required this.correction, super.child});

  final double? Function() correction;

  @override
  RenderHeldSliver createRenderObject(BuildContext context) =>
      RenderHeldSliver(correction);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderHeldSliver renderObject,
  ) => renderObject.correction = correction;
}

class RenderHeldSliver extends RenderProxySliver {
  RenderHeldSliver(this.correction);

  double? Function() correction;

  @override
  void performLayout() {
    super.performLayout();
    if (geometry!.scrollOffsetCorrection != null) return;
    final by = correction();
    if (by == null || by.abs() < precisionErrorTolerance) return;
    geometry = SliverGeometry(scrollOffsetCorrection: by);
  }
}
