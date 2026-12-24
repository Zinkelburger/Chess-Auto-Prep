import 'package:flutter/foundation.dart';

import '../../chess/pgn/game_tree.dart';

/// The moves a menu entry acts on, tinted in the move list while the pointer
/// is on the entry, so the player sees them before they are gone or copied.
final class MoveSpan {
  /// The move at [at] and everything after it, its side lines included.
  const MoveSpan.from(this.at) : _upTo = false;

  /// The moves from the start to the one at [at].
  const MoveSpan.upTo(this.at) : _upTo = true;

  final NodePath at;
  final bool _upTo;

  bool holds(NodePath move) =>
      _upTo ? !move.isRoot && at.startsWith(move) : move.startsWith(at);
}

/// The span a move's menu points at; null while it points at none.
final class TouchedMoves extends ValueNotifier<MoveSpan?> {
  TouchedMoves() : super(null);

  bool _disposed = false;

  /// A menu can close after the list it was opened from has gone.
  @override
  set value(MoveSpan? span) {
    if (!_disposed) super.value = span;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
