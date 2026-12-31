import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/book/book_check.dart';
import '../../chess/tactics/game_ids.dart';
import '../../chess/tactics/mistake_counts.dart';
import '../../chess/tactics/time_class.dart';
import '../../ui/app_icons.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/pane_header.dart';
import '../../ui/problem_line.dart';
import '../../ui/theme.dart';
import '../../workspace/document/document_session.dart';
import 'book_words.dart';
import 'game_book.dart';
import 'my_games.dart';
import 'my_games_block.dart';

/// The user's saved games, each with what their book says about it, or the
/// places the games keep leaving the book, the games that just came first.
/// Clicking either opens the game at
/// that moment; a game's mistakes, where the review made puzzles of them,
/// play those puzzles.
///
/// Everything is the book's, including the search, since ↑ and ↓ walk the
/// games it finds.
class GamesList extends StatefulWidget {
  const GamesList({
    super.key,
    required this.book,
    required this.session,
    required this.games,
    required this.onOpen,
    this.byOpening = false,
    this.puzzlesOf,
    this.onPuzzles,
  });

  /// Whether the games are grouped by where they left the book.
  final bool byOpening;

  /// Whose games they are, and of which time controls.
  final MyGames games;

  final GameBook book;

  /// Which game is on the board, so its row is marked.
  final DocumentSession session;

  /// Opens a game at its [CheckedGame.moment].
  final ValueChanged<CheckedGame> onOpen;

  /// How many puzzles there are to play from a game.
  final int Function(CheckedGame checked)? puzzlesOf;

  /// Plays the puzzles made of a game's mistakes.
  final ValueChanged<CheckedGame>? onPuzzles;

  @override
  State<GamesList> createState() => _GamesListState();
}

class _GamesListState extends State<GamesList> {
  final _search = TextEditingController();

  /// Whether the time controls are open under the search.
  bool _filtering = false;

  @override
  void initState() {
    super.initState();
    // A column built again, after another mode, shows the search the list
    // is still narrowed by.
    _search.text = widget.book.query;
    widget.book.watch();
  }

  @override
  void didUpdateWidget(GamesList old) {
    super.didUpdateWidget(old);
    if (old.book != widget.book) {
      old.book.unwatch();
      _search.text = widget.book.query;
      widget.book.watch();
    }
  }

  @override
  void dispose() {
    widget.book.unwatch();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.book, widget.session, widget.games]),
    builder: (context, _) => widget.book.state is BookNoAccounts
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ..._top(),
              Expanded(child: _body(widget.book.state)),
            ],
          ),
  );

  /// The search, or for the openings how many games they are out of, with
  /// the time controls behind the filter button: there whatever became of
  /// the games, for with none it may be the time controls that left them out.
  List<Widget> _top() {
    final games = widget.games;
    // Games from a PGN say nothing of their speed.
    final timed = GameSite.online.any(games.accounts.bySite.containsKey);
    final filter = ColumnButton(
      icon: AppIcons.filter,
      tooltip: 'Time controls',
      selected: games.speeds.length < GameSpeed.values.length,
      onPressed: () => setState(() => _filtering = !_filtering),
    );
    return [
      if (widget.byOpening)
        CountLine(switch (widget.book.state) {
          BookChecked(:final games) =>
            games.length == 1
                ? '1 game compared'
                : '${games.length} games compared',
          _ => '',
        }, action: timed ? filter : null)
      else
        SearchLine(
          controller: _search,
          hint: 'Search by opponent, date or move',
          onChanged: widget.book.search,
          actions: [if (timed) filter],
        ),
      if (timed && _filtering) TimeControls(games: games),
    ];
  }

  Widget _body(BookState state) => switch (state) {
    BookReading() when widget.book.problem != null => ListMessage(
      'Could not compare your games.',
      action: OutlinedButton(
        onPressed: () => unawaited(widget.book.retry()),
        child: const Text('Try again'),
      ),
    ),
    BookReading() => const ListMessage.loading(
      'Reading your games and repertoires…',
    ),
    BookNoAccounts() => const SizedBox.shrink(),
    BookChecked(:final games) when games.isEmpty => ListMessage(
      'No games saved yet.',
      action: GetGamesButton(games: widget.games),
    ),
    final BookChecked checked => _checked(checked),
  };

  Widget _checked(BookChecked checked) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // A later comparison that failed: the last one stays, said to be old.
      if (widget.book.problem != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: ProblemLine(
            'Could not compare your games.',
            action: OutlinedButton(
              onPressed: () => unawaited(widget.book.retry()),
              child: const Text('Try again'),
            ),
          ),
        ),
      Expanded(
        child: widget.byOpening
            ? _Openings(checked: checked, onOpen: widget.onOpen)
            : _games(checked),
      ),
    ],
  );

  bool _isOpen(CheckedGame checked) =>
      widget.session.source == checked.file &&
      widget.session.game == checked.game.index;

  Widget _games(BookChecked checked) {
    final all = checked.games.length;
    final query = widget.book.query;
    final shown = widget.book.shown;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CountLine(
          query.isEmpty
              ? '${all == 1 ? '1 game' : '$all games'}, newest first'
              : '${shown.length} of $all games',
        ),
        Expanded(
          child: shown.isEmpty
              ? ListMessage('Nothing matches "$query".')
              : CustomScrollView(
                  key: const PageStorageKey('games'),
                  slivers: _parts(checked, shown),
                ),
        ),
      ],
    );
  }

  /// The games that came last under `New`, and the others; with no new
  /// ones, just the games.
  List<Widget> _parts(BookChecked checked, List<CheckedGame> shown) {
    final fresh = shown.where(checked.isNew).toList();
    if (fresh.isEmpty) return [_rows(shown)];
    final others = shown.skip(fresh.length).toList();
    return [
      SliverToBoxAdapter(child: SectionLabel('New (${fresh.length})')),
      _rows(fresh),
      if (others.isNotEmpty) ...[
        SliverToBoxAdapter(child: SectionLabel('Earlier (${others.length})')),
        _rows(others),
      ],
    ];
  }

  Widget _rows(List<CheckedGame> games) => SliverFixedExtentList.builder(
    itemCount: games.length,
    itemExtent: rowExtent(context, twoLineRowHeight),
    itemBuilder: (context, at) => _GameRow(
      checked: games[at],
      mistakes: widget.book.mistakesOf(games[at]),
      open: _isOpen(games[at]),
      puzzles: widget.puzzlesOf?.call(games[at]) ?? 0,
      onOpen: () => widget.onOpen(games[at]),
      onPuzzles: switch (widget.onPuzzles) {
        final play? => () => play(games[at]),
        null => null,
      },
    ),
  );
}

