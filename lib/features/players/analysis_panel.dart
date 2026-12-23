import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/players/download_range.dart';
import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/pane_header.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/row_actions.dart';
import '../../ui/search_field.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import 'analysis_filters.dart';
import 'analysis_rows.dart';
import 'download_dialog.dart';
import 'findings_view.dart';
import 'person_about.dart';
import 'person_actions.dart';
import 'person_header.dart';
import 'player_analysis.dart';
import 'player_games.dart';
import 'player_hunt.dart';
import 'players.dart';
import 'players_problem.dart';

/// The column of the person open in Players: the way back to the list, who
/// they are and what is known of them, where their games stand, the colour
/// they are looked at from, then the search and the filters over the three
/// lists they narrow — positions, games and the engine's findings. A row
/// clicked opens its game on the board.
///
/// Everything under the name scrolls as one, so opening a fold in a short
/// window never squeezes the list away; the colour and the list switch stay
/// in view at the top of it.
class AnalysisPanel extends StatefulWidget {
  const AnalysisPanel({
    super.key,
    required this.players,
    required this.analysis,
    required this.hunt,
    required this.person,
    required this.onOpen,
    required this.onStep,
    required this.onImport,
    required this.onMasterGames,
    required this.onDownload,
    required this.onBack,
    required this.trailing,
  });
  final Players players;
  final PlayerAnalysis analysis;
  final PlayerHunt hunt;
  final PersonActions person;
  final void Function(int game, PlayerPosition? at) onOpen;

  /// Opens another player of the group.
  final ValueChanged<Player> onStep;
  final VoidCallback onImport;

  /// Back to the list, as it was left.
  final VoidCallback onBack;

  /// Asks which of the master games are the player's and adds them.
  final ValueChanged<BuildContext> onMasterGames;
  final void Function(PlayerDownloadRange range) onDownload;
  final Widget trailing;
  @override
  State<AnalysisPanel> createState() => _AnalysisPanelState();
}

