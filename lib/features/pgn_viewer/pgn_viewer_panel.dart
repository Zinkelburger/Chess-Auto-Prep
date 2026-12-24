import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../chess/game_filter.dart';
import '../../chess/pgn/game_order.dart';
import '../../chess/pgn/game_summary.dart';
import '../../storage/chapter_files.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/choice_field.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/pane_header.dart';
import '../../ui/search_field.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/explorer/file_filter.dart';
import 'pgn_viewer.dart';

/// Opens a PGN file in the workspace with its first game on the board.
typedef OpenPgnFile = void Function(ChapterRef file);

/// The PGN Viewer's column: the file that is open and its games, or the
/// files opened before when none is. A `+` beside the name at the top opens
/// another; the corner after it is the host's, for the pane's own toggle.
///
/// Opening a file is the host's, because it takes the workspace off the
/// document it has; closing one is in the Actions menu with everything
/// else that can be done to the document. The filter's rules are the
/// Filter tab's; here is the button that opens it and, while it narrows
/// the list, how far. The panel itself keeps only what the user typed into
/// the search field.
class PgnViewerPanel extends StatefulWidget {
  const PgnViewerPanel({
    super.key,
    required this.viewer,
    required this.filter,
    required this.onOpen,
    required this.onBrowse,
    this.onFilter,
    this.trailing,
  });

  final PgnViewer viewer;

  /// Shows the Filter tab.
  final VoidCallback? onFilter;

  /// Which of the file's games the list shows.
  final FileFilter filter;

  /// A file from the recent list.
  final OpenPgnFile onOpen;

  /// The desktop's file dialog, which the host runs so its key and its menu
  /// entry go through the same door.
  final VoidCallback onBrowse;

  /// What sits in the top right corner: the host's toggle for the pane.
  final Widget? trailing;

  @override
  State<PgnViewerPanel> createState() => _PgnViewerPanelState();
}

