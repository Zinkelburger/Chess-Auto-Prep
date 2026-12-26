import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/tactics/puzzle.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/longest_fit.dart';
import '../../ui/pane_header.dart';
import '../../ui/row_actions.dart';
import '../../ui/status_bar.dart';
import '../../ui/theme.dart';
import 'my_games.dart';
import 'my_games_block.dart';
import 'puzzle_filters.dart';
import 'puzzle_trainer.dart';
import 'source_games.dart';
import 'tactics_set.dart';

/// The puzzles of My games: the search with the filters behind its button,
/// how many they let through, and the puzzles themselves, which are exactly what
/// Play plays, in its order. A puzzle clicked comes up on the board at once.
///
/// The set owns the search shared by the list and Play. The panel keeps its
/// text controller and whether the filter controls are open.
class PuzzleList extends StatefulWidget {
  const PuzzleList({
    super.key,
    required this.set,
    required this.trainer,
    required this.myGames,
    required this.sources,
    required this.onPlay,
    required this.onOpenGame,
    required this.onAddToStudy,
  });

  final TacticsSet set;
  final PuzzleTrainer trainer;

  /// The games the puzzles came from, for a row's Copy PGN.
  final SourceGames sources;

  /// Opens a puzzle's game at the puzzle, or the puzzle alone when it came
  /// from none.
  final ValueChanged<Puzzle> onOpenGame;

  /// Adds a puzzle's game to a study the user picks.
  final ValueChanged<Puzzle> onAddToStudy;

  /// Whose games the puzzles are made of, for what to say with none yet.
  final MyGames myGames;

  /// Starts a sitting from a puzzle: the host also brings the Puzzle tab up.
  final ValueChanged<Puzzle> onPlay;

  @override
  State<PuzzleList> createState() => _PuzzleListState();
}

