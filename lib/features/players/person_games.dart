import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_field.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/list_sizes.dart';
import '../../ui/longest_fit.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/relative_time.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'player_analysis.dart';
import 'player_lookup.dart';
import 'players.dart';

/// Where the player's games stand, on one line: how many and from when, or
/// how many of them the search and the filters keep; what is read or
/// downloaded while it is, with the way to stop it; and their prep study at
/// its end. The accounts, the exact time and what was left out are on hover,
/// and what went wrong is under it.
class GamesLine extends StatelessWidget {
  const GamesLine({
    super.key,
    required this.analysis,
    required this.onDownload,
    required this.onStudy,
  });

  final PlayerAnalysis analysis;

  /// Gets their games; null for someone with no account to get them from.
  final VoidCallback? onDownload;
  final VoidCallback onStudy;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final words = _words();
    return Padding(
      padding: const EdgeInsets.only(left: Space.m, right: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: rowExtent(context, listRowHeight),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: analysis.busy ? words.first : _facts(),
                    child: LongestFit(choices: words, style: style),
                  ),
                ),
                // One place for both, so nothing moves as a read ends.
                SizedBox.square(dimension: columnButtonSize, child: _button()),
                const SizedBox(width: Space.xs),
                ColumnAction(
                  label: 'Prep study',
                  tooltip: 'Open your study on this player',
                  onPressed: onStudy,
                ),
              ],
            ),
          ),
          ProgressLine(active: analysis.busy),
          if (analysis.error case final error?) _Failed(analysis, error),
          for (final warning in analysis.warnings) ProblemLine(warning),
        ],
      ),
    );
  }

  Widget? _button() {
    if (analysis.busy) {
      return ToolButton(
        icon: AppIcons.close,
        tooltip: 'Cancel',
        extent: const Size.square(columnButtonSize),
        onPressed: analysis.cancel,
      );
    }
    return onDownload == null
        ? null
        : ToolButton(
            icon: AppIcons.download,
            tooltip: 'Get games',
            extent: const Size.square(columnButtonSize),
            onPressed: analysis.deletingPlayer ? null : onDownload,
          );
  }

  static String _games(int n) => n == 1 ? '1 game' : '$n games';

  /// The longest that fits is said.
  List<String> _words() {
    if (analysis.busy) return [analysis.status ?? ''];
    final corpus = analysis.corpus;
    if (corpus == null) return const [''];
    final all = corpus.games.length;
    if (all == 0) {
      return [
        corpus.unmatched == 0
            ? 'No games yet'
            : '0 of ${_games(corpus.unmatched)}',
      ];
    }
    if (analysis.narrowed) {
      final of = corpus.games.where((g) => g.side == analysis.side).length;
      final kept = '${analysis.gameIndexes.length} of $of';
      return ['$kept games', kept];
    }
    return [
      if (analysis.fetched case final at?) '${_games(all)} · ${dayOf(at)}',
      _games(all),
    ];
  }

  String _facts() {
    final corpus = analysis.corpus;
    return [
      if (analysis.player case final player?)
        for (final a in player.accounts) '${a.site.label} ${a.username}',
      if (analysis.fetched case final at?) 'Downloaded ${momentOf(at)}',
      if (corpus != null && corpus.unmatched > 0)
        '${_games(corpus.unmatched)} of other people left out',
      if (corpus != null && corpus.unread > 0)
        '${_games(corpus.unread)} unreadable or not standard chess',
    ].join('\n');
  }
}

class _Failed extends StatelessWidget {
  const _Failed(this.analysis, this.error);

  final PlayerAnalysis analysis;
  final String error;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ProblemLine(error),
      Wrap(
        spacing: Space.s,
        children: [
          OutlinedButton(
            onPressed: analysis.busy ? null : analysis.retry,
            child: const Text('Try again'),
          ),
          if (analysis.errorDetail case final detail?)
            TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Problem details'),
                  content: SingleChildScrollView(child: SelectableText(detail)),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('Details'),
            ),
        ],
      ),
    ],
  );
}

