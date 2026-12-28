import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/generation/draft_lines.dart' show scoreText;
import '../../chess/generation/eval.dart';
import '../../chess/generation/search_node.dart';
import '../../chess/generation/sources.dart' show RepliesFrom;
import '../../chess/generation/trap_scent.dart';
import '../../chess/generation/traps.dart'
    show trapMinLossCp, trapMinShare, trapRepliesAt;
import '../../chess/opponent_model.dart';
import '../../engines/engine_line.dart' show Centipawns;
import '../../ui/list_row.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import '../board/preview_target.dart';

/// What the side a search was made for scores after a move, from 0 to 1; not
/// [searched] while that search has only the engine's word for the move. Null
/// [score] is a line that ends at the move with nothing to score it by.
typedef SideValue = ({double? score, bool searched});

/// The reply a move of ours meets most often, how often and who says so, as a
/// row's own share is told, and whether it is a trap by [trapRepliesAt]'s
/// rule.
typedef LikelyReply = ({
  MoveRef move,
  double share,
  RepliesFrom? from,
  bool trap,
});

/// One move of the Expectimax table: what White scores after it when White is
/// the prepared side, what Black scores when Black is, and what the engine
/// says.
final class SearchRow {
  const SearchRow({
    required this.move,
    required this.after,
    required this.engineCp,
    this.share,
    this.shareFrom,
    this.white,
    this.black,
    this.trapLossCp,
    this.reply,
    this.below = noTraps,
  });

  final MoveRef move;

  /// The position the move reaches.
  final Fen after;

  /// How often the move is expected, where a search modelled the side
  /// that plays it.
  final double? share;

  /// Who gave [share], where a database of games was the opponent: its
  /// games, or Maia where it had too few. Null where Maia alone was, or
  /// the tree was saved before this was kept.
  final RepliesFrom? shareFrom;

  /// The move's value in the search made for White, and in the one made
  /// for Black; null where that search does not hold the move.
  final SideValue? white;
  final SideValue? black;

  /// The engine's verdict on [after] from White's side, in the search's
  /// packed centipawns; null where nothing has scored it.
  final int? engineCp;

  /// What the reply throws away against the opponent's best, where it is a
  /// trap for the board's side by [trapRepliesAt]'s rule; null otherwise.
  final int? trapLossCp;

  /// What the opponent plays most after a move of ours; null after theirs,
  /// and where the search has not asked.
  final LikelyReply? reply;

  /// The traps in the lines after the move, in the search made for the
  /// board's side: which row is worth following.
  final TrapScent below;

  bool get trap => trapLossCp != null;

  SideValue? valueFor(Side side) => side == Side.white ? white : black;
}

/// The moves at one position, from the search made for [side] ([mine]) and
/// the one made for the other side ([other]); either may be missing, or not
/// expanded here. The moves [mine] holds come first, in its order — ours
/// best first, theirs most played first — then the ones only [other] holds.
List<SearchRow> searchRows({
  required Side side,
  SearchNode? mine,
  SearchNode? other,
}) {
  final rows = <String, SearchRow>{};
  for (final (prepared, node) in [(side, mine), (side.opposite, other)]) {
    final white = prepared == Side.white;
    final from = node is OpponentNode ? node.repliesFrom : null;
    // What a move of ours must beat for a reply to it to be a trap.
    final best = prepared == side && node is OurNode
        ? node.candidates
              .map((c) => c.evalForUs.cp)
              .reduce((a, b) => a > b ? a : b)
        : null;
    for (final (move, child, share, trap) in _movesOf(node)) {
      final valued = child is! HorizonNode || child.evaluated;
      final SideValue worth = (
        score: valued ? child.valuation.value : null,
        searched: child is! FrontierNode,
      );
      final cp = child.evalForUs.cp;
      final scored = child.evaluated ? (white ? cp : -cp) : null;
      final held = rows[move.uci];
      rows[move.uci] = SearchRow(
        move: move,
        after: child.fen,
        // Trees of different runs may hold two scores for one position:
        // White's is shown, whichever way the board is turned.
        engineCp: white ? scored ?? held?.engineCp : held?.engineCp ?? scored,
        share: held?.share ?? share,
        shareFrom: held?.share != null ? held?.shareFrom : from,
        white: white ? worth : held?.white,
        black: white ? held?.black : worth,
        trapLossCp: held?.trapLossCp ?? (prepared == side ? trap : null),
        reply: prepared == side ? _replyTo(child) : held?.reply,
        below: prepared == side
            ? trapsBelow(
                child,
                bestBefore: best,
                given: best == null ? 0 : best - cp,
              )
            : held?.below ?? noTraps,
      );
    }
  }
  return rows.values.toList();
}

