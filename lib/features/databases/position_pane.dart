import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/board/board_view.dart';
import '../../workspace/explorer/opening_names.dart';
import 'position_board.dart';

/// The page's board: the position searched for, or a game found. Moves are
/// played on it to search from there. Under it on one line are the arrows
/// that walk its moves, the opening it is in and the way back to the start;
/// the other ways to set a position are in the Board menu.
class PositionPane extends StatelessWidget {
  const PositionPane({super.key, required this.board, required this.openings});

  final PositionBoard board;
  final OpeningNames openings;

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
        SizedBox(
          height: navRowHeight,
          child: Row(
            children: [
              for (final (icon, tooltip, run) in _arrows(line))
                ToolButton(icon: icon, tooltip: tooltip, onPressed: run),
              const SizedBox(width: Space.s),
              Expanded(child: _opening(line)),
              ToolButton(
                icon: AppIcons.again,
                tooltip: 'Starting position',
                onPressed: line.fen == startLine.fen && board.game == null
                    ? null
                    : () => board.put(startLine),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<(IconData, String, VoidCallback?)> _arrows(BoardLine line) {
    final started = line.at > 0;
    final ended = line.at == line.moves.length;
    return [
      (
        AppIcons.first,
        AppKey.start.tip('Start'),
        started ? board.toStart : null,
      ),
      (AppIcons.previous, AppKey.back.tip('Back'), started ? board.back : null),
      (
        AppIcons.next,
        AppKey.forward.tip('Forward'),
        ended ? null : board.forward,
      ),
      (AppIcons.last, AppKey.end.tip('End'), ended ? null : board.toEnd),
    ];
  }

  Widget _opening(BoardLine line) => ListenableBuilder(
    listenable: openings,
    builder: (context, _) {
      final name =
          openings.book.deepestIn([
            line.root,
            for (final move in line.moves.take(line.at)) move.fen,
          ])?.label ??
          '';
      return Tooltip(
        message: name,
        child: Text(
          name,
          key: const ValueKey('position-opening'),
          style: Theme.of(context).textTheme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    },
  );
}
