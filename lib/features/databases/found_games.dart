import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../chess/pgn/move_label.dart';
import '../../storage/master_corpus.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import 'database_library.dart';
import 'position_board.dart';

/// `1,944,320`.
String formatGames(int count) => NumberFormat.decimalPattern().format(count);

/// `Carlsen, Magnus (2830)`, or the name alone when the rating is unknown.
String playerWithRating(String name, int elo) =>
    elo == 0 ? name : '$name ($elo)';

/// The games the search keeps: how many, a page of them, and its pager.
/// A click puts a game on the board where the search found it.
class FoundGames extends StatefulWidget {
  const FoundGames({super.key, required this.library, required this.board});
  final DatabaseLibrary library;
  final PositionBoard board;

  @override
  State<FoundGames> createState() => _FoundGamesState();
}

class _FoundGamesState extends State<FoundGames>
    with ListeningState<FoundGames> {
  final _scroll = ScrollController();
  CorpusPage? _page;
  int? _shown;

  @override
  Listenable listenableOf(FoundGames widget) =>
      Listenable.merge([widget.library, widget.board]);

  /// Another page starts at its top; the game on the board is kept in sight
  /// as ↑ and ↓ walk the list.
  @override
  void changed() {
    final page = widget.library.page;
    final id = widget.board.game?.id;
    if (identical(page, _page) && id == _shown) return;
    final turned = !identical(page, _page);
    _page = page;
    _shown = id;
    final at = page.games.indexWhere((game) => game.id == id);
    if (!turned && at < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (at < 0) return position.jumpTo(0);
      final row = rowExtent(context, twoLineRowHeight);
      final top = at * row;
      final bottom = top + row - position.viewportDimension;
      final to = position.pixels.clamp(
        bottom < 0 ? 0.0 : bottom,
        top < bottom ? bottom : top,
      );
      if (to != position.pixels) position.jumpTo(to);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _count(context),
      Expanded(child: _games(context)),
      _pages(context),
    ],
  );

  Widget _count(BuildContext context) {
    final library = widget.library;
    final filter = library.filter;
    return SizedBox(
      height: filterCountHeight,
      child: Row(
        children: [
          const SizedBox(width: Space.m),
          Expanded(
            child: Text(
              _kept(),
              key: const ValueKey('corpus-count'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (filter.rules.active.isNotEmpty || filter.strongestFirst)
            TextButton(
              onPressed: () => unawaited(library.clearRules()),
              child: const Text('Clear filters'),
            ),
        ],
      ),
    );
  }

  /// `1,204 of 1,944,320 games`, or all of them when nothing narrows.
  String _kept() {
    final library = widget.library;
    final games = library.size.games;
    final all = games == 1 ? '1 game' : '${formatGames(games)} games';
    if (library.filter.rules.isEmpty) return all;
    final total = library.total;
    return total == null || !library.counted
        ? 'Counting games…'
        : '${formatGames(total)} of $all';
  }

  Widget _games(BuildContext context) {
    final library = widget.library;
    final games = library.page.games;
    if (games.isEmpty) {
      if (library.activity == DatabaseActivity.reading) {
        return const SizedBox.shrink();
      }
      return ListMessage(_nothing(), inset: Space.m);
    }
    final idle = library.activity == DatabaseActivity.idle;
    return ListView.builder(
      key: const PageStorageKey('found games'),
      controller: _scroll,
      itemExtent: rowExtent(context, twoLineRowHeight),
      itemCount: games.length,
      itemBuilder: (context, index) {
        final game = games[index];
        return _GameRow(
          key: ValueKey('corpus-game-${game.id}'),
          game: game,
          ply: library.plyIn(game) ?? 0,
          selected: widget.board.game?.id == game.id,
          onTap: idle ? () => widget.board.show(game) : null,
        );
      },
    );
  }

  String _nothing() {
    final library = widget.library;
    if (library.size.games == 0) {
      return library.offersDownload
          ? 'Download TWIC or import a PGN to browse games.'
          : 'Import a PGN to add your own games here.';
    }
    if (library.filter.rules.active.isNotEmpty) {
      return 'No games match these filters.';
    }
    return library.size.unplaced == 0
        ? 'No games reached this position.'
        : 'No indexed games reached this position.';
  }

  Widget _pages(BuildContext context) {
    final library = widget.library;
    final idle = library.activity == DatabaseActivity.idle;
    return SizedBox(
      height: filterCountHeight,
      child: Row(
        children: [
          const SizedBox(width: Space.m),
          Expanded(
            child: Text(
              _pageOf(),
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: library.filter.offset == 0 || !idle
                ? null
                : () => unawaited(library.turn(-1)),
            child: const Text('Previous'),
          ),
          TextButton(
            onPressed: !library.page.more || !idle
                ? null
                : () => unawaited(library.turn(1)),
            child: const Text('Next'),
          ),
        ],
      ),
    );
  }

  /// `Page 2 of 13` once the games are counted, `Page 2` until then.
  String _pageOf() {
    final library = widget.library;
    final page = library.filter.offset ~/ corpusPageGames + 1;
    final total = library.counted ? library.total : null;
    if (total == null || total == 0) return 'Page $page';
    final pages = (total + corpusPageGames - 1) ~/ corpusPageGames;
    return 'Page $page of ${formatGames(pages)}';
  }
}

/// A game: who played and how it ended, over how it went on from where the
/// search found it, its opening and event, and when it was played.
class _GameRow extends StatelessWidget {
  const _GameRow({
    super.key,
    required this.game,
    required this.ply,
    required this.selected,
    required this.onTap,
  });

  final CorpusGame game;
  final int ply;
  final bool selected;
  final VoidCallback? onTap;

  /// Three moves by each side: enough to tell the plans apart.
  static const _plies = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall!;
    final moves = sansFrom(plainSans(game.moves), ply, plies: _plies);
    final facts = [
      for (final fact in [game.eco, game.event])
        if (fact.isNotEmpty) fact,
    ].join(' · ');
    return ListRow(
      selected: selected,
      onTap: onTap,
      height: null,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${playerWithRating(game.white, game.whiteElo)} – '
                  '${playerWithRating(game.black, game.blackElo)}',
                  style: muted.copyWith(color: scheme.onSurface),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Space.m),
              Text(
                game.result,
                style: monoText.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: displaySan(context, moves),
                        style: TextStyle(color: scheme.onSurface),
                      ),
                      if (moves.isNotEmpty && facts.isNotEmpty)
                        const TextSpan(text: '   '),
                      TextSpan(text: facts),
                    ],
                  ),
                  style: muted,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: Space.m),
              Text(game.date, style: muted),
            ],
          ),
        ],
      ),
    );
  }
}
