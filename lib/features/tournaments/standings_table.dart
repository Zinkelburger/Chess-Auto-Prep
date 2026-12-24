import 'package:flutter/material.dart';

import '../../chess/tournament/result.dart';
import '../../chess/tournament/standings.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/theme.dart';

/// The crosstable: a row per engine in the order they finished, and with
/// three or more a column for each opponent, numbered by the rows as on
/// any tournament's wall chart. Two engines have no such columns: each
/// one's score is its score against the other.
///
/// A table wider than the page scrolls sideways under a bar that says so.
class TournamentStandingsTable extends StatefulWidget {
  const TournamentStandingsTable({
    super.key,
    required this.tournament,
    this.statistics = false,
  });

  final Tournament tournament;

  /// Whether draw rate, Elo, likelihood of superiority and tie-break show.
  final bool statistics;

  @override
  State<TournamentStandingsTable> createState() => _TableState();
}

class _TableState extends State<TournamentStandingsTable> {
  final _sideways = ScrollController();

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.tournament.standings;
    if (rows.every((r) => r.score.played == 0)) {
      return const ListMessage('No games finished yet.', inset: 0);
    }
    final theme = Theme.of(context);
    final opponents = rows.length > 2;
    return Scrollbar(
      controller: _sideways,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _sideways,
        scrollDirection: Axis.horizontal,
        // The room the bar takes, so that it lies over no row.
        padding: const EdgeInsets.only(bottom: Space.m),
        child: DataTable(
          horizontalMargin: 0,
          columnSpacing: Space.xl,
          headingRowHeight: rowExtent(context, listRowHeight),
          dataRowMinHeight: rowExtent(context, listRowHeight),
          dataRowMaxHeight: rowExtent(
            context,
            opponents ? twoLineRowHeight : listRowHeight,
          ),
          headingTextStyle: theme.textTheme.labelSmall,
          dataTextStyle: monoText.copyWith(color: theme.colorScheme.onSurface),
          columns: [
            const DataColumn(label: Text('#'), numeric: true),
            const DataColumn(label: Text('Engine')),
            for (final name in ['Score', 'W', 'D', 'L'])
              DataColumn(label: Text(name), numeric: true),
            if (widget.statistics) ..._statisticHeadings,
            if (opponents)
              for (final (at, row) in rows.indexed)
                _heading('${at + 1}', 'Against ${row.name}'),
          ],
          rows: [
            for (final (at, row) in rows.indexed) _row(theme, at, row, rows),
          ],
        ),
      ),
    );
  }

  static final _statisticHeadings = [
    _heading('Draw %', 'Draws divided by completed games.'),
    _heading(
      'Elo ±',
      'Score-implied Elo difference and approximate 95% interval half-width. Assumes independent games; small or all-draw samples can understate uncertainty.',
    ),
    _heading(
      'LOS',
      'Normal approximation from wins minus losses. Draws carry no directional evidence.',
    ),
    _heading(
      'SB',
      'Sonneborn–Berger: opponents’ total scores, weighted by the points scored against them.',
    ),
  ];

  static DataColumn _heading(String name, String help) => DataColumn(
    label: Tooltip(message: help, child: Text(name)),
    numeric: true,
  );

  DataRow _row(
    ThemeData theme,
    int at,
    TournamentStanding row,
    List<TournamentStanding> rows,
  ) {
    final s = row.score;
    final none = Text(
      '–',
      style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
    );
    return DataRow(
      cells: [
        DataCell(Text('${at + 1}')),
        DataCell(Text(row.name, style: theme.textTheme.bodyMedium)),
        for (final value in [s.label, s.wins, s.draws, s.losses])
          DataCell(Text('$value')),
        if (widget.statistics) ...[
          DataCell(
            s.played == 0
                ? none
                : Text('${(100 * s.draws / s.played).toStringAsFixed(1)}%'),
          ),
          DataCell(
            s.elo == null
                ? none
                : Text(
                    '${s.elo!.toStringAsFixed(0)} ±${s.margin!.toStringAsFixed(0)}',
                  ),
          ),
          DataCell(Text('${(100 * s.superiority).toStringAsFixed(1)}%')),
          DataCell(Text(row.sonnebornBerger.toStringAsFixed(2))),
        ],
        if (rows.length > 2)
          for (final opponent in rows)
            DataCell(
              row.seat == opponent.seat
                  ? none
                  : _pair(theme, row.opponents[opponent.seat]),
            ),
      ],
    );
  }

  /// One pairing: the score over its wins, draws and losses.
  Widget _pair(ThemeData theme, MatchScore score) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(score.label),
      Text(
        '+${score.wins} =${score.draws} −${score.losses}',
        style: theme.textTheme.labelSmall,
      ),
    ],
  );
}