/// The reply [node] meets most often, when it is the opponent's to answer.
LikelyReply? _replyTo(SearchNode node) {
  if (node is! OpponentNode || node.replies.isEmpty) return null;
  final reply = likeliestReply(node.replies);
  return (
    move: reply.move,
    share: reply.probability,
    from: node.repliesFrom,
    trap: trapRepliesAt(node).any((t) => t.$1.move.uci == reply.move.uci),
  );
}

/// The moves under [node] in table order, each with where it leads, its
/// share when it is a reply, and what it throws away when it is a trap.
List<(MoveRef, SearchNode, double?, int?)> _movesOf(SearchNode? node) {
  switch (node) {
    case OurNode(:final candidates):
      return [for (final c in candidates) (c.move, c.child, null, null)];
    case OpponentNode(:final replies):
      final traps = {
        for (final (reply, loss) in trapRepliesAt(node)) reply.move.uci: loss,
      };
      final sorted = [...replies]
        ..sort((a, b) => b.probability.compareTo(a.probability));
      return [
        for (final r in sorted)
          (r.move, r.child, r.probability, traps[r.move.uci]),
      ];
    default:
      return const [];
  }
}

/// The Expectimax table: a row a move, with how often players make it or, at
/// our move, the reply it meets most, what each side in [sides] scores after
/// it, and the engine's verdict from White's side. Clicking a row plays the
/// move; resting on it reports where, for the floated board.
///
/// Every row and the header keep one height, and the columns their widths.
/// A pane too narrow for all of them leaves out the reply, then the engine,
/// which has a pane of its own; never how often a move is played. A column
/// no row has anything for is left out. A move with traps in the lines after
/// it says how many beside its name.
class SearchTable extends StatelessWidget {
  const SearchTable({
    super.key,
    required this.rows,
    required this.ours,
    required this.side,
    required this.sides,
    required this.engineDepthAt,
    this.scoredBy = 'Engine',
    required this.onHover,
    required this.onLeave,
    required this.onPlay,
    this.shareTip,
    this.valueTip,
    this.model = OpponentModel.maia,
  });

  final List<SearchRow> rows;

  /// Whether the side at the bottom of the board is the one to move.
  final bool ours;

  /// The side at the bottom of the board, whose share of the points the
  /// engine's number is said as on hover.
  final Side side;

  /// The sides a search was made for, a column each: both, or the one the
  /// mainline book is for.
  final List<Side> sides;

  /// The depth the engine scored a position at, when this session knows.
  final int? Function(Fen after) engineDepthAt;

  /// Who gave the last column's scores: the engine, or ChessDB in a mainline
  /// book.
  final String scoredBy;
  final void Function(SearchRow row, Rect anchor) onHover;
  final VoidCallback onLeave;
  final ValueChanged<SearchRow> onPlay;

  /// What a share's tooltip says about who gave it ([repliesFromTip]).
  final String Function(RepliesFrom from)? shareTip;

  /// The model that stood in where a database had too few games.
  final OpponentModel model;