class _PgnViewerPanelState extends State<PgnViewerPanel>
    with ListeningState<PgnViewerPanel> {
  final _search = TextEditingController();

  /// The chapters folded or unfolded, and which way, for the file in
  /// [_foldsFor]: by hand, or open because the board went into one. A
  /// chapter neither touched is open only while the search is narrowing.
  final _folds = <String, bool>{};
  ChapterRef? _foldsFor;

  @override
  void initState() {
    super.initState();
    changed();
    unawaited(widget.viewer.loadRecent());
  }

  @override
  void dispose() {
    stopListening();
    _search.dispose();
    super.dispose();
  }

  PgnViewer get _viewer => widget.viewer;

  @override
  Listenable listenableOf(PgnViewerPanel widget) => widget.viewer;

  @override
  void changed() {
    if (_search.text != _viewer.query) _search.text = _viewer.query;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewer,
      builder: (context, _) {
        final file = _viewer.file;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Toolbar(
              name: file?.name,
              onBrowse: widget.onBrowse,
              trailing: widget.trailing,
            ),
            if (_viewer.recentProblem case final problem?) ListMessage(problem),
            Expanded(
              child: file == null ? _recent(context) : _games(context, file),
            ),
          ],
        );
      },
    );
  }

  Widget _recent(BuildContext context) {
    final recent = _viewer.recent;
    if (recent.isEmpty) {
      return ListMessage(
        'No PGN open.\nOpen a file to read its games.',
        action: FilledButton.icon(
          onPressed: widget.onBrowse,
          icon: const Icon(AppIcons.open, size: IconSize.action),
          label: Text(AppKey.openFile.action),
        ),
      );
    }
    return ListView(
      children: [
        const SectionLabel('Recent files'),
        for (final path in recent)
          _RecentRow(
            path: path,
            folderShown: _viewer.folderShown(path),
            onOpen: () => widget.onOpen(ChapterRef.at(path)),
          ),
      ],
    );
  }

  Widget _games(BuildContext context, ChapterRef file) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.xs, 0),
          child: Row(
            children: [
              Expanded(
                child: SearchField(
                  controller: _search,
                  hint: 'Search',
                  onChanged: _viewer.search,
                ),
              ),
              if (widget.onFilter case final filter?)
                ToolButton(
                  key: const ValueKey('filter-games'),
                  icon: AppIcons.filter,
                  tooltip: 'Filter games',
                  selected: widget.filter.narrowing,
                  onPressed: filter,
                ),
            ],
          ),
        ),
        if (_viewer.games.length > 1) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.s, 0),
            child: Tooltip(
              message: 'The order the games are listed and walked in',
              child: ChoiceField(
                key: const ValueKey('game-order'),
                text: _viewer.sort.label,
                options: [for (final order in GameOrder.values) order.label],
                hint: 'Order',
                onSubmitted: _sortNamed,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.s, 0),
            child: Tooltip(
              message: "Show each game from this player's side",
              child: ChoiceField(
                key: const ValueKey('follow-player'),
                text: _viewer.followed ?? '',
                options: _viewer.players,
                hint: 'Follow a player',
                onSubmitted: _viewer.follow,
              ),
            ),
          ),
        ],
        if (widget.filter.narrowing) _narrowed(context),
        if (_viewer.followedScore case final score?) _Score(score),
        const SizedBox(height: Space.xs),
        Expanded(child: _rows()),
      ],
    );
  }

  /// The order [typed] names; words that name none leave it as it is.
  void _sortNamed(String typed) {
    final wanted = typed.trim().toLowerCase();
    for (final order in GameOrder.values) {
      if (order.label.toLowerCase() == wanted) return _viewer.sortBy(order);
    }
  }

  /// How far the filter narrows the list, and the way back to every game.
  Widget _narrowed(BuildContext context) {
    final filter = widget.filter;
    return CountLine(
      filter.busy ? 'Filtering…' : '${filter.kept} of ${filter.total}',
      action: TextButton(
        onPressed: () => filter.apply(GameFilter.none),
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        child: const Text('Clear filters'),
      ),
    );
  }

  /// The games that match the search, only the rows on screen built; under
  /// their chapters when the file has them.
  Widget _rows() {
    final rows = _viewer.visible;
    final current = _viewer.current;
    if (rows.isEmpty) return _nothingShown();
    final chapters = _viewer.chapters;
    if (chapters.isEmpty) {
      return ListView.builder(
        itemCount: rows.length,
        itemExtent: rowExtent(
          context,
          _viewer.detailed ? twoLineRowHeight : listRowHeight,
        ),
        itemBuilder: (context, at) {
          final (index, game) = rows[at];
          return _gameRow(index, game, current, indented: false);
        },
      );
    }
    final items = _chapterItems(chapters, current);
    return ListView.builder(
      itemCount: items.length,
      itemExtent: rowExtent(context, listRowHeight),
      itemBuilder: (context, at) => _chapterRow(items[at], current),
    );
  }

  /// Why the list is empty, and the way back to every game when a filter
  /// emptied it.
  Widget _nothingShown() {
    if (widget.filter.busy) {
      return const ListMessage.loading('Filtering games…');
    }
    if (widget.filter.problem case final problem?) return ListMessage(problem);
    if (_viewer.games.isEmpty) {
      return const ListMessage('No games in this file.');
    }
    if (_viewer.query.trim().isNotEmpty) {
      return ListMessage('Nothing matches "${_viewer.query}".');
    }
    return const ListMessage('No games match the filter.');
  }

  Widget _gameRow(
    int index,
    GameSummary game,
    int? current, {
    required bool indented,
  }) => _GameRow(
    index: index,
    ordinal: _viewer.ordinalOf(index),
    game: game,
    followed: _viewer.followedIn(index),
    open: index == current,
    indented: indented,
    detailed: _viewer.detailed,
    onOpen: () => _viewer.showGame(index),
  );

  /// A heading per chapter and, under an unfolded one, its games. A chapter
  /// of one game is that game's row, called by the chapter: a Lichess study
  /// is usually one game a chapter, and a heading over one row says it twice.
  List<_ChapterItem> _chapterItems(List<ViewerChapter> chapters, int? current) {
    if (_foldsFor != _viewer.file) {
      _folds.clear();
      _foldsFor = _viewer.file;
    }
    final searching = _viewer.query.trim().isNotEmpty;
    final items = <_ChapterItem>[];
    for (final chapter in chapters) {
      final holds = chapter.games.any((game) => game.$1 == current);
      if (holds) _folds.putIfAbsent(chapter.title, () => true);
      // Search temporarily reveals matches without changing manual folds.
      final unfolded = searching || (_folds[chapter.title] ?? false);
      items.add((
        chapter: chapter,
        index: null,
        unfolded: unfolded,
        holds: holds,
      ));
      if (chapter.size == 1 || !unfolded) continue;
      for (final (index, _) in chapter.games) {
        items.add((
          chapter: chapter,
          index: index,
          unfolded: true,
          holds: false,
        ));
      }
    }
    return items;
  }

  Widget _chapterRow(_ChapterItem item, int? current) {
    final (:chapter, :index, :unfolded, :holds) = item;
    if (index != null) {
      return _gameRow(index, _viewer.games[index], current, indented: true);
    }
    final single = chapter.size == 1;
    return _ChapterRow(
      title: chapter.title,
      count: single ? null : chapter.size,
      unfolded: single ? null : unfolded,
      holdsCurrent: holds,
      onTap: () => single
          ? _viewer.showGame(chapter.games.single.$1)
          : _fold(chapter.title, unfolded: !unfolded),
    );
  }

  /// A chapter folded or unfolded by hand, which it stays while the file is
  /// open.
  void _fold(String title, {required bool unfolded}) {
    if (!mounted) return;
    setState(() => _folds[title] = unfolded);
  }
}

