import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../chess/tournament/result.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/pane_header.dart';
import '../../ui/progress_line.dart';
import '../../ui/search_field.dart';
import '../../ui/theme.dart';
import 'tournament_run.dart';

class TournamentHistory extends StatefulWidget {
  const TournamentHistory({super.key, required this.run});
  final TournamentRun run;
  @override
  State<TournamentHistory> createState() => _HistoryState();
}

class _HistoryState extends State<TournamentHistory> {
  late final _search = TextEditingController(text: widget.run.search);
  String get _query => widget.run.search;
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = widget.run.history
        .where(
          (t) =>
              '${t.config.name} ${t.config.json['openingLabel'] ?? ''} ${t.config.engines.map((e) => e.name).join(' ')}'
                  .toLowerCase()
                  .contains(_query.toLowerCase()),
        )
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(Space.s),
          child: SearchField(
            controller: _search,
            hint: 'Name, engine or opening',
            onChanged: (value) => setState(() => widget.run.search = value),
          ),
        ),
        Expanded(
          child: ListView.builder(
            key: const PageStorageKey('tournaments'),
            // The message is the list's one row, so a long search scrolls.
            itemCount: max(history.length, 1),
            itemBuilder: (context, i) {
              if (history.isEmpty) {
                return ListMessage(
                  _query.isEmpty
                      ? 'No tournaments yet.'
                      : 'Nothing matches "$_query".',
                  inset: Space.m,
                );
              }
              final t = history[i];
              final group = _dateGroup(t);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (i == 0 || group != _dateGroup(history[i - 1]))
                    SectionLabel(group),
                  ListRow(
                    selected: widget.run.selected?.id == t.id,
                    height: twoLineRowHeight,
                    onTap: () => widget.run.select(t),
                    child: _words(context, t),
                  ),
                  if (widget.run.plays(t) && t.config.gameCount > 0)
                    ProgressLine(value: t.games.length / t.config.gameCount),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// The run's name over what came of it: the scores once it is over, how
  /// far it got when it did not play all its games.
  Widget _words(BuildContext context, Tournament t) {
    final progress = tournamentProgress(widget.run, t);
    return Tooltip(
      message: '${t.config.name}\n$progress\n${_scores(t)}',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t.config.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            widget.run.statusOf(t) == 'completed' ? _scores(t) : progress,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// How far [t] got: `Stopped · 4/10 games`.
String tournamentProgress(TournamentRun run, Tournament t) {
  final status = run.statusOf(t);
  return '${status[0].toUpperCase()}${status.substring(1)} · '
      '${t.games.length}/${t.config.gameCount} games';
}

String _scores(Tournament t) => t.standings
    .map((r) => '${r.name} ${r.score.points.toStringAsFixed(1)}')
    .join(' · ');
String _dateGroup(Tournament t) {
  final created = DateTime.tryParse('${t.json['createdAt']}')?.toLocal();
  if (created == null) return 'Unknown date';
  final now = DateTime.now();
  final day = DateTime(created.year, created.month, created.day);
  final today = DateTime(now.year, now.month, now.day);
  if (day == today) return 'Today';
  if (day == DateTime(now.year, now.month, now.day - 1)) return 'Yesterday';
  return DateFormat('MMMM yyyy', 'en_US').format(created);
}
