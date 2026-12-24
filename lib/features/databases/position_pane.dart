import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/list_row.dart' show rowExtent;
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/board/board_view.dart';
import '../../workspace/explorer/opening_names.dart';
import 'position_board.dart';

/// The page's board: the position searched for, or a game found. Moves are
/// played on it to search from there; under it the arrows that walk its
/// line, the ways to set another position, and the opening it is in.
class PositionPane extends StatelessWidget {
  const PositionPane({
    super.key,
    required this.board,
    required this.openings,
    required this.onEdit,
    required this.onTakeBoard,
  });

  final PositionBoard board;
  final OpeningNames openings;
  final VoidCallback onEdit;
  final VoidCallback? onTakeBoard;

  /// The height of what is under the board.
  static double chrome(BuildContext context) =>
      navRowHeight + rowExtent(context, explorerHeaderHeight);

  @override
  Widget build(BuildContext context) {
    final line = board.line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BoardView(
          fen: line.fen,
          lastMove: line.last?.uci,
          orientation: board.orientation,
          onMove: board.play,
          pointed: board.pointed,
        ),
        SizedBox(height: navRowHeight, child: _buttons(line)),
        SizedBox(
          height: rowExtent(context, explorerHeaderHeight),
          child: ListenableBuilder(
            listenable: openings,
            builder: (context, _) => Text(
              openings.book.deepestIn([
                    line.root,
                    for (final move in line.moves.take(line.at)) move.fen,
                  ])?.label ??
                  '',
              key: const ValueKey('position-opening'),
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buttons(BoardLine line) {
    final started = line.at > 0;
    final ended = line.at == line.moves.length;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final (icon, tooltip, run) in [
          (
            AppIcons.first,
            AppKey.start.tip('Start'),
            started ? board.toStart : null,
          ),
          (
            AppIcons.previous,
            AppKey.back.tip('Back'),
            started ? board.back : null,
          ),
          (
            AppIcons.next,
            AppKey.forward.tip('Forward'),
            ended ? null : board.forward,
          ),
          (AppIcons.last, AppKey.end.tip('End'), ended ? null : board.toEnd),
          (AppIcons.flip, AppKey.flip.tip('Flip board'), board.flip),
          (AppIcons.position, 'Edit position…', onEdit),
          (AppIcons.moment, 'Position from the open board', onTakeBoard),
          (
            AppIcons.again,
            'Starting position',
            line.fen == startLine.fen && board.game == null
                ? null
                : () => board.put(startLine),
          ),
        ])
          Flexible(
            child: ToolButton(icon: icon, tooltip: tooltip, onPressed: run),
          ),
      ],
    );
  }
}
