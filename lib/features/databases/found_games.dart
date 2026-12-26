import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../chess/pgn/game_summary.dart' show shownResult;
import '../../chess/pgn/move_label.dart';
import '../../chess/pgn/shown_names.dart';
import '../../storage/master_corpus.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/move_notation.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import 'database_library.dart';
import 'position_board.dart';
import 'search_line.dart';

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

  /// What the players of the page are called on it, and the page it is of.
  CorpusPage? _named;
  PlayerNames _names = PlayerNames(const []);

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
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: '${_summary(library.size)}\n$databaseAbout',
                child: Text(
                  _kept(),
                  key: const ValueKey('corpus-count'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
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

  /// `1,204 of 1,944,320 games`, or all of them and the years they are from
  /// when nothing narrows.
  String _kept() {
    final library = widget.library;
    final games = library.size.games;
    final all = games == 1 ? '1 game' : '${formatGames(games)} games';
    if (library.filter.rules.isEmpty) {
      return [all, ?_span(library.size)].join(' · ');
    }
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
    if (!identical(_named, library.page)) {
      _named = library.page;
      _names = PlayerNames([
        for (final game in games) ...[game.white, game.black],
      ]);
    }
    final idle = library.activity == DatabaseActivity.idle;
    return LayoutBuilder(
      builder: (context, room) => ListView.builder(
        key: const PageStorageKey('found games'),
        controller: _scroll,
        itemExtent: rowExtent(context, twoLineRowHeight),
        itemCount: games.length,
        itemBuilder: (context, index) {
          final game = games[index];
          return _GameRow(
            key: ValueKey('corpus-game-${game.id}'),
            game: game,
            players: _names.pairing(game.white, game.black),
            ply: library.plyIn(game) ?? 0,
            plies: room.maxWidth < databaseLongRowWidth * textScaleOf(context)
                ? 4
                : 6,
            selected: widget.board.game?.id == game.id,
            onTap: idle ? () => widget.board.show(game) : null,
          );
        },
      ),
    );
  }

  String _nothing() {
    final library = widget.library;
    final rules = library.filter.rules;
    if (rules.active.isNotEmpty) {
      final player = searchedPlayer(library).trim();
      final alone = rules.active.length == 1 && rules.position == null;
      return alone && player.isNotEmpty
          ? 'No games of “$player”. Try the surname alone.'
          : 'No games match these filters.';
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

/// A game: who played, by surname, and how it ended, over how it went on from
/// where the search found it, its opening and event, and when it was played.
/// The whole of the names and what was cut are on hover.
class _GameRow extends StatelessWidget {
  const _GameRow({
    super.key,
    required this.game,
    required this.players,
    required this.ply,
    required this.plies,
    required this.selected,
    required this.onTap,
  });

  final CorpusGame game;

  /// What the two are called on this page.
  final (String, String) players;
  final int ply;

  /// How many of the moves after [ply] it says: enough to tell plans apart.
  final int plies;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall!;
    final (white, black) = players;
    final moves = sansFrom(plainSans(game.moves), ply, plies: plies);
    final facts = _facts([game.eco, game.event]);
    return ListRow(
      selected: selected,
      onTap: onTap,
      height: null,
      child: Tooltip(
        message: [
          '${spokenName(game.white)} – ${spokenName(game.black)}',
          _facts([game.date, game.event, game.eco]),
        ].join('\n'),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _line(
              Text(
                '${playerWithRating(white, game.whiteElo)} – '
                '${playerWithRating(black, game.blackElo)}',
                style: muted.copyWith(color: scheme.onSurface),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                shownResult(game.result),
                style: monoText.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            _line(
              Text.rich(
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
              Text(game.date, style: muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(Widget words, Widget end) => Row(
    children: [
      Expanded(child: words),
      const SizedBox(width: Space.m),
      end,
    ],
  );
}

String _facts(List<String> facts) =>
    facts.where((fact) => fact.isNotEmpty).join(' · ');

/// `Master games · 2.0 GB · Sep 2020 – Sep 2026 · TWIC issues 1340–1612 ·
/// 2 PGN files imported`: what the count of all games says on hover.
String _summary(CorpusSize size) => [
  'Master games',
  _bytes(size.bytes),
  ?_span(size),
  if (size.firstIssue > 0)
    size.firstIssue == size.lastIssue
        ? 'TWIC issue ${size.firstIssue}'
        : 'TWIC issues ${size.firstIssue}–${size.lastIssue}',
  if (size.imports > 0)
    size.imports == 1
        ? '1 PGN file imported'
        : '${size.imports} PGN files imported',
].join(' · ');

String _bytes(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

/// `Sep 2020 – Sep 2026` from PGN dates; null when neither is readable.
String? _span(CorpusSize size) {
  final first = _month(size.firstDate);
  final last = _month(size.lastDate);
  if (first == null && last == null) return null;
  if (first == null || last == null || first == last) return first ?? last;
  return '$first – $last';
}

String? _month(String pgnDate) {
  final parts = pgnDate.split('.');
  final year = int.tryParse(parts.first);
  if (year == null) return null;
  final month = parts.length > 1 ? int.tryParse(parts[1]) : null;
  if (month == null || month < 1 || month > 12) return '$year';
  return DateFormat.yMMM().format(DateTime(year, month));
}
