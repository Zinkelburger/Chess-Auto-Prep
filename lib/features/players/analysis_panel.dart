import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/players/download_range.dart';
import '../../chess/players/player.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import 'analysis_filters.dart';
import 'analysis_rows.dart';
import 'download_dialog.dart';
import 'findings_view.dart';
import 'person_actions.dart';
import 'person_games.dart';
import 'person_header.dart';
import 'player_analysis.dart';
import 'player_dialogs.dart';
import 'player_games.dart';
import 'player_hunt.dart';
import 'players.dart';
import 'players_problem.dart';

/// The column of the person open in Players: the way back to the list, who
/// they are, where their games stand, the colour they are looked at from and
/// which of the three lists shows — positions, games or the engine's
/// findings — then the search and the filters that narrow it. A row clicked
/// opens its game on the board. What is known of them is the About tab's.
///
/// Everything under the name scrolls as one, so opening the filters in a
/// short window never squeezes the list away; the colour and the list switch
/// stay in view at the top of it.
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
    required this.onAbout,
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

  /// Shows what is known of them, with the accounts suggested for them.
  final VoidCallback onAbout;

  /// Asks which of the master games are the player's and adds them.
  final ValueChanged<BuildContext> onMasterGames;
  final void Function(PlayerDownloadRange range) onDownload;
  @override
  State<AnalysisPanel> createState() => _AnalysisPanelState();
}

class _AnalysisPanelState extends State<AnalysisPanel>
    with ListeningState<AnalysisPanel> {
  late final _search = TextEditingController(text: widget.analysis.query);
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

  void _toggleFilters() {
    if (mounted) setState(() => _filtersOpen = !_filtersOpen);
  }

  void _dismissedShown(bool shown) {
    if (mounted) setState(() => _showDismissed = shown);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([owner, widget.players, widget.hunt]),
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
          ),
          if (player != null) _title(player),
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

  Widget _title(Player player) => PersonTitle(
    player: player,
    onEdit: widget.players.busy ? null : () => _edit(player),
  );

  void _edit(Player player) =>
      unawaited(editPlayer(context, widget.players, player: player));

  List<Widget> _person(Player player) {
    final corpus = owner.corpus;
    final strangers = corpus?.strangers;
    return [
      SliverToBoxAdapter(
        child: GamesLine(
          analysis: owner,
          onDownload: player.accounts.isEmpty
              ? null
              : () => unawaited(_getGames(player)),
          onStudy: () => widget.person.onStudy(player),
        ),
      ),
      if (strangers != null && strangers.names.isNotEmpty && !owner.busy)
        SliverToBoxAdapter(
          child: WhoIsIt(
            player: player,
            players: widget.players,
            strangers: strangers,
          ),
        ),
      if (corpus != null && corpus.games.isEmpty)
        SliverToBoxAdapter(
          child: corpus.unmatched > 0 || owner.busy
              ? null
              : NoGames(
                  player: player,
                  onDownload: () => unawaited(_getGames(player)),
                  onAccounts: widget.onAbout,
                  onEdit: () => _edit(player),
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
    final filters = AnalysisFilters.active(owner);
    return [
      _pinned(
        Segments<Side>(
          segments: [
            for (final (side, name) in const [
              (Side.white, 'White'),
              (Side.black, 'Black'),
            ])
              ButtonSegment(
                value: side,
                label: Text(name),
                tooltip: _gamesAs(side),
              ),
          ],
          selected: owner.side,
          narrow: true,
          onChanged: (v) => owner.setSide(v),
        ),
      ),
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
      SliverToBoxAdapter(
        child: SearchLine(
          controller: _search,
          hint: 'Search games',
          onChanged: owner.search,
          actions: [
            ColumnButton(
              icon: AppIcons.filter,
              tooltip: filters == 0 ? 'Filters' : 'Filters ($filters)',
              selected: filters > 0,
              onPressed: _toggleFilters,
            ),
          ],
        ),
      ),
      if (_filtersOpen)
        SliverToBoxAdapter(child: AnalysisFilters(analysis: owner)),
      if (owner.list != PlayerList.openings)
        const SliverToBoxAdapter(child: Divider(height: 1)),
      if (owner.corpus != null)
        ...switch (owner.list) {
          PlayerList.openings => _positions(),
          PlayerList.games => _games(owner.gameIndexes),
          PlayerList.weaknesses => _findings(player),
        },
    ];
  }

  String? _gamesAs(Side side) {
    final games = owner.corpus?.games;
    if (games == null) return null;
    final count = games.where((game) => game.side == side).length;
    return count == 1 ? '1 game' : '$count games';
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

Widget _hairline(BuildContext context, int index) => const Divider(height: 1);

extension on _AnalysisPanelState {
  List<Widget> _positions() {
    // Where every game starts says nothing of them.
    final positions = owner.positions
        .where((at) => at.line.isNotEmpty)
        .take(100)
        .toList();
    final unranked =
        owner.order == PositionOrder.badEval && owner.evals.isEmpty;
    return [
      SliverToBoxAdapter(child: PositionsHeader(analysis: owner)),
      const SliverToBoxAdapter(child: Divider(height: 1)),
      if (unranked)
        SliverToBoxAdapter(
          child: ListMessage(
            'No position has an engine evaluation yet.',
            action: TextButton(
              onPressed: () => owner.configure(list: PlayerList.weaknesses),
              child: const Text('Analyze with engine'),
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
        SliverList.separated(
          separatorBuilder: _hairline,
          itemCount: positions.length,
          itemBuilder: (context, i) => PositionRow(
            position: positions[i],
            evals: owner.evals,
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
      SliverList.separated(
        separatorBuilder: _hairline,
        itemCount: indexes.length,
        itemBuilder: (context, i) => PlayerGameRow(
          game: owner.corpus!.games[indexes[i]],
          names: owner.corpus!.names,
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
      SliverList.separated(
        separatorBuilder: _hairline,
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
