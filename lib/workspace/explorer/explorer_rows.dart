import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/explorer_answer.dart';
import '../../chess/pgn/game_summary.dart' show shownResult;
import '../../chess/pgn/shown_names.dart';
import '../../ui/list_row.dart';
import '../../ui/longest_fit.dart';
import '../../ui/move_notation.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../board/preview_target.dart';
import '../book/book_mark.dart';
import '../book/book_moves.dart';
import 'explorer.dart' show ExplorerRow;

/// One row of a table of moves: the move, its games, the bar at its capped width,
/// then the tick or the room for one, so every row's columns start and end in
/// one place.
/// A pane too narrow for a bar worth reading shows [count] in place of the
/// [games], for the bar to have the room; a still narrower one leaves the bar
/// out.
class ExplorerColumns extends StatelessWidget {
  const ExplorerColumns({
    super.key,
    required this.move,
    required this.games,
    required this.bar,
    this.count,
    this.tick,
    this.tickWidth = IconSize.menu,
  });

  final Widget move;
  final Widget games;

  /// The least of [games] worth reading: how many, without their share.
  final Widget? count;
  final Widget bar;
  final Widget? tick;
  final double tickWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Every column has room for its words at the player's text size.
      final scale = textScaleOf(context);
      final barred = box.maxWidth >= explorerBarBreak * scale;
      final short = barred && box.maxWidth < explorerShareBreak * scale
          ? count
          : null;
      return Row(
        children: [
          const SizedBox(width: Space.m),
          if (barred)
            SizedBox(width: explorerMoveWidth * scale, child: move)
          else
            Expanded(child: move),
          SizedBox(
            width:
                (short == null ? explorerGamesWidth : explorerCountWidth) *
                scale,
            child: short ?? games,
          ),
          SizedBox(width: barred ? Space.m : Space.xs),
          if (barred) ...[
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: explorerBarMaxWidth * scale,
                ),
                // As wide with no games to draw, so the ticks stay in line.
                child: SizedBox(width: double.infinity, child: bar),
              ),
            ),
            const SizedBox(width: Space.s),
          ],
          SizedBox(width: tickWidth, child: tick),
          SizedBox(width: barred ? Space.m : Space.xs),
        ],
      );
    },
  );
}

/// How the games went, as lila draws it: White's wins, the draws and
/// Black's wins side by side, each as wide as its share, with the share
/// written in every part wide enough to hold it.
class ResultBar extends StatelessWidget {
  const ResultBar({
    super.key,
    required this.white,
    required this.draws,
    required this.black,
  });

  final int white;
  final int draws;
  final int black;

  @override
  Widget build(BuildContext context) {
    final total = white + draws + black;
    if (total == 0) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(Space.xs / 2),
      child: SizedBox(
        height: explorerBarHeight * textScaleOf(context),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _part(white, total, resultBarWhite, resultBarWhiteInk),
            _part(draws, total, resultBarDraw, resultBarDrawInk),
            _part(black, total, resultBarBlack, resultBarBlackInk),
          ],
        ),
      ),
    );
  }

  Widget _part(int count, int total, Color search, Color ink) {
    if (count == 0) return const SizedBox.shrink();
    final share = count / total;
    final label = '${(share * 100).round()}%';
    final style = resultBarText.copyWith(color: ink);
    return Expanded(
      flex: (share * 1000).round().clamp(1, 1000),
      child: ColoredBox(
        color: search,
        child: LayoutBuilder(
          builder: (context, constraints) =>
              _fits(label, style, context, constraints.maxWidth)
              ? Center(child: Text(label, style: style, maxLines: 1))
              : const SizedBox.expand(),
        ),
      ),
    );
  }

  /// Whether [label] fits in [width] with a little room either side.
  static bool _fits(
    String label,
    TextStyle style,
    BuildContext context,
    double width,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final fits = painter.width + Space.xs <= width;
    painter.dispose();
    return fits;
  }
}

/// The column names over the rows, in the rows' own widths.
class ExplorerHeader extends StatelessWidget {
  const ExplorerHeader({super.key, this.markGaps = false});

  /// As [ExplorerMoveRow.gap].
  final bool markGaps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    return RowLine(
      child: SizedBox(
        height: explorerHeaderHeight,
        child: ExplorerColumns(
          move: Text('Move', style: style),
          games: Text('Games', style: style, textAlign: TextAlign.right),
          count: Text('Games', style: style, textAlign: TextAlign.right),
          bar: Tooltip(
            message: 'How the games ended: White won, drawn, Black won',
            child: LongestFit(
              choices: const ['White / Draw / Black', 'W / D / B'],
              style: style,
            ),
          ),
          tickWidth: markGaps ? explorerGapWidth : IconSize.menu,
        ),
      ),
    );
  }
}