class _PuzzleListState extends State<PuzzleList> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String get _query => widget.set.query;
  bool _filtersOpen = false;

  @override
  void initState() {
    super.initState();
    _search.text = widget.set.query;
    _filtersOpen =
        PageStorage.maybeOf(
          context,
        )?.readState(context, identifier: _filtersKey) ==
        true;
    unawaited(widget.set.load());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _searched(String query) {
    widget.set.search(query);
  }

  void _toggleFilters() {
    if (!mounted) return;
    setState(() => _filtersOpen = !_filtersOpen);
    // Opened from down the list, they are over its first row.
    if (_filtersOpen && _scroll.hasClients) _scroll.jumpTo(0);
    PageStorage.maybeOf(
      context,
    )?.writeState(context, _filtersOpen, identifier: _filtersKey);
  }

  /// Open filters stay open while another part of the column is up.
  static const _filtersKey = 'puzzle filters';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.set,
        widget.trainer,
        widget.myGames,
      ]),
      builder: (context, _) => switch (widget.set.state) {
        SetLoading() => const ListMessage.loading('Reading puzzles…'),
        // With no account yet, the accounts over this already say what to
        // do; saying it again here would be the same words twice.
        SetMissing() when widget.myGames.accounts.isEmpty =>
          const SizedBox.shrink(),
        // While the games are gone through there is nothing to press.
        SetMissing() when widget.myGames.running => const ListMessage(
          'Your mistakes appear here as they are found.',
        ),
        SetMissing() => ListMessage(
          'Get games to turn your mistakes into puzzles.',
          action: GetGamesButton(games: widget.myGames),
        ),
        SetUnreadable(:final detail) => ListMessage(
          'Could not read the puzzles: $detail',
          action: OutlinedButton(
            onPressed: () => unawaited(widget.set.load()),
            child: const Text('Try again'),
          ),
        ),
        SetReady() => _list(widget.set.filteredQueue, widget.set.queue),
      },
    );
  }

  /// The search stays; the filters when open, what they come to and the rows
  /// scroll under it as one, so opening the filters in a short window never
  /// squeezes the list away.
  Widget _list(List<Puzzle> queue, List<Puzzle> shown) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SearchLine(
        controller: _search,
        hint: 'Search puzzles',
        onChanged: _searched,
        actions: [
          ColumnButton(
            icon: AppIcons.filter,
            tooltip: 'Filters',
            selected: widget.set.filter.narrowed,
            onPressed: _toggleFilters,
          ),
        ],
      ),
      Expanded(
        child: CustomScrollView(
          // Where the list was, for when another part has been up meanwhile.
          key: const PageStorageKey('puzzles'),
          controller: _scroll,
          slivers: [
            if (_filtersOpen)
              SliverToBoxAdapter(
                child: PuzzleFilters(
                  filter: widget.set.filter,
                  onChanged: widget.set.setFilter,
                ),
              ),
            SliverToBoxAdapter(
              child: _PuzzleCount(
                queue: queue,
                total: widget.set.puzzles.length,
              ),
            ),
            if (shown.isEmpty) _none(queue.isEmpty) else ..._rows(shown),
          ],
        ),
      ),
    ],
  );

  Widget _none(bool noneQueued) {
    final filter = widget.set.filter;
    final days = filter.days;
    if (noneQueued && days != null) {
      return SliverToBoxAdapter(
        child: ListMessage(
          days == 1
              ? 'No puzzles from the last day.'
              : 'No puzzles from the last $days days.',
          action: TextButton(
            onPressed: () =>
                widget.set.setFilter(filter.copyWith(days: () => null)),
            child: const Text('Include older puzzles'),
          ),
        ),
      );
    }
    return SliverToBoxAdapter(
      child: ListMessage(
        noneQueued
            ? 'Your filters rule out every puzzle you have. Open Filters '
                  'to loosen them.'
            : 'Nothing matches "$_query".',
      ),
    );
  }

  /// The puzzles under how they stand. With none tried yet they are all new,
  /// and no heading says so.
  List<Widget> _rows(List<Puzzle> shown) {
    final parts = [
      for (final standing in PuzzleStanding.values)
        (
          standing,
          [
            for (final puzzle in shown)
              if (widget.set.standingOf(puzzle) == standing) puzzle,
          ],
        ),
    ].where((part) => part.$2.isNotEmpty).toList();
    final headed = parts.length > 1 || parts.first.$1 != PuzzleStanding.unseen;
    return [
      for (final (standing, puzzles) in parts) ...[
        if (headed)
          SliverToBoxAdapter(
            child: SectionLabel('${standing.label} (${puzzles.length})'),
          ),
        _rowsOf(puzzles),
      ],
    ];
  }

  Widget _rowsOf(List<Puzzle> shown) {
    final current = widget.trainer.up?.puzzle.index;
    final outcomes = widget.trainer.run?.outcomes ?? const {};
    return SliverFixedExtentList(
      // As tall as each row makes itself with larger text.
      itemExtent: rowExtent(context, twoLineRowHeight),
      delegate: SliverChildBuilderDelegate(childCount: shown.length, (
        context,
        at,
      ) {
        final puzzle = shown[at];
        return _PuzzleRow(
          puzzle: puzzle,
          open: puzzle.index == current,
          outcome: outcomes[puzzle.fen]?.name,
          onOpen: () => widget.onPlay(puzzle),
          menu: _menu(puzzle),
        );
      }),
    );
  }
}

extension on _PuzzleListState {
  /// What can be done to one puzzle besides playing it.
  List<Widget> _menu(Puzzle puzzle) => [
    // The game would show the answer of the puzzle being solved.
    rowAction(
      _openGameLabel(puzzle),
      _solving(puzzle) ? null : () => widget.onOpenGame(puzzle),
    ),
    rowAction(
      'Copy FEN',
      () => unawaited(Clipboard.setData(ClipboardData(text: puzzle.fen.value))),
      icon: AppIcons.copy,
    ),
    rowAction(
      'Copy game PGN',
      () => unawaited(_copyGame(puzzle)),
      icon: AppIcons.copy,
    ),
    rowAction(
      'Add game to study…',
      () => widget.onAddToStudy(puzzle),
      icon: AppIcons.add,
    ),
    rowAction(
      'Delete puzzle…',
      () => unawaited(_delete(puzzle)),
      icon: AppIcons.delete,
    ),
  ];

