import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/board_marks.dart';

/// What a badge says of the move that came to its square.
enum BadgeMark {
  right('Right'),
  wrong('Wrong');

  const BadgeMark(this.words);

  /// What screen readers say.
  final String words;
}

/// A small mark on the corner of a square, where Lichess puts its own: the
/// verdict on the move just played there.
final class BoardBadge {
  const BoardBadge(this.square, this.mark);

  final Square square;
  final BadgeMark mark;

  @override
  bool operator ==(Object other) =>
      other is BoardBadge && other.square == square && other.mark == mark;

  @override
  int get hashCode => Object.hash(square, mark);

  @override
  String toString() => '${mark.name} on ${square.name}';
}

/// [badge] over a board [size] wide seen from [orientation], on the upper
/// right corner of its square and never past the board's edge.
class BoardBadgeView extends StatelessWidget {
  const BoardBadgeView({
    super.key,
    required this.badge,
    required this.size,
    required this.orientation,
  });

  final BoardBadge badge;
  final double size;
  final Side orientation;

  @override
  Widget build(BuildContext context) {
    final BoardBadge(:square, :mark) = badge;
    final side = size / 8;
    final column = orientation == Side.white ? square.file : 7 - square.file;
    final row = orientation == Side.white ? 7 - square.rank : square.rank;
    final across = side * boardBadgeShare;
    final right = mark == BadgeMark.right;
    return Positioned(
      left: ((column + 1) * side - across * 0.7).clamp(0, size - across),
      top: (row * side - across * 0.3).clamp(0, size - across),
      width: across,
      height: across,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: right ? BoardMarkColors.right : BoardMarkColors.wrong,
            border: Border.all(color: BoardMarkColors.ink),
          ),
          child: Icon(
            right ? AppIcons.tick : AppIcons.close,
            size: across * 0.7,
            color: BoardMarkColors.ink,
          ),
        ),
      ),
    );
  }
}