/// Flattened row data; widgets and tap closures are made only in the viewport.
typedef _ChapterItem = ({
  ViewerChapter chapter,
  int? index,
  bool unfolded,
  bool holds,
});

/// A chapter of the open file, as Repertoires' outline shows one: its name,
/// bold and accented while the game on the board is in it, and how many
/// games it holds. A chapter of several games folds; one of a single game
/// opens it.
class _ChapterRow extends StatelessWidget {
  const _ChapterRow({
    required this.title,
    required this.count,
    required this.unfolded,
    required this.holdsCurrent,
    required this.onTap,
  });

  final String title;

  /// How many games it holds; null for a chapter of one game.
  final int? count;

  /// Whether its games are listed under it; null when it has none to fold.
  final bool? unfolded;

  final bool holdsCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListRow(
      selected: count == null && holdsCurrent,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.m, 0),
      child: Row(
        children: [
          SizedBox(
            width: IconSize.action + Space.xs,
            child: switch (unfolded) {
              null => null,
              final open => Icon(
                open ? AppIcons.expanded : AppIcons.collapsed,
                size: IconSize.action,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            },
          ),
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: holdsCurrent ? FontWeight.w600 : null,
                // A folded chapter holding the game says so; an open
                // one-game chapter is the selected row.
                color: holdsCurrent && count != null
                    ? theme.colorScheme.primary
                    : null,
              ),
            ),
          ),
          if (count case final games?)
            Padding(
              padding: const EdgeInsets.only(left: Space.s),
              child: Text(
                games == 1 ? '1 game' : '$games games',
                style: theme.textTheme.labelSmall,
              ),
            ),
        ],
      ),
    );
  }
}

