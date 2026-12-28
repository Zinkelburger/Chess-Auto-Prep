import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/pgn/game_summary.dart' show shownResult;
import '../../chess/pgn/shown_names.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_row.dart';
import '../../ui/longest_fit.dart';
import '../../ui/move_notation.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import 'player_analysis.dart';
import 'player_games.dart';
import 'player_hunt.dart';

/// Whether [width] has a column for the score beside the evaluations: larger
/// text in a narrow list needs the room for the moves, and the score is on
/// hover there.
bool _scored(double width, double scale, {required bool evals}) =>
    !evals ||
    width -
            (positionGamesWidth + positionScoreWidth + positionEvalWidth) *
                scale >=
        positionMovesLeast * scale;

/// The names over the positions table, which are also how it is sorted:
/// Games puts the most played first, Score the worst score and then, pressed
/// again, the best. Eval is there once an engine pass has scored positions.
class PositionsHeader extends StatelessWidget {
  const PositionsHeader({super.key, required this.analysis});

  final PlayerAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final order = analysis.order;
    final byScore =
        order == PositionOrder.lowScore || order == PositionOrder.highScore;
    final scale = textScaleOf(context);
    final evals = analysis.evals.isNotEmpty;
    return Container(
      height: searchHeaderHeight * scale,
      padding: const EdgeInsets.symmetric(horizontal: Space.m),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            Expanded(
              child: Text(
                'Moves',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            SizedBox(
              width: positionGamesWidth * scale,
              child: _Sorter(
                label: 'Games',
                tooltip: 'Most played first',
                active: order == PositionOrder.frequent,
                onTap: () => analysis.configure(order: PositionOrder.frequent),
              ),
            ),
            if (_scored(box.maxWidth, scale, evals: evals))
              SizedBox(
                width: positionScoreWidth * scale,
                child: _Sorter(
                  label: 'Score',
                  tooltip: order == PositionOrder.lowScore
                      ? 'Best score first'
                      : 'Worst score first',
                  active: byScore,
                  ascending: order == PositionOrder.lowScore,
                  onTap: () => analysis.configure(
                    order: order == PositionOrder.lowScore
                        ? PositionOrder.highScore
                        : PositionOrder.lowScore,
                  ),
                ),
              ),
            if (evals)
              SizedBox(
                width: positionEvalWidth * scale,
                child: _Sorter(
                  label: 'Eval',
                  tooltip: 'Worst engine evaluation first',
                  active: order == PositionOrder.badEval,
                  onTap: () => analysis.configure(order: PositionOrder.badEval),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A column's name as the way to sort by it: bright with an arrow while the
/// table is sorted by it.
class _Sorter extends StatelessWidget {
  const _Sorter({
    required this.label,
    required this.tooltip,
    required this.active,
    required this.onTap,
    this.ascending = false,
  });

  final String label;
  final String tooltip;
  final bool active;
  final bool ascending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = active
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (active)
              Icon(
                ascending ? AppIcons.sortAscending : AppIcons.sortDescending,
                size: IconSize.sort,
                color: ink,
              ),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(color: ink),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One position the player reached: the moves to it, on a second line when
/// the column needs one, how many games had it and how they scored from it,
/// and the engine's score once a pass gave any. The wins, draws and losses,
/// and all of a longer line, are on hover.
class PositionRow extends StatelessWidget {
  const PositionRow({
    super.key,
    required this.position,
    required this.evals,
    required this.onOpen,
  });

  final PlayerPosition position;

  /// The engine's packed scores from the player's side, by position; none
  /// before a pass, and then there is no column for them.
  final Map<String, int> evals;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final at = position;
    final score = at.score;
    final moves = [
      for (final moves in at.shortLabels) displaySan(context, moves),
    ];
    final scale = textScaleOf(context);
    Widget number(double width, String words, {bool muted = false}) => SizedBox(
      width: width * scale,
      child: Text(
        words,
        style: monoText.copyWith(
          color: muted ? scheme.onSurfaceVariant : scheme.onSurface,
        ),
        textAlign: TextAlign.end,
        maxLines: 1,
        softWrap: false,
      ),
    );
    final percent = score == null ? '–' : '${(score * 100).round()}%';
    return ListRow(
      onTap: onOpen,
      // As tall as the moves.
      height: null,
      padding: const EdgeInsets.symmetric(
        horizontal: Space.m,
        vertical: Space.xs,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final scored = _scored(box.maxWidth, scale, evals: evals.isNotEmpty);
          return ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: rowExtent(context, listRowHeight) - 2 * Space.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: [
                      moves.first,
                      [
                        '+${at.wins} =${at.draws} −${at.losses}',
                        if (!scored) percent,
                        if (at.unknown > 0) '${at.unknown} unfinished',
                      ].join(' · '),
                    ].join('\n'),
                    child: LongestFit(
                      lines: 2,
                      choices: [for (final line in moves) unbrokenMoves(line)],
                      style: monoText.copyWith(color: scheme.onSurface),
                    ),
                  ),
                ),
                number(positionGamesWidth, '${at.count}', muted: true),
                if (scored) number(positionScoreWidth, percent),
                if (evals.isNotEmpty)
                  switch (evals[at.key]) {
                    final eval? => number(
                      positionEvalWidth,
                      scoreFromPacked(eval).text,
                    ),
                    null => number(positionEvalWidth, '–', muted: true),
                  },
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One of the player's games: who it was against, by surname, the opening
/// and how it ended. The whole name, when and where are on hover.
class PlayerGameRow extends StatelessWidget {
  const PlayerGameRow({
    super.key,
    required this.game,
    required this.names,
    required this.onOpen,
  });

  final AnalyzedGame game;
  final PlayerNames names;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final opponent = game.tag(game.side == Side.white ? 'Black' : 'White');
    final muted = monoText.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final where = [
      game.date,
      game.tag('Event'),
    ].where((word) => word.isNotEmpty && word != '?').join(' · ');
    return ListRow(
      onTap: onOpen,
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: [
                if (opponent.isNotEmpty) names.spoken(opponent),
                if (where.isNotEmpty) where,
              ].join('\n'),
              child: Text(
                opponent.isEmpty ? 'Unknown opponent' : names.short(opponent),
                style: bodySmallInk(theme),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          for (final word in [game.tag('ECO'), shownResult(game.result)])
            if (word.isNotEmpty && word != '?') ...[
              const SizedBox(width: Space.m),
              Text(word, style: muted),
            ],
        ],
      ),
    );
  }
}