  /// What the one `Score` column is, where only one side was searched.
  final String? valueTip;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      // At our own moves a search made for one side holds no share.
      final played = rows.any((row) => row.share != null);
      // The columns grow with the text, so what fits is asked in its size.
      final room =
          (size.maxWidth - 2 * Space.m) /
              MediaQuery.textScalerOf(context).scale(1) -
          sides.length * searchValueWidth;
      // One rule for both turns, so the engine does not come and go as the
      // board is walked.
      final wide =
          room >= searchMoveWidth + searchShareWidth + searchValueWidth;
      final replies =
          rows.any((row) => row.reply != null) &&
          room >=
              searchMoveTrapsWidth +
                  (played ? searchShareWidth : 0) +
                  searchReplyWidth +
                  searchValueWidth;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            ours: ours,
            sides: sides,
            wide: wide,
            played: played,
            replies: replies,
            valueTip: valueTip,
            scoredBy: scoredBy,
          ),
          if (rows.any(
            (row) =>
                played && row.shareFrom == RepliesFrom.maia ||
                replies && row.reply?.from == RepliesFrom.maia,
          ))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Text(
                '~ Estimated by ${model.label} where database games are sparse.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemExtent: searchRowHeight,
              itemBuilder: (context, index) {
                final row = rows[index];
                return _RowView(
                  key: ValueKey(row.move.uci),
                  row: row,
                  side: side,
                  sides: sides,
                  played: played,
                  replies: replies,
                  engine: wide,
                  engineDepth: engineDepthAt(row.after),
                  shareTip: switch (row.shareFrom) {
                    final from? => shareTip?.call(from),
                    null => null,
                  },
                  onHover: (anchor) => onHover(row, anchor),
                  onLeave: onLeave,
                  onTap: () => onPlay(row),
                );
              },
            ),
          ),
        ],
      );
    },
  );
}

/// A number's cell: one line, right-aligned, never wrapped, as wide as
/// [width] at the text's size.
class _Cell extends StatelessWidget {
  const _Cell(this.text, {required this.width, required this.style});

  final String text;
  final double width;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: MediaQuery.textScalerOf(context).scale(width),
    child: Text(
      text,
      style: style,
      textAlign: TextAlign.right,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
    ),
  );
}

/// The column names over the rows.
class _Header extends StatelessWidget {
  const _Header({
    required this.ours,
    required this.sides,
    required this.wide,
    required this.played,
    required this.replies,
    required this.scoredBy,
    this.valueTip,
  });

  final bool ours;
  final List<Side> sides;

  /// Whether the pane has room for the engine, and so for the move column's
  /// long name.
  final bool wide;
  final bool played;
  final bool replies;
  final String scoredBy;
  final String? valueTip;

  /// What a side's column holds, in the header's tooltip.
  static String sideTip(Side side) {
    final (prepared, modelled) = side == Side.white
        ? ('White', 'Black')
        : ('Black', 'White');
    return 'What $prepared scores: $prepared plays its best moves, $modelled '
        'replies the way players do.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    return SizedBox(
      height: searchHeaderHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: ours
                    ? 'Click a move to play it'
                    : '? marks a trap: a reply played in at least '
                          '${(trapMinShare * 100).round()}% of games that '
                          'loses ${(trapMinLossCp / 100).toStringAsFixed(1)} '
                          'or more against their best',
                child: Text(
                  switch ((ours, wide)) {
                    (true, true) => 'Your move',
                    (false, true) => 'Their reply',
                    (true, false) => 'Move',
                    (false, false) => 'Reply',
                  },
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (played) _Cell('Played', width: searchShareWidth, style: style),
            if (replies)
              Tooltip(
                message:
                    'The reply players make most after each move, and how '
                    'often',
                child: _Cell(
                  'They play',
                  width: searchReplyWidth,
                  style: style,
                ),
              ),
            // One side searched is one column.
            if (sides case [_])
              switch (valueTip) {
                final tip? => Tooltip(
                  message: tip,
                  child: _Cell('Score', width: searchValueWidth, style: style),
                ),
                null => _Cell('Score', width: searchValueWidth, style: style),
              }
            else
              for (final side in sides)
                Tooltip(
                  message: sideTip(side),
                  child: _Cell(
                    side == Side.white ? 'White' : 'Black',
                    width: searchValueWidth,
                    style: style,
                  ),
                ),
            if (wide)
              Tooltip(
                message: 'The evaluation of the move, from White\'s side',
                child: _Cell(scoredBy, width: searchValueWidth, style: style),
              ),
          ],
        ),
      ),
    );
  }
}