/// One game: how it went and against whom on the first line, what the book
/// says and when it was on the second. In a narrow column a long name is cut
/// short, never the result, the mistakes or the date.
class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.checked,
    required this.mistakes,
    required this.puzzles,
    required this.open,
    required this.onOpen,
    required this.onPuzzles,
  });

  final CheckedGame checked;

  /// What the review marked in the game, when it went through it.
  final MistakeCounts? mistakes;

  /// How many puzzles there are to play from it.
  final int puzzles;
  final VoidCallback? onPuzzles;

  /// This is the game on the board.
  final bool open;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final game = checked.game;
    return ListRow(
      selected: open,
      onTap: onOpen,
      height: twoLineRowHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  resultLine(game),
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (mistakes != null || puzzles > 0) ...[
                const SizedBox(width: Space.s),
                _Mistakes(
                  counts: mistakes,
                  puzzles: puzzles,
                  onPlay: onPuzzles,
                ),
              ],
            ],
          ),
          Row(
            children: [
              Expanded(child: _Tag(checked: checked)),
              const SizedBox(width: Space.s),
              Text(game.date, style: theme.textTheme.labelSmall),
            ],
          ),
        ],
      ),
    );
  }
}

/// The worst the review marked in a game: `1 blunder`. Where puzzles were made of
/// it, it plays just those.
class _Mistakes extends StatelessWidget {
  const _Mistakes({
    required this.counts,
    required this.puzzles,
    required this.onPlay,
  });

  final MistakeCounts? counts;
  final int puzzles;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final many = puzzles == 1 ? '1 puzzle' : '$puzzles puzzles';
    final said = counts?.words;
    final words = counts?.worst ?? many;
    if (puzzles == 0 || onPlay == null) {
      return Tooltip(
        message: said ?? many,
        child: Text(words, style: Theme.of(context).textTheme.labelSmall),
      );
    }
    return Tooltip(
      message: said == null ? 'Play $many' : '$said: play $many',
      child: InkWell(
        onTap: onPlay,
        child: Text(
          words,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurface)
              .merge(linkText),
        ),
      ),
    );
  }
}

/// The move a verdict is about in full ink, then what happened there in
/// muted words: `6.f3 left book`.
class _Tag extends StatelessWidget {
  const _Tag({required this.checked});

  final CheckedGame checked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (move, words) = verdictTag(checked);
    return Text.rich(
      TextSpan(
        children: [
          if (move.isNotEmpty)
            TextSpan(
              text: '$move ',
              style: monoText.copyWith(color: theme.colorScheme.onSurface),
            ),
          TextSpan(text: words, style: theme.textTheme.labelSmall),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// The places the games left the book, in three groups — the user's own
/// moves, the opponents' moves the book has no answer for, and where the
/// book ran out — each most often first.
class _Openings extends StatelessWidget {
  const _Openings({required this.checked, required this.onOpen});

  final BookChecked checked;
  final ValueChanged<CheckedGame> onOpen;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (final kind in Deviation.values) {
      final ways = checked.waysOf(kind);
      if (ways.isEmpty) continue;
      items.add(SectionLabel('${deviationHeading(kind)} (${ways.length})'));
      for (final way in ways) {
        items.add(
          _WayRow(
            way: way,
            fresh: way.games.where(checked.isNew).length,
            onOpen: () => onOpen(way.games.first),
          ),
        );
      }
    }
    if (items.isEmpty) {
      return const ListMessage('None of these games left your book.');
    }
    return ListView(key: const PageStorageKey('openings'), children: items);
  }
}

/// One way games left the book: the move and how many games, then what the
/// book has there and in which file. Opens the newest of those games.
class _WayRow extends StatelessWidget {
  const _WayRow({required this.way, required this.fresh, required this.onOpen});

  final SameWay way;

  /// How many of its games came last.
  final int fresh;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = way.games.length;
    final (move, book) = wayLines(way.verdict, way.games.first.game);
    return ListRow(
      onTap: onOpen,
      height: twoLineRowHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  move,
                  style: monoText.copyWith(color: theme.colorScheme.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Space.s),
              Text(
                '${count == 1 ? '1 game' : '$count games'}'
                '${fresh == 0 ? '' : ', $fresh new'}',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          Text(
            book,
            style: theme.textTheme.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