/// The open file's name with the one thing to do before a file is open
/// beside it, and the host's toggle in the corner.
class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.name,
    required this.onBrowse,
    required this.trailing,
  });

  /// The open file's name; null while none is open.
  final String? name;
  final VoidCallback onBrowse;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.s, 0),
      child: Row(
        children: [
          // Room for the buttons first: a narrow pane cuts the name.
          Expanded(
            child: Tooltip(
              message: name ?? '',
              child: Text(
                name ?? '',
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          ToolButton(
            icon: AppIcons.open,
            tooltip: AppKey.openFile.tip(AppKey.openFile.action),
            onPressed: onBrowse,
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// How the followed player did in the games listed: `192 games`, then
/// `+80 =90 −22` and their points out of a hundred. It follows the search
/// and the filter, so it answers how they do in whatever is asked for.
class _Score extends StatelessWidget {
  const _Score(this.score);

  final PlayerScore score;

  @override
  Widget build(BuildContext context) {
    final PlayerScore(:games, :wins, :draws, :losses, :percent) = score;
    return CountLine(
      games == 1 ? '1 game' : '$games games',
      action: percent == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(right: Space.s),
              child: Tooltip(
                message:
                    'Won $wins, drew $draws, lost $losses of the games listed',
                child: Text(
                  '+$wins =$draws −$losses  $percent%',
                  key: const ValueKey('followed-score'),
                  style: resultBarText.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ),
    );
  }
}

/// One game of the open file: its number, its players and how it ended, and
/// under them when and where it was played and its opening's code. In a
/// followed player's collection the row is the colour they had and who they
/// played: their own name on every row says nothing.
class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.index,
    required this.ordinal,
    required this.game,
    required this.open,
    required this.onOpen,
    this.followed,
    this.indented = false,
    this.detailed = false,
  });

  final int index;
  final int ordinal;
  final GameSummary game;

  /// The followed player's colour in this game and their opponent, when
  /// someone is followed and played it.
  final ({Side side, String opponent})? followed;

  /// This is the game on the board.
  final bool open;

  /// It is listed under its chapter's heading.
  final bool indented;

  /// The row has the second line, as every row of the list then does.
  final bool detailed;

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.labelSmall;
    return ListRow(
      selected: open,
      onTap: onOpen,
      height: detailed ? twoLineRowHeight : listRowHeight,
      padding: EdgeInsets.fromLTRB(
        indented ? Space.m + IconSize.action : Space.m,
        0,
        Space.m,
        0,
      ),
      child: Row(
        children: [
          SizedBox(
            width: gameOrdinalWidth * textScaleOf(context),
            child: Tooltip(
              message: 'Game ${index + 1} in file',
              child: Text('${ordinal + 1}', style: small),
            ),
          ),
          if (followed case (:final side, opponent: _)) ...[
            _SideMark(side),
            const SizedBox(width: Space.s),
          ],
          Expanded(
            child: Tooltip(
              message: detailed && game.detail.isNotEmpty
                  ? '${game.title}\n${game.detail}'
                  : game.title,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    followed?.opponent ??
                        (detailed ? game.shortTitle : game.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (detailed) _Detail(game),
                ],
              ),
            ),
          ),
          if (game.result.isNotEmpty || detailed && game.eco.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: Space.s),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(game.result, style: small),
                  if (detailed) Text(game.eco, style: small),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The second line of a game's row: `1985 · World Champi… · round 1`, the
/// event cut before the round.
class _Detail extends StatelessWidget {
  const _Detail(this.game);

  final GameSummary game;

  /// The longest round (`round 12.5`) that keeps its room; a file that
  /// writes more there has it cut with the rest.
  static const _longest = 10;

  @override
  Widget build(BuildContext context) {
    final GameSummary(:place, :roundName, :detail) = game;
    Text line(String words) => Text(
      words,
      style: Theme.of(context).textTheme.labelSmall,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (place.isEmpty || roundName.isEmpty || roundName.length > _longest) {
      return line(detail);
    }
    return Row(
      children: [
        Flexible(child: line(place)),
        line(' · $roundName'),
      ],
    );
  }
}

/// The colour the followed player had: a light disc for White, a dark one
/// ringed so it shows on the dark list for Black.
class _SideMark extends StatelessWidget {
  const _SideMark(this.side);

  final Side side;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: side == Side.white ? 'Had White' : 'Had Black',
      child: Container(
        width: sideMarkSize,
        height: sideMarkSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: side == Side.white ? scheme.onSurface : scheme.surface,
          border: Border.all(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// A file opened before: its name, and the folder it is in under it so two
/// files called `games.pgn` can be told apart. The folder is shown from the
/// user's home down, which is what they know it by.
class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.path,
    required this.folderShown,
    required this.onOpen,
  });

  final String path;

  /// The folder as the viewer names it, from the user's home down.
  final String folderShown;

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListRow(
      onTap: onOpen,
      height: twoLineRowHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.basename(path), overflow: TextOverflow.ellipsis),
          Text(
            folderShown,
            style: text.labelSmall,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