class _RowView extends StatelessWidget {
  const _RowView({
    super.key,
    required this.row,
    required this.side,
    required this.sides,
    required this.played,
    required this.replies,
    required this.engine,
    required this.engineDepth,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
    this.shareTip,
  });

  final SearchRow row;
  final Side side;
  final List<Side> sides;
  final bool played;
  final bool replies;
  final bool engine;
  final int? engineDepth;
  final String? shareTip;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onTap;

  /// The share, marked `~` where Maia stood in for the database; the
  /// tooltip says who gave it.
  Widget _shareCell(double? share, TextStyle style) {
    // A share the search does not hold is a muted dash, never a blank.
    final cell = _Cell(
      share == null ? '–' : _shareText(share, row.shareFrom),
      width: searchShareWidth,
      style: style,
    );
    final tip = shareTip;
    return share == null || tip == null
        ? cell
        : Tooltip(message: tip, child: cell);
  }

  /// The reply the move meets most, a trap's marked `?` as in its own row,
  /// and how often; a muted dash where the search has not asked. A long move
  /// gives way to the number, and resting on it says it whole.
  Widget _reply(BuildContext context, TextStyle style) {
    final reply = row.reply;
    if (reply == null) return _Cell('–', width: searchReplyWidth, style: style);
    final (:move, :share, :from, :trap) = reply;
    final san = displaySan(context, '${move.san}${trap ? '?' : ''}');
    final often = _shareText(share, from);
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(searchReplyWidth),
      child: Tooltip(
        message: '$san $often',
        child: Padding(
          padding: const EdgeInsets.only(left: Space.xs),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  san,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Space.xs),
              Text(often, style: style, maxLines: 1, softWrap: false),
            ],
          ),
        ),
      ),
    );
  }

  /// The move, a trap's marked `?` and saying on hover what it costs, then
  /// how many traps wait in the lines after it.
  Widget _move(BuildContext context, TextStyle style) {
    final text = Text(
      displaySan(context, row.trap ? '${row.move.san}?' : row.move.san),
      style: style,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
    );
    final loss = row.trapLossCp;
    final played = row.share == null ? '' : 'Played ${_percent(row.share!)}, ';
    final move = loss == null
        ? text
        : Tooltip(
            message:
                'Trap: ${played}loses ${(loss / 100).toStringAsFixed(1)} '
                'against their best',
            child: text,
          );
    final traps = row.below.traps;
    if (traps == 0) return Align(alignment: Alignment.centerLeft, child: move);
    return Row(
      children: [
        move,
        const SizedBox(width: Space.s),
        Flexible(
          child: Tooltip(
            message: trapsBelowTip(row.below),
            child: Text(
              traps == 1 ? '1 trap' : '$traps traps',
              style: Theme.of(context).textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }

  /// The engine's number as the score beside it is written, so the two can
  /// be compared, and its depth.
  ///
  /// Example: `+0.73 is 43.3% for Black. Depth 22`.
  String _engineTip(int cp) {
    final white = side == Side.white;
    final share = scoreText(expectedScore(Eval(white ? cp : -cp)));
    final depth = engineDepth == null
        ? 'Depth unknown (saved or database result)'
        : 'Depth $engineDepth';
    return '${_engineText(cp)} is $share for ${white ? 'White' : 'Black'}. '
        '$depth';
  }

  /// A number nobody has given: a dash, never a level score.
  Widget _unscored(TextStyle style) => Tooltip(
    message: 'Nothing has scored this move',
    child: _Cell('–', width: searchValueWidth, style: style),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = monoText.copyWith(color: scheme.onSurface);
    final muted = monoText.copyWith(color: scheme.onSurfaceVariant);
    final share = row.share;
    return PreviewTarget(
      onHover: onHover,
      onLeave: onLeave,
      onTap: onTap,
      child: RowLine(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Row(
            children: [
              Expanded(child: _move(context, ink)),
              if (played) _shareCell(share, muted),
              if (replies) _reply(context, muted),
              for (final side in sides)
                switch (row.valueFor(side)) {
                  null => Tooltip(
                    message:
                        'Not among the moves the search for '
                        '${side == Side.white ? 'White' : 'Black'} looked at',
                    child: _Cell('–', width: searchValueWidth, style: muted),
                  ),
                  // An unexpanded move is worth only what the engine says;
                  // the search's own value is not in yet.
                  (searched: false, score: _) => Tooltip(
                    message: 'The search has not looked past this move yet',
                    child: _Cell('…', width: searchValueWidth, style: muted),
                  ),
                  (score: null, searched: true) => _unscored(muted),
                  (:final score?, searched: true) => _Cell(
                    scoreText(score),
                    width: searchValueWidth,
                    style: ink,
                  ),
                },
              if (engine)
                switch (row.engineCp) {
                  null => _unscored(muted),
                  final cp => Tooltip(
                    message: _engineTip(cp),
                    child: _Cell(
                      _engineText(cp),
                      width: searchValueWidth,
                      style: muted,
                    ),
                  ),
                },
            ],
          ),
        ),
      ),
    );
  }
}

/// The engine's verdict from White's side, as the engine pane writes one;
/// a mate the search found is `#`.
String _engineText(int cp) {
  if (cp.abs() >= mateSaturationCp) return cp > 0 ? '+#' : '-#';
  return Centipawns(cp).text;
}

/// [share], marked `~` where the model stood in for a database.
String _shareText(double share, RepliesFrom? from) =>
    '${from == RepliesFrom.maia ? '~' : ''}${_percent(share)}';

String _percent(double share) {
  final percent = (share * 100).round();
  return percent < 1 ? '<1%' : '$percent%';
}

/// What a row's trap count means, for its tooltip.
///
/// Example: `2 traps in the lines after this move. The likeliest comes up
/// in 1 of 12 games from here.`
String trapsBelowTip(TrapScent below) {
  final count = below.traps == 1 ? '1 trap' : '${below.traps} traps';
  final onceIn = below.likeliest <= 0 ? 0 : (1 / below.likeliest).round();
  final often = onceIn <= 1
      ? 'nearly every game'
      : onceIn > 9999
      ? 'very few games'
      : '1 of $onceIn games';
  return '$count in the lines after this move. '
      'The likeliest comes up in $often from here.';
}

/// What the one score column of a search made for [side] holds.
String searchScoreTip(Side side) => _Header.sideTip(side);

/// [searchScoreTip] of a mainline book, whose moves are ChessDB's.
String bookScoreTip(Side side) {
  final (prepared, other) = side == Side.white
      ? ('White', 'Black')
      : ('Black', 'White');
  return 'What $prepared scores: $prepared plays the chapter\'s move or '
      'ChessDB\'s best, $other replies the way masters do.';
}

/// Who gave a share, for its tooltip: the [database]'s games, or [model]
/// at [elo] where the database had fewer than [fallbackUnder] games.
///
/// Example: `Maia 2200; Lichess masters has under 10 games here`.
String repliesFromTip(
  RepliesFrom from, {
  required String database,
  required int elo,
  required int? fallbackUnder,
  OpponentModel model = OpponentModel.maia,
}) => switch (from) {
  RepliesFrom.games => 'From $database',
  RepliesFrom.maia =>
    '${model.at(elo)}; $database has under ${fallbackUnder ?? 1} games here',
};
