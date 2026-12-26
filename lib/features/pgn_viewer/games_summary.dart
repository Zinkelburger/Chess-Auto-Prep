import 'package:flutter/material.dart';

import '../../chess/game_filter.dart';
import '../../chess/pgn/game_order.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart' show wordsWidth;
import '../../ui/list_row.dart' show rowExtent;
import '../../ui/list_sizes.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/explorer/file_filter.dart';
import 'pgn_viewer.dart';

/// Under the open file's name: how many games are listed (`827 games`, or
/// `13 of 827` while the search or the filter narrows them, the filter with
/// the way back to all of them), in what order when it is not the file's, and
/// how the followed player did in them (`+4 =5 −4  50%`), with how many are
/// theirs when not all of them are (`50% in 13`). It follows the search and
/// the filter, so it answers how they do in whatever is asked for.
///
/// One small line, whatever it says, so nothing under it moves. A column too
/// narrow for it all leaves out the order, then the score's parts, all of it
/// on hover.
class GamesSummary extends StatelessWidget {
  const GamesSummary({super.key, required this.viewer, required this.filter});

  final PgnViewer viewer;
  final FileFilter filter;

  String get _count {
    if (filter.busy) return 'Filtering…';
    final listed = viewer.visible.length;
    if (filter.narrowing || viewer.query.trim().isNotEmpty) {
      return '$listed of ${viewer.games.length}';
    }
    return listed == 1 ? '1 game' : '$listed games';
  }

  @override
  Widget build(BuildContext context) {
    final count = _count;
    final order = viewer.sort == GameOrder.fileOrder
        ? null
        : viewer.sort.label.toLowerCase();
    final score = viewer.followedScore;
    final style = Theme.of(context).textTheme.labelSmall;
    return SizedBox(
      height: rowExtent(context, smallLineHeight),
      child: LayoutBuilder(
        builder: (context, room) {
          double wide(String words, TextStyle? style) =>
              wordsWidth(context, words, style);
          final clear = filter.narrowing ? columnButtonSize : 0.0;
          final least = wide(count, style) + clear;
          double scoring(String? words) =>
              words == null ? 0.0 : wide(words, style) + Space.s;
          final scores = score == null || score.percent == null
              ? const <String>[]
              : score.said(of: viewer.visible.length);
          final said =
              scores
                  .where((words) => least + scoring(words) <= room.maxWidth)
                  .firstOrNull ??
              scores.lastOrNull;
          final scored = scoring(said);
          final ordered = order == null ? '' : ' · $order';
          return Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Tooltip(
                        message: '$count$ordered',
                        child: Text(
                          least + scored + wide(ordered, style) <= room.maxWidth
                              ? '$count$ordered'
                              : count,
                          style: style,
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
                        extent: const Size(columnButtonSize, smallLineHeight),
                        onPressed: () => filter.apply(GameFilter.none),
                      ),
                  ],
                ),
              ),
              if (said != null)
                Tooltip(
                  message:
                      '${viewer.followed} played ${score!.games} of the '
                      'games listed: won ${score.wins}, drew ${score.draws}, '
                      'lost ${score.losses}',
                  child: Text(
                    said,
                    key: const ValueKey('followed-score'),
                    style: style,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

extension on PlayerScore {
  /// The score in fewer and fewer words, of a list of [of] games.
  List<String> said({required int of}) {
    final points = '$percent%';
    final theirs = games == of ? '' : ' in $games';
    return [
      '+$wins =$draws −$losses  $points$theirs',
      '$points$theirs',
      points,
    ];
  }
}
