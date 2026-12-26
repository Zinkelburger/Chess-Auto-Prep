import 'dart:async' show scheduleMicrotask;

import 'package:flutter/painting.dart' show Rect;

import '../../chess/fen.dart';
import 'line_preview.dart';
import 'pointed_move.dart';

/// One move of a line and the position it leaves.
typedef LineStep = ({String uci, Fen after});

/// What resting on a move beside the board shows, the same in the explorer,
/// Replies, Expectimax, an engine line, the fork line and the Databases
/// table.
///
/// A move that can be played on the board is drawn on it, as Lichess does:
/// an arrow at once and nothing floated, since the position is one move
/// away. Further into a line the arrow is the line's first move, and the
/// position there floats beside the pane as well. While the board shows
/// some other position there is nowhere to draw, and the position floats
/// for every move.
final class MoveHover {
  /// [pointed] is the board's, and [board] the position it shows.
  MoveHover({required this._pointed, required this._board});

  final PointedMove Function() _pointed;
  final Fen Function() _board;

  /// The position floated beside the pane.
  final preview = HoverPreview<LinePreview>();

  /// Where this put its arrow, to take that one away and no other's.
  (PointedMove, PointedAt)? _arrow;

  /// The pointer rests at [anchor] on the last move of [line], which is
  /// played from [from].
  void rest(Rect anchor, {required Fen from, required List<LineStep> line}) {
    final onBoard = _board().isAt(from.position);
    if (onBoard) {
      _point((from: from, uci: line.first.uci));
    } else {
      _unpoint();
    }
    if (onBoard && line.length == 1) return preview.leave();
    final (:uci, :after) = line.last;
    preview.rest(() => LinePreview(fen: after, lastMove: uci, anchor: anchor));
  }

  void leave() {
    _unpoint();
    preview.leave();
  }

  void _point(PointedAt at) {
    final pointed = _pointed()..value = at;
    _arrow = (pointed, at);
  }

  void _unpoint() {
    final arrow = _arrow;
    _arrow = null;
    if (arrow == null) return;
    final (pointed, at) = arrow;
    if (pointed.value == at) pointed.value = null;
  }

  /// Goes with its pane. The arrow goes once the frame is done: the board
  /// may not be marked dirty while the pane is being taken down.
  void dispose() {
    scheduleMicrotask(_unpoint);
    preview.dispose();
  }
}
