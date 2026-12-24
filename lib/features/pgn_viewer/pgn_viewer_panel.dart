import 'dart:async';
import 'dart:math' show max;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/game_filter.dart';
import '../../chess/pgn/game_order.dart';
import '../../chess/pgn/game_summary.dart';
import '../../storage/chapter_files.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/menu_entry.dart';
import '../../ui/pane_header.dart';
import '../../ui/row_actions.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../../workspace/explorer/file_filter.dart';
import 'games_summary.dart';
import 'pgn_viewer.dart';

/// Opens a PGN file in the workspace with its first game on the board.
typedef OpenPgnFile = void Function(ChapterRef file);

/// The PGN Viewer's column: the file that is open and its games, or the
/// files opened before when none is or the back arrow asked for them.
///
/// Opening a file is the host's, because it takes the workspace off the
/// document it has, and so is what the `⋯` does to the file. The filter's
/// rules are the Filter tab's; here is the button that opens it and, while
/// it narrows the list, how far. The panel itself keeps only what the user
/// typed into the search field, the folds and where the list is.
class PgnViewerPanel extends StatefulWidget {
  const PgnViewerPanel({
    super.key,
    required this.viewer,
    required this.filter,
    required this.onOpen,
    required this.onBrowse,
    this.onFilter,
    this.fileActions = _none,
    this.trailing,
  });

  static List<AppAction> _none(BuildContext context) => const [];

  final PgnViewer viewer;

  /// What the `⋯` beside the open file's name offers.
  final List<AppAction> Function(BuildContext context) fileActions;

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

  final _scroll = ScrollController();

  /// The game the list last showed, and in what order: another one is
  /// brought into view, its chapter unfolded.
  (ChapterRef?, int?, GameOrder)? _shownGame;
  bool _reveal = false;

  /// What the list was last asked for: the words searched and the filter's
  /// rules. Asked for something new it starts at the top of what was found;
  /// with either taken away the game on the board is brought back into view.
  (String, GameFilter?) _asked = ('', null);
  bool _toTop = false;

  /// The filter was still reading, with no rows to show meanwhile.
  bool _filtering = false;

  @override
  void initState() {
    super.initState();
    _viewer.choosing = false;
    changed();
    unawaited(widget.viewer.loadRecent());
  }

