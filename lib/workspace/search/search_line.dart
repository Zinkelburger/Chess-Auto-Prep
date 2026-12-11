import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/generation/draft_lines.dart' show expectimaxText;
import '../../chess/generation/search_node.dart';
import '../../chess/generation/traps.dart' show trapRepliesAt;
import '../../ui/theme.dart';
import '../board/move_line_row.dart';

/// A move of the search's line as the pane plays and floats it: the move
/// and the position it leaves.
typedef SearchStep = ({String uci, Fen after});

/// The search's line from the board, in one row over the table and written
/// as an engine line is: what the position is worth, then the prepared
/// side's best move, the reply players make most often, and so on to where
/// the search ends. A reply that is a trap is marked `?`, as in the table.
///
/// Clicking a move plays the line up to it; resting on one floats the
/// position after it. The row keeps its height until its chevron opens a
/// long line out.
class SearchLine extends StatelessWidget {
  const SearchLine({
    super.key,
    required this.node,
    required this.forWhite,
    required this.onHover,
    required this.onLeave,
    required this.onPlay,
  });

  /// The board's position in the search shown.
  final SearchNode node;

  /// Whether that search prepares White: its values are for the side it
  /// prepares, and the row tells them from White's side as the table does.
  final bool forWhite;

  final void Function(SearchStep step, Offset anchor) onHover;
  final VoidCallback onLeave;

  /// Asked to play the line up to a move: every step as far as it.
  final ValueChanged<List<SearchStep>> onPlay;

  @override
  Widget build(BuildContext context) {
    final line = expectedLine(node);
    final steps = [
      for (final step in line) (uci: step.move.uci, after: step.child.fen),
    ];
    final value = node.valuation.value;
    final (prepared, modelled) = forWhite
        ? ('White', 'Black')
        : ('Black', 'White');
    return MoveLineRow(
      // A new position's line starts shut, whatever the last one was.
      key: ValueKey(node.fen.value),
      score: expectimaxText(forWhite ? value : 1 - value),
      scoreTip:
          'What this position is worth: $prepared plays its best moves, '
          '$modelled the reply played most. Scored from White\'s side.',
      moves: [
        for (final (index, step) in line.indexed)
          (label: _label(step.from.fen, first: index == 0), san: _san(step)),
      ],
      height: searchRowHeight,
      scoreWidth: searchLineScoreWidth,
      scoreAlignment: Alignment.centerLeft,
      inset: Space.m,
      onHover: (index, anchor) => onHover(steps[index], anchor),
      onLeave: onLeave,
      onTap: (index) => onPlay(steps.sublist(0, index + 1)),
    );
  }

  /// The move as the table writes it: a trap reply with its `?`.
  static String _san(ExpectedMove step) => switch (step.from) {
    final OpponentNode from
        when trapRepliesAt(
          from,
        ).any((trap) => trap.$1.move.uci == step.move.uci) =>
      '${step.move.san}?',
    _ => step.move.san,
  };

  /// `5.` before a White move, `5...` before a Black move that opens the
  /// line, nothing before any other Black move.
  static String _label(Fen before, {required bool first}) => before.whiteToMove
      ? '${before.fullMove}.'
      : first
      ? '${before.fullMove}...'
      : '';
}
