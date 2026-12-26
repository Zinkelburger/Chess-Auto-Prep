import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/board_shapes.dart';
import '../../chess/repetition.dart';
import 'board_badge.dart';
import 'pointed_move.dart';

/// A position another owner puts on the workspace's board in place of the
/// document's, for as long as it holds the claim: a lesson drilling a line
/// the board must not give away. While one is held the board shows only
/// it, and nothing under the board speaks of the document.
final class BoardClaim {
  const BoardClaim({
    required this.fen,
    required this.orientation,
    required this.onMove,
    this.lastMove,
    this.played,
    this.badge,
    this.shapes = const [],
    this.slide,
    this.pointed,
  });

  final Fen fen;
  final Side orientation;

  /// The move played on the board, as UCI; null while no move is wanted,
  /// which leaves the pieces where they are.
  final void Function(String uci)? onMove;

  /// The move that reached [fen], as UCI, for the highlight.
  final String? lastMove;

  /// How [fen] came about, for the engine to see a repetition; null when
  /// the board only sets a position up.
  final PlayedFrom? played;

  /// The verdict on the move that reached [fen].
  final BoardBadge? badge;

  /// The arrows and circles that go with the position.
  final List<BoardShape> shapes;

  /// How long the move that reached [fen] takes to slide, when it is not as
  /// long as on any other board.
  final Duration? slide;

  /// The move pointed at beside the board, for the board to draw. Null keeps
  /// it off, as a lesson does, whose answer it could give away.
  final PointedMove? pointed;
}

/// The first of several owners' claims that holds the board: a lesson
/// before the explorer Book's free board, say.
final class FirstClaim extends ChangeNotifier
    implements ValueListenable<BoardClaim?> {
  FirstClaim(this._claims) {
    for (final claim in _claims) {
      claim.addListener(notifyListeners);
    }
  }

  final List<ValueListenable<BoardClaim?>> _claims;

  @override
  BoardClaim? get value =>
      _claims.map((claim) => claim.value).nonNulls.firstOrNull;

  @override
  void dispose() {
    for (final claim in _claims) {
      claim.removeListener(notifyListeners);
    }
    super.dispose();
  }
}