  @override
  void dispose() {
    stopListening();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  PgnViewer get _viewer => widget.viewer;

  @override
  Listenable listenableOf(PgnViewerPanel widget) => widget.viewer;

  @override
  void changed() {
    if (_search.text != _viewer.query) _search.text = _viewer.query;
    _followTheAsking();
    final file = _viewer.file;
    if (file != _foldsFor) {
      _folds.clear();
      _foldsFor = file;
    }
    final shown = (file, _viewer.current, _viewer.sort);
    if (shown == _shownGame) return;
    _shownGame = shown;
    _reveal = true;
    _toTop = false;
    for (final chapter in _viewer.chapters) {
      if (_holds(chapter, _viewer.current)) _folds[chapter.title] = true;
    }
  }

  void _followTheAsking() {
    final filter = widget.filter;
    final asked = (
      _viewer.query.trim(),
      filter.narrowing ? filter.applied : null,
    );
    final (words, rules) = asked;
    if (asked != _asked) {
      _toTop =
          words.isNotEmpty && words != _asked.$1 ||
          rules != null && rules != _asked.$2;
      _reveal = !_toTop;
      _asked = asked;
    } else if (_filtering && !filter.busy && !_toTop) {
      // The rows were away while it read, and come back at their start.
      _reveal = true;
    }
    _filtering = filter.busy;
  }

  static bool _holds(ViewerChapter chapter, int? game) =>
      chapter.games.any((row) => row.$1 == game);

  void _choose({required bool another}) => setState(() {
    _viewer.choosing = another;
    // The list comes back at the game on the board.
    _reveal = true;
  });

  void _open(String path) {
    if (path == _viewer.file?.path) return _choose(another: false);
    widget.onOpen(ChapterRef.at(path));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_viewer, widget.filter]),
    builder: (context, _) {
      final file = _viewer.file;
      final reading = file != null && !_viewer.choosing;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          reading ? _fileHeader(context, file) : _recentHeader(),
          if (_viewer.recentProblem case final problem?)
            ListMessage(problem, inset: Space.m),
          Expanded(child: reading ? _games(context) : _recent(file)),
        ],
      );
    },
  );

  Widget _fileHeader(BuildContext context, ChapterRef file) => PaneHeader(
    file.name,
    leading: ToolButton(
      icon: AppIcons.back,
      tooltip: 'Back to recent files',
      onPressed: () => _choose(another: true),
    ),
    actions: [
      RowActions(
        tooltip: 'File actions',
        children: menuEntries(widget.fileActions(context)),
      ),
    ],
    trailing: widget.trailing,
  );

  Widget _recentHeader() => PaneHeader(
    'Recent files',
    actions: [
      // With none yet the sentence has its own button; one is enough.
      if (_viewer.recent.isNotEmpty)
        ToolButton(
          icon: AppIcons.open,
          tooltip: AppKey.openFile.tip(AppKey.openFile.action),
          onPressed: widget.onBrowse,
        ),
    ],
    trailing: widget.trailing,
  );

  Widget _recent(ChapterRef? open) {
    final recent = _viewer.recent;
    if (recent.isEmpty) {
      return ListMessage(
        'No PGN open.\nOpen a file to read its games.',
        inset: Space.m,
        action: FilledButton.icon(
          onPressed: widget.onBrowse,
          icon: const Icon(AppIcons.open, size: IconSize.action),
          label: Text(AppKey.openFile.action),
        ),
      );
    }
    final names = [for (final path in recent) ChapterRef.at(path).name];
    return ListView(
      children: [
        for (final (at, path) in recent.indexed)
          _RecentRow(
            name: names[at],
            alike: _alike(names, at),
            path: path,
            folder: names.where((name) => name == names[at]).length > 1
                ? _viewer.folderShown(path)
                : null,
            open: path == open?.path,
            onOpen: () => _open(path),
          ),
      ],
    );
  }

  /// How many letters the name at [at] starts with that another of [names]
  /// does too, back to a whole word.
  static int _alike(List<String> names, int at) {
    final name = names[at];
    var most = 0;
    for (final (other, against) in names.indexed) {
      if (other == at || against == name) continue;
      var same = 0;
      while (same < name.length &&
          same < against.length &&
          name[same] == against[same]) {
        same++;
      }
      most = max(most, same);
    }
    return name.substring(0, most).lastIndexOf(' ') + 1;
  }

  Widget _games(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_viewer.games.length > 1)
        GamesSummary(viewer: _viewer, filter: widget.filter),
      SearchLine(
        controller: _search,
        hint: 'Search games',
        onChanged: _viewer.search,
        actions: [
          if (widget.onFilter case final filter?)
            ColumnButton(
              key: const ValueKey('filter-games'),
              icon: AppIcons.filter,
              tooltip: 'Filter games',
              selected: widget.filter.narrowing,
              onPressed: filter,
            ),
        ],
      ),
      Expanded(child: _rows(context)),
    ],
  );

  /// The games that match the search, only the rows on screen built; under
  /// their chapters when the file has them.
  Widget _rows(BuildContext context) {
    final rows = _viewer.visible;
    final current = _viewer.current;
    if (rows.isEmpty) return _nothingShown();
    final chapters = _viewer.chapters;
    final items = _chapterItems(chapters, current);
    final extent = rowExtent(
      context,
      _viewer.detailed ? twoLineRowHeight : listRowHeight,
    );
    final count = chapters.isEmpty ? rows.length : items.length;
    _bringIntoView(
      chapters.isEmpty
          ? rows.indexWhere((row) => row.$1 == current)
          : max(
              items.indexWhere((item) => item.index == current),
              items.indexWhere((item) => item.holds),
            ),
      count: count,
      extent: extent,
    );
    return ListView.builder(
      controller: _scroll,
      itemCount: count,
      itemExtent: extent,
      itemBuilder: (context, at) {
        if (chapters.isNotEmpty) return _chapterRow(items[at], current);
        final (index, game) = rows[at];
        return _gameRow(index, game, current, indented: false);
      },
    );
  }

  /// The row of the game that has come up, or the first of what was just
  /// asked for, once the list with it is laid out.
  void _bringIntoView(int row, {required int count, required double extent}) {
    if (_toTop) {
      _toTop = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    if (!_reveal || row < 0) return;
    _reveal = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) revealRow(_scroll, row, count: count, extent: extent);
    });
  }

  /// Why the list is empty, and the way back to every game when a filter
  /// emptied it.
  Widget _nothingShown() {
    if (widget.filter.busy) {
      return const ListMessage.loading('Filtering games…', inset: Space.m);
    }
    if (widget.filter.problem case final problem?) {
      return ListMessage(problem, inset: Space.m);
    }
    if (_viewer.games.isEmpty) {
      return const ListMessage('No games in this file.', inset: Space.m);
    }
    if (_viewer.query.trim().isNotEmpty) {
      return ListMessage('Nothing matches "${_viewer.query}".', inset: Space.m);
    }
    return const ListMessage('No games match the filter.', inset: Space.m);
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
    concealed: index == current && _viewer.concealed,
    ordinals: _viewer.games.length,
    onOpen: () => _viewer.showGame(index),
  );

  /// A heading per chapter and, under an unfolded one, its games. A chapter
  /// of one game is that game's row, called by the chapter: a Lichess study
  /// is usually one game a chapter, and a heading over one row says it twice.
  List<_ChapterItem> _chapterItems(List<ViewerChapter> chapters, int? current) {
    final searching = _viewer.query.trim().isNotEmpty;
    final items = <_ChapterItem>[];
    for (final chapter in chapters) {
      final holds = _holds(chapter, current);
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
            child: Tooltip(
              message: title,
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
          ),
          if (count case final games?)
            Tooltip(
              message: games == 1 ? '1 game' : '$games games',
              child: RowFact('$games'),
            ),
        ],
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
    this.concealed = false,
    required this.ordinals,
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

  /// The game is being guessed: how it ended and its opening are not said.
  final bool concealed;

  /// How many games are numbered, for the room their numbers take.
  final int ordinals;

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
            width: ordinalWidth(context, ordinals),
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
          if (!concealed &&
              (game.result.isNotEmpty || detailed && game.eco.isNotEmpty))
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

/// The second line of a game's row: `1985 · World Champi… (7)`, the round as
/// a caption gives it, and the event cut before it.
class _Detail extends StatelessWidget {
  const _Detail(this.game);

  final GameSummary game;

  /// The longest round (`12.5`) that keeps its room; a file that writes more
  /// there has it cut with the rest.
  static const _longest = 5;

  @override
  Widget build(BuildContext context) {
    final GameSummary(:place, :round, :detail) = game;
    Text line(String words) => Text(
      words,
      style: Theme.of(context).textTheme.labelSmall,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (place.isEmpty || round.isEmpty || round.length > _longest) {
      return line(detail);
    }
    return Row(
      children: [
        Flexible(child: line(place)),
        line(' ($round)'),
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

/// A file opened before, by its name as the column's header gives it, with
/// the folder it is in after it where another of the list has the same name;
/// the whole path is on hover.
class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.name,
    required this.alike,
    required this.path,
    required this.folder,
    required this.open,
    required this.onOpen,
  });

  final String name;

  /// How much of the name's start others of the list have too: it is cut
  /// there, so that the parts of one course are told apart.
  final int alike;
  final String path;

  /// The folder as the viewer names it, from the user's home down; null when
  /// the name tells the file by itself.
  final String? folder;

  /// The file that is up.
  final bool open;
  final VoidCallback onOpen;

  /// A start shorter than this is told from the next by what fits.
  static const _longStart = 16;

  Widget _name() => alike < _longStart
      ? Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)
      : CutName(name.substring(0, alike), name.substring(alike));

  @override
  Widget build(BuildContext context) => ListRow(
    selected: open,
    onTap: onOpen,
    child: Tooltip(
      message: path,
      child: Row(
        children: [
          Flexible(child: _name()),
          if (folder case final folder?)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: Space.s),
                child: Text(
                  folder,
                  style: Theme.of(context).textTheme.labelSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