/// One move of the table: the move, its games and share, and how they went.
/// Clicking it is [onTap]; resting on it is [onHover]. A move of the book the
/// database does not list has a dash where its games would be.
class ExplorerMoveRow extends StatelessWidget {
  const ExplorerMoveRow({
    super.key,
    required this.row,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
    this.book,
    this.gap,
  });

  final ExplorerRow row;

  /// In a table that marks the replies the book should answer and does not
  /// (`gap`, the word Replies has for it), whether this is one; null in any
  /// other.
  final bool? gap;

  /// The book's move this is, which marks it.
  final BookMove? book;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: PreviewTarget(
        onHover: onHover,
        onLeave: onLeave,
        onTap: onTap,
        child: RowLine(
          child: SizedBox(
            height: replyRowHeight,
            child: ExplorerColumns(
              move: _move(context, scheme),
              games: _games(scheme, share: true),
              count: _games(scheme, share: false),
              bar: ResultBar(
                white: row.white,
                draws: row.draws,
                black: row.black,
              ),
              tick: switch (book) {
                final book? => BookMark(book),
                null when gap ?? false => const _GapMark(),
                null => null,
              },
              tickWidth: gap == null ? IconSize.menu : explorerGapWidth,
            ),
          ),
        ),
      ),
    );
  }

  Widget _games(ColorScheme scheme, {required bool share}) {
    final count = row.games == 0 ? '–' : formatGameCount(row.games);
    final whole = row.games == 0 ? count : '$count · ${row.share}';
    final words = Text(
      share ? whole : count,
      textAlign: TextAlign.right,
      style: monoText.copyWith(color: scheme.onSurfaceVariant),
    );
    return share ? words : Tooltip(message: whole, child: words);
  }

  /// The move alone: every row would carry the same number.
  Widget _move(BuildContext context, ColorScheme scheme) => Text(
    displaySan(context, row.san),
    style: monoText.copyWith(color: scheme.onSurface),
    overflow: TextOverflow.ellipsis,
  );
}

class _GapMark extends StatelessWidget {
  const _GapMark();

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Your book has no answer to this move',
    child: Text('gap', style: Theme.of(context).textTheme.labelSmall),
  );
}

/// The `Σ` row: every game at the position, however it went on.
class ExplorerTotals extends StatelessWidget {
  const ExplorerTotals({super.key, required this.answer});

  final ExplorerAnswer answer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total =
        answer.whiteTotal +
        answer.drawTotal +
        answer.blackTotal +
        answer.undecidedTotal;
    final games = Text(
      formatGameCount(total),
      textAlign: TextAlign.right,
      style: monoText.copyWith(color: scheme.onSurfaceVariant),
    );
    return RowLine(
      child: SizedBox(
        height: replyRowHeight,
        child: ExplorerColumns(
          move: Text(
            'Σ',
            style: monoText.copyWith(color: scheme.onSurfaceVariant),
          ),
          games: games,
          count: games,
          bar: ResultBar(
            white: answer.whiteTotal,
            draws: answer.drawTotal,
            black: answer.blackTotal,
          ),
        ),
      ),
    );
  }
}

/// One game the explorer lists: the players by surname with their ratings when
/// known, how it ended and when; the whole of the names on hover. Clicking it
/// opens the game.
class ExplorerGameRow extends StatelessWidget {
  const ExplorerGameRow({
    super.key,
    required this.game,
    required this.names,
    this.fetching = false,
    this.against,
    required this.onTap,
  });

  final ExplorerGame game;

  /// What the players of the list this is in are called there.
  final PlayerNames names;

  /// In a list of one player's games, the side of who they played, which is
  /// all the row then names.
  final Side? against;

  /// The game is being fetched to open; said where its year is.
  final bool fetching;
  final VoidCallback? onTap;

  String _player(String name, int? elo) => elo == null ? name : '$name ($elo)';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall;
    final (white, black) = names.pairing(game.white, game.black);
    return ListRow(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message:
                  '${names.spoken(game.white)} – ${names.spoken(game.black)}',
              child: Text(
                switch (against) {
                  Side.white => _player(white, game.whiteElo),
                  Side.black => _player(black, game.blackElo),
                  null =>
                    '${_player(white, game.whiteElo)} – '
                        '${_player(black, game.blackElo)}',
                },
                style: muted,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: Space.m),
          Text(
            shownResult(game.result),
            style: monoText.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: Space.m),
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: explorerGamesWidth / 2 * textScaleOf(context),
            ),
            child: Text(
              fetching ? 'Fetching…' : '${game.year ?? ''}',
              style: muted,
              textAlign: TextAlign.right,
              maxLines: 1,
              softWrap: false,
            ),
          ),
        ],
      ),
    );
  }
}

/// What the players of [games] are called in their list.
PlayerNames namesIn(List<ExplorerGame> games) => PlayerNames([
  for (final game in games) ...[game.white, game.black],
]);