class _AnalysisPanelState extends State<AnalysisPanel>
    with ListeningState<AnalysisPanel> {
  late final _search = TextEditingController(text: widget.analysis.query);
  bool _aboutOpen = false;
  bool _filtersOpen = false;

  /// Whether the findings list shows the ones put aside instead.
  bool _showDismissed = false;

  PlayerAnalysis get owner => widget.analysis;

  @override
  Listenable listenableOf(AnalysisPanel widget) => widget.analysis;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Another player chosen clears the search; the box says so.
  @override
  void changed() {
    if (owner.query.isEmpty && _search.text.isNotEmpty) _search.clear();
  }

  Future<void> _getGames(Player player) async {
    final range = await downloadRange(context, player);
    if (range != null && mounted) widget.onDownload(range);
  }

  void _toggleAbout() {
    if (mounted) setState(() => _aboutOpen = !_aboutOpen);
  }

  void _toggleFilters() {
    if (mounted) setState(() => _filtersOpen = !_filtersOpen);
  }

  void _dismissedShown(bool shown) {
    if (mounted) setState(() => _showDismissed = shown);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      owner,
      widget.players,
      widget.hunt,
      widget.person.saved,
    ]),
    builder: (context, _) {
      final player = owner.player;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PersonNavigation(
            players: widget.players,
            openId: player?.id,
            onBack: widget.onBack,
            onStep: widget.onStep,
            trailing: widget.trailing,
          ),
          if (player != null) PersonTitle(player: player, menu: _menu(player)),
          if (widget.players.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: PlayersProblem(widget.players),
            ),
          Expanded(
            child: player == null
                ? _nobody()
                : CustomScrollView(slivers: _person(player)),
          ),
        ],
      );
    },
  );

  /// Until the directory is read there is nobody to show yet; whoever was
  /// open last comes up once it is.
  Widget _nobody() => widget.players.error == null
      ? const ListMessage.loading('Reading players…')
      : const SizedBox.shrink();

  /// What is seldom done to the person, with the ways to get their games.
  Widget _menu(Player player) => RowActions(
    tooltip: 'Player actions',
    children: widget.person.openMenu(
      context,
      player,
      games: [
        // Only a player with an account has games to download.
        if (player.accounts.isNotEmpty)
          rowAction(
            'Get games…',
            () => unawaited(_getGames(player)),
            busy: owner.busy || owner.deletingPlayer,
            icon: AppIcons.download,
          ),
        rowAction(
          'Add PGN…',
          widget.onImport,
          busy: owner.busy,
          icon: AppIcons.open,
        ),
        rowAction(
          'Add master games…',
          () => widget.onMasterGames(context),
          busy: owner.busy,
          icon: AppIcons.add,
        ),
        rowAction(
          'Refresh',
          () => unawaited(owner.select(player)),
          busy: owner.busy,
          icon: AppIcons.refresh,
        ),
      ],
    ),
  );

  List<Widget> _person(Player player) {
    final corpus = owner.corpus;
    return [
      SliverToBoxAdapter(
        child: PersonPrep(player: player, person: widget.person),
      ),
      SliverToBoxAdapter(
        child: PersonAbout(
          player: player,
          person: widget.person,
          open: _aboutOpen,
          onToggle: _toggleAbout,
        ),
      ),
      SliverToBoxAdapter(child: _Status(analysis: owner)),
      if (corpus != null && corpus.games.isEmpty)
        SliverToBoxAdapter(
          child: _NoGames(
            canDownload: player.accounts.isNotEmpty,
            onDownload: () => unawaited(_getGames(player)),
            onImport: widget.onImport,
            onMasterGames: () => widget.onMasterGames(context),
          ),
        )
      // The controls are there while the games are read, so the lists come
      // up under them without moving anything.
      else if (corpus != null || owner.busy)
        ..._lists(player),
    ];
  }

  List<Widget> _lists(Player player) {
    final shown = owner.gameIndexes;
    return [
      _pinned(
        Segments<Side>(
          segments: const [
            ButtonSegment(value: Side.white, label: Text('As White')),
            ButtonSegment(value: Side.black, label: Text('As Black')),
          ],
          selected: owner.side,
          narrow: true,
          onChanged: (v) => owner.setSide(v),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: SearchField(
            controller: _search,
            hint: 'Search games',
            onChanged: owner.search,
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: _GameCount(
          games: owner.corpus == null ? null : shown.length,
          filters: AnalysisFilters.active(owner),
          filtersOpen: _filtersOpen,
          onFilters: _toggleFilters,
        ),
      ),
      if (_filtersOpen)
        SliverToBoxAdapter(child: AnalysisFilters(analysis: owner)),
      _pinned(
        Segments<PlayerList>(
          segments: const [
            ButtonSegment(value: PlayerList.openings, label: Text('Positions')),
            ButtonSegment(value: PlayerList.games, label: Text('Games')),
            ButtonSegment(
              value: PlayerList.weaknesses,
              label: Text('Findings'),
            ),
          ],
          selected: owner.list,
          narrow: true,
          onChanged: (v) => owner.configure(list: v),
        ),
      ),
      if (owner.corpus != null)
        ...switch (owner.list) {
          PlayerList.openings => _positions(),
          PlayerList.games => _games(shown),
          PlayerList.weaknesses => _findings(player),
        },
    ];
  }

  /// A choice that stays at the top of the column while the lists scroll
  /// under it.
  Widget _pinned(Widget choice) => SliverPersistentHeader(
    pinned: true,
    delegate: _PinnedChoice(
      choice,
      color: Theme.of(context).colorScheme.surface,
      height: rowExtent(context, pinnedChoiceHeight),
    ),
  );
}

extension on _AnalysisPanelState {
  List<Widget> _positions() {
    final positions = owner.positions.take(100).toList();
    final unranked =
        owner.order == PositionOrder.badEval && owner.evals.isEmpty;
    return [
      SliverToBoxAdapter(child: PositionsHeader(analysis: owner)),
      if (unranked)
        SliverToBoxAdapter(
          child: ListMessage(
            'No position has an engine evaluation yet.',
            action: TextButton(
              onPressed: () => owner.configure(list: PlayerList.weaknesses),
              child: const Text('Run engine analysis to rank evaluations'),
            ),
          ),
        )
      else if (positions.isEmpty)
        const SliverToBoxAdapter(
          child: ListMessage(
            'No positions match. Try the other colour or loosen the filters.',
          ),
        )
      else
        SliverList.builder(
          itemCount: positions.length,
          itemBuilder: (context, i) => PositionRow(
            position: positions[i],
            eval: owner.evals[positions[i].key],
            onOpen: () => widget.onOpen(positions[i].games.first, positions[i]),
          ),
        ),
    ];
  }

  List<Widget> _games(List<int> indexes) => [
    if (indexes.isEmpty)
      const SliverToBoxAdapter(
        child: ListMessage(
          'No games match. Try the other colour or loosen the filters.',
        ),
      )
    else
      SliverFixedExtentList.builder(
        itemExtent: rowExtent(context, twoLineRowHeight),
        itemCount: indexes.length,
        itemBuilder: (context, i) => PlayerGameRow(
          game: owner.corpus!.games[indexes[i]],
          onOpen: () => widget.onOpen(indexes[i], null),
        ),
      ),
  ];

  List<Widget> _findings(Player player) {
    final hunt = widget.hunt;
    final aside = widget.players.dismissedFindings(player.id);
    final shown = [
      for (final f in hunt.findings)
        if (aside.contains(f.key) == _showDismissed) f,
    ];
    return [
      SliverToBoxAdapter(
        child: EngineRun(
          analysis: owner,
          hunt: hunt,
          dismissed: hunt.findings.where((f) => aside.contains(f.key)).length,
          showDismissed: _showDismissed,
          onShowDismissed: _dismissedShown,
        ),
      ),
      SliverList.builder(
        itemCount: shown.length,
        itemBuilder: (context, i) => FindingRow(
          finding: shown[i],
          dismissed: _showDismissed,
          onOpen: () =>
              widget.onOpen(shown[i].position.games.first, shown[i].position),
          onToggle: widget.players.busy
              ? null
              : () => unawaited(
                  _showDismissed
                      ? widget.players.restoreFinding(player.id, shown[i].key)
                      : widget.players.dismissFinding(player.id, shown[i].key),
                ),
        ),
      ),
    ];
  }
}

/// Where the player's games stand: how many and how fresh, what is being
/// read or downloaded with the way to stop it, and anything that went wrong.
class _Status extends StatelessWidget {
  const _Status({required this.analysis});

  final PlayerAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = analysis.status;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The same room whatever it says and with Cancel or without, so
          // the end of a read does not move the lists.
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: rowExtent(context, listRowHeight),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(status ?? '', style: theme.textTheme.labelSmall),
                ),
                ClipRect(
                  child: Align(
                    widthFactor: analysis.busy ? 1 : 0,
                    child: Visibility.maintain(
                      visible: analysis.busy,
                      child: TextButton(
                        onPressed: analysis.busy ? analysis.cancel : null,
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ProgressLine(active: analysis.busy),
          if (analysis.error case final error?) ...[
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
                        content: SingleChildScrollView(
                          child: SelectableText(detail),
                        ),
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
          for (final warning in analysis.warnings) ProblemLine(warning),
        ],
      ),
    );
  }
}

/// A player with no games yet: the ways to get some.
class _NoGames extends StatelessWidget {
  const _NoGames({
    required this.canDownload,
    required this.onDownload,
    required this.onImport,
    required this.onMasterGames,
  });

  /// Whether the player has an account to download from.
  final bool canDownload;
  final VoidCallback onDownload;
  final VoidCallback onImport, onMasterGames;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Space.m),
    child: Wrap(
      spacing: Space.s,
      runSpacing: Space.s,
      children: [
        if (canDownload)
          FilledButton.icon(
            onPressed: onDownload,
            icon: const Icon(AppIcons.download, size: IconSize.action),
            label: const Text('Get games…'),
          ),
        if (canDownload)
          OutlinedButton.icon(
            onPressed: onImport,
            icon: const Icon(AppIcons.open, size: IconSize.action),
            label: const Text('Add PGN…'),
          )
        else
          FilledButton.icon(
            onPressed: onImport,
            icon: const Icon(AppIcons.open, size: IconSize.action),
            label: const Text('Add PGN…'),
          ),
        OutlinedButton.icon(
          onPressed: onMasterGames,
          icon: const Icon(AppIcons.add, size: IconSize.action),
          label: const Text('Add master games…'),
        ),
      ],
    ),
  );
}

