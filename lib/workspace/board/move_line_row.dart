import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import 'preview_target.dart';

/// One move of a [MoveLineRow]: what is written before it (`5.`, `5...`)
/// and the move itself.
typedef LineMove = ({String label, String san});

/// One line of moves as the engine writes one: a score in its gutter, the
/// moves clipped to a row, and a chevron that opens the row out when the
/// line is longer than a move. Resting on a move reports where, for the
/// floated board; clicking one reports which.
///
/// The row keeps its height until the chevron is used, and the chevron's
/// place is held even for a line of one move, so the moves column is the
/// same width in every row.
class MoveLineRow extends StatefulWidget {
  const MoveLineRow({
    super.key,
    required this.score,
    required this.moves,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
    this.scoreTip,
    this.height = engineRowHeight,
    this.scoreWidth = engineScoreWidth,
    this.scoreAlignment = Alignment.center,
    this.inset = 0,
  });

  final String score;

  /// What the score is, said when the pointer rests on it.
  final String? scoreTip;
  final List<LineMove> moves;
  final void Function(int index, Rect anchor) onHover;
  final VoidCallback onLeave;
  final ValueChanged<int> onTap;

  /// The height of the row, and of each row it opens out to.
  final double height;
  final double scoreWidth;
  final Alignment scoreAlignment;

  /// The room before the score, where the rows around it are inset.
  final double inset;

  @override
  State<MoveLineRow> createState() => _MoveLineRowState();
}

class _MoveLineRowState extends State<MoveLineRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    var line = '';
    final moves = Wrap(
      children: [
        for (final (index, move) in widget.moves.indexed)
          LineMoveToken(
            // Another line under the pointer, as the engine thinks on, is not
            // what it was pointed at.
            key: ValueKey(line += ' ${move.san}'),
            label: move.label,
            san: move.san,
            height: widget.height,
            onHover: (anchor) => widget.onHover(index, anchor),
            onLeave: widget.onLeave,
            onTap: () => widget.onTap(index),
          ),
      ],
    );
    final score = Text(
      widget.score,
      style: monoText.copyWith(color: scheme.onSurface),
      maxLines: 1,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant, width: 0.5),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: widget.inset),
          SizedBox(
            width: widget.scoreWidth * textScaleOf(context),
            height: widget.height,
            child: Align(
              alignment: widget.scoreAlignment,
              child: switch (widget.scoreTip) {
                final tip? => Tooltip(message: tip, child: score),
                null => score,
              },
            ),
          ),
          Expanded(
            child: SizedBox(
              height: widget.height * (_expanded ? engineExpandedRows : 1),
              child: _expanded
                  ? SingleChildScrollView(child: moves)
                  : ClipRect(child: moves),
            ),
          ),
          _chevron(),
        ],
      ),
    );
  }

  Widget _chevron() {
    final long = _expanded || widget.moves.length > 1;
    return SizedBox(
      width: widget.height,
      height: widget.height,
      child: long
          ? IconButton(
              tooltip: _expanded ? 'Collapse line' : 'Show full line',
              icon: Icon(
                _expanded ? AppIcons.showLess : AppIcons.showMore,
                size: IconSize.menu,
              ),
              padding: EdgeInsets.zero,
              onPressed: () {
                if (!mounted) return;
                widget.onLeave();
                setState(() => _expanded = !_expanded);
              },
            )
          : null,
    );
  }
}