/// The ways to get games of a player who has none, the likeliest one filled.
class NoGames extends StatelessWidget {
  const NoGames({
    super.key,
    required this.player,
    required this.onDownload,
    required this.onAccounts,
    required this.onEdit,
    required this.onImport,
    required this.onMasterGames,
  });

  final Player player;
  final VoidCallback onDownload;

  /// Shows the accounts found for them.
  final VoidCallback onAccounts;

  /// Adds an account to them.
  final VoidCallback onEdit;
  final VoidCallback onImport, onMasterGames;

  @override
  Widget build(BuildContext context) {
    final account = player.accounts.isNotEmpty
        ? (label: 'Get games', icon: AppIcons.download, run: onDownload)
        : suggestedAccounts(player) != null
        ? (label: 'Suggested accounts', icon: null, run: onAccounts)
        : (label: 'Add account', icon: AppIcons.add, run: onEdit);
    final master = (
      label: 'Add master games',
      icon: AppIcons.add,
      run: onMasterGames,
    );
    // Someone with a FIDE ID and nothing online is likelier to be in there.
    final masterFirst =
        fideIdOf(player.fields['fide_id']) != null &&
        account.label == 'Add account';
    final ways = [
      if (masterFirst) master,
      account,
      (label: 'Add PGN', icon: AppIcons.open, run: onImport),
      if (!masterFirst) master,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
      child: Wrap(
        spacing: Space.s,
        runSpacing: Space.s,
        children: [
          for (final (i, way) in ways.indexed)
            i == 0
                ? FilledButton.icon(
                    onPressed: way.run,
                    icon: _symbol(way.icon),
                    label: Text(way.label),
                  )
                : OutlinedButton.icon(
                    onPressed: way.run,
                    icon: _symbol(way.icon),
                    label: Text(way.label),
                  ),
        ],
      ),
    );
  }

  static Widget? _symbol(IconData? icon) =>
      icon == null ? null : Icon(icon, size: IconSize.action);
}

/// Asked where a linked file has games and none that name the player: who of
/// the people in it they are. The name chosen is kept with the player and
/// the games are read again; if they are none of them, the file is unlinked.
class WhoIsIt extends StatelessWidget {
  const WhoIsIt({
    super.key,
    required this.player,
    required this.players,
    required this.strangers,
  });

  final Player player;
  final Players players;
  final ({List<String> files, List<(String, int)> names}) strangers;

  /// How many names stand under the question; any other can be typed.
  static const _shown = 5;

  void _choose(String name) {
    if (name.trim().isEmpty) return;
    final now = players.withId(player.id) ?? player;
    unawaited(
      players.save(now.withStrings('aliases', [name.trim()]), expected: now),
    );
  }

  void _none() {
    final now = players.withId(player.id) ?? player;
    unawaited(
      players.save(
        now.withoutStrings('pgn_files', strangers.files),
        expected: now,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final free = !players.busy && !players.needsRetry;
    final files = strangers.files.map(p.basename).join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListMessage('Who is ${player.name} in these games?', inset: Space.m),
        for (final (name, games) in strangers.names.take(_shown)) ...[
          const Divider(height: 1),
          ListRow(
            onTap: free ? () => _choose(name) : null,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: bodySmallInk(theme),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                RowFact(games == 1 ? '1 game' : '$games games'),
              ],
            ),
          ),
        ],
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
          child: ChoiceField(
            text: '',
            hint: 'Another name',
            options: [for (final (name, _) in strangers.names) name],
            enabled: free,
            onSubmitted: _choose,
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Tooltip(
            message: 'Unlink $files. The file stays where it is.',
            child: TextButton(
              onPressed: free ? _none : null,
              child: const Text('None of them'),
            ),
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}