/// How many games the colour, the search and the filters let through, with
/// the way to the filters beside it.
class _GameCount extends StatelessWidget {
  const _GameCount({
    required this.games,
    required this.filters,
    required this.filtersOpen,
    required this.onFilters,
  });

  /// Null until the games are read.
  final int? games;

  /// How many filters are on.
  final int filters;
  final bool filtersOpen;
  final VoidCallback onFilters;

  @override
  Widget build(BuildContext context) => CountLine(
    games == null ? '' : '$games ${games == 1 ? 'game' : 'games'}',
    action: TextButton.icon(
      onPressed: onFilters,
      icon: Icon(
        filtersOpen ? AppIcons.showLess : AppIcons.showMore,
        size: IconSize.action,
      ),
      iconAlignment: IconAlignment.end,
      label: Text(filters == 0 ? 'Filters' : 'Filters ($filters)'),
    ),
  );
}

/// One of the column's choices, held at its top while the lists pass under.
class _PinnedChoice extends SliverPersistentHeaderDelegate {
  const _PinnedChoice(this.choice, {required this.color, required this.height});

  final Widget choice;

  /// The column's own colour, so the rows pass under the choice unseen.
  final Color color;

  /// Taller at a larger text size, so the words still fit.
  final double height;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      // Exactly the height the header says it has: a pinned header whose
      // child is shorter than its extent is laid out wrongly.
      SizedBox(
        height: maxExtent,
        child: ColoredBox(
          color: color,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [choice],
            ),
          ),
        ),
      );

  @override
  bool shouldRebuild(_PinnedChoice old) =>
      old.choice != choice || old.color != color || old.height != height;
}
