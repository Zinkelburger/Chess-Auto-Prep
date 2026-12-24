import 'package:dartchess/dartchess.dart' show NormalMove, Square;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/tree_edit.dart' show positionOf;
import '../../chess/uci_move.dart';

/// The move the pointer rests on in a table or a line beside a board, from
/// the position [from], for the board showing that position to draw as an
/// arrow; null while it rests on none.
///
/// The board owns no part of it: a board on another position, or one hiding
/// an answer, draws nothing.
final class PointedMove extends ValueNotifier<PointedAt?> {
  PointedMove() : super(null);

  bool _disposed = false;

  /// What is said after the board has gone, by a pane going with it,
  /// changes nothing.
  @override
  set value(PointedAt? at) {
    if (!_disposed) super.value = at;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

typedef PointedAt = ({Fen from, String uci});

/// The squares an arrow for [at] goes between: castling is drawn to where
/// the king lands, however the move names it. Null for a move nobody can
/// draw, such as a drop.
({Square from, Square to})? arrowFor(PointedAt at) {
  final move = parseUci(at.uci);
  final board = positionOf(at.from)?.board;
  if (move is! NormalMove || board == null) return null;
  final NormalMove(:from, :to) = move;
  final castles =
      board.kings.has(from) && board.sideAt(to) == board.sideAt(from);
  if (!castles) return (from: from, to: to);
  // The g or the c file of the king's own rank.
  final landing = to.file > from.file ? 6 : 2;
  return (from: from, to: Square(from.rank * 8 + landing));
}
