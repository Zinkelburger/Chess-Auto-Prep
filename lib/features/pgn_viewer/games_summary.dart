import 'package:flutter/material.dart';

import '../../chess/game_filter.dart';
import '../../chess/pgn/game_order.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_sizes.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/explorer/file_filter.dart';
import 'pgn_viewer.dart';

/// Under the open file's name: how many games are listed (`827 games`, or
/// `13 of 827` with the way back to all of them while the filter narrows), in
/// what order when it is not the file's, and how the followed player did in
/// them (`+4 =5 −4  50%`). It follows the search and the filter, so it
/// answers how they do in whatever is asked for.
///
/// One line, whatever it says, so nothing under it moves. A column too narrow
/// for it all leaves out the order, then the score's parts, all of it on
/// hover.
class GamesSummary extends StatelessWidget {
  const GamesSummary({super.key, required this.viewer, required this.filter});

  final PgnViewer viewer;
  final FileFilter filter;

  String get _count {
    if (filter.narrowing) {
      return filter.busy ? 'Filtering…' : '${filter.kept} of ${filter.total}';
    }
    final listed = viewer.visible.length;
    return listed == 1 ? '1 game' : '$listed games';
  }

  @override
  Widget build(BuildContext context) {
    final count = _count;
    final order = viewer.sort == GameOrder.fileOrder
        ? null
        : viewer.sort.label.toLowerCase();
    final score = viewer.followedScore;
    return SummaryLine(
      summary: LayoutBuilder(
        builder: (context, room) {
          double wide(String words, TextStyle? style) =>
              _widthOf(context, words, style);
          final ink = DefaultTextStyle.of(context).style;
          final clear = filter.narrowing ? columnButtonSize : 0.0;
          final whole = score?.percent == null ? null : score!.whole;
          final least = wide(count, ink) + clear;
          final scored = whole == null
              ? 0.0
              : wide(whole, resultBarText) + Space.s;
          final ordered = order == null ? '' : ' · $order';
          return Row(
            children: [
              Flexible(
                child: Tooltip(
                  message: '$count$ordered',
                  child: Text(
                    least + scored + wide(ordered, ink) <= room.maxWidth
                        ? '$count$ordered'
                        : count,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (filter.narrowing)
                ToolButton(
                  icon: AppIcons.close,
                  tooltip: 'Clear filters',
                  size: IconSize.menu,
                  extent: const Size.square(columnButtonSize),
                  onPressed: () => filter.apply(GameFilter.none),
                ),
              if (whole != null) ...[
                const Spacer(),
                Tooltip(
                  message:
                      '${viewer.followed} won ${score!.wins}, drew '
                      '${score.draws}, lost ${score.losses} of the games '
                      'listed',
                  child: Text(
                    least + scored <= room.maxWidth ? whole : score.points,
                    key: const ValueKey('followed-score'),
                    style: resultBarText.copyWith(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  static double _widthOf(BuildContext context, String words, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: words, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble() + 1;
  }
}

extension on PlayerScore {
  String get points => '$percent%';
  String get whole => '+$wins =$draws −$losses  $points';
}