  bool _solving(Puzzle puzzle) {
    final up = widget.trainer.up;
    return up != null && !up.finished && up.puzzle.fen == puzzle.fen;
  }

  /// The game the puzzle came from; the puzzle's own game when it came from
  /// none the app knows.
  Future<void> _copyGame(Puzzle puzzle) async {
    final game = await widget.sources.gameOf(puzzle);
    final text = game?.text ?? widget.set.textOf(puzzle);
    if (text != null) await Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> _delete(Puzzle puzzle) async {
    final say = StatusScope.of(context);
    final yes = await confirmAction(
      context,
      title: 'Delete this puzzle?',
      message: '${puzzle.label} goes, with its review history.',
      confirm: 'Delete',
    );
    if (!yes) return;
    final problem = await widget.set.delete(puzzle);
    if (problem != null) say('Could not delete the puzzle: $problem');
  }
}

/// What the way from [puzzle] to its game is called; one that came from no
/// game goes on a board of its own.
String _openGameLabel(Puzzle puzzle) =>
    puzzle.gameId.isEmpty && puzzle.sourceMoves.isEmpty
    ? 'Open on analysis board'
    : 'Open the game';

/// How many puzzles the filters let through and what they are: `231 of 519 ·
/// 132 blunders, 99 mistakes`, the kinds only where there is room for them.
class _PuzzleCount extends StatelessWidget {
  const _PuzzleCount({required this.queue, required this.total});

  final List<Puzzle> queue;
  final int total;

  @override
  Widget build(BuildContext context) {
    final count = '${queue.length} of $total';
    final kinds = _kinds(queue);
    final whole = kinds.isEmpty ? count : '$count · $kinds';
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.m,
        vertical: Space.xs,
      ),
      child: Tooltip(
        message: whole,
        child: LongestFit(
          choices: [whole, count],
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    );
  }

  /// `14 blunders, 12 mistakes`: each kind the queue holds, worst first.
  static String _kinds(List<Puzzle> queue) => [
    for (final kind in MistakeKind.values)
      if (queue.where((p) => p.kind == kind).length case final n when n > 0)
        '$n ${n == 1 ? kind.word : kind.plural}',
  ].join(', ');
}

/// One puzzle: the move played and how it has gone on the first line, who
/// it was against and when on the second.
class _PuzzleRow extends StatelessWidget {
  const _PuzzleRow({
    required this.puzzle,
    required this.open,
    required this.outcome,
    required this.onOpen,
    required this.menu,
  });

  final Puzzle puzzle;

  /// The row's ⋯ menu.
  final List<Widget> menu;

  /// This is the puzzle on the board.
  final bool open;

  /// `solved` or `failed` in the sitting under way, or null.
  final String? outcome;

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stats = puzzle.stats;
    // A new puzzle says nothing: most are, and a column of `new` is noise.
    final record = stats.isNew ? '' : '${stats.successes}/${stats.reviews}';
    final tried = stats.reviews == 1 ? '1 try' : '${stats.reviews} tries';
    return ListRow(
      selected: open,
      onTap: onOpen,
      height: twoLineRowHeight,
      padding: const EdgeInsets.only(left: Space.m),
      menu: menu,
      menuTooltip: 'Puzzle actions',
      child: _lines(theme, record, 'Solved ${stats.successes} of $tried'),
    );
  }
}

extension on _PuzzleRow {
  Widget _lines(ThemeData theme, String record, String recordTip) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              puzzle.label,
              style: monoText,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (outcome case final outcome?)
            Text(
              outcome,
              style: theme.textTheme.labelSmall?.copyWith(
                color: outcome == 'failed' ? theme.colorScheme.error : null,
              ),
            )
          else if (record.isNotEmpty)
            Tooltip(
              message: recordTip,
              child: Text(record, style: theme.textTheme.labelSmall),
            ),
        ],
      ),
      // When, then who it was against: in a narrow column the name is cut
      // short, never the date, which is what tells two games apart.
      Text(
        [
          if (puzzle.date.isNotEmpty) puzzle.date,
          if (puzzle.opponent.isNotEmpty) 'vs ${puzzle.opponent}',
        ].join(' · '),
        style: theme.textTheme.labelSmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ],
  );
}
